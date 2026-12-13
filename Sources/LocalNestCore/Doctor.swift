import Foundation
import Darwin

/// Diagnostika prostředí (Fáze 5): porty, služby, rozšíření PHP vůči profilu,
/// soubory `.php-version`, složky projektů, zastara­lé PID soubory, certifikáty
/// HTTPS, velikosti runtime a volné místo na disku. Kontroly jsou jen čtecí;
/// opravy jdou přes samostatné akce tlačítky v GUI / CLI (`repair*` níže).

public struct DoctorCheck: Codable, Equatable {
    public var id: String
    public var title: String
    /// "ok" | "warning" | "error"
    public var status: String
    public var detail: String

    public init(id: String, title: String, status: String, detail: String) {
        self.id = id; self.title = title; self.status = status; self.detail = detail
    }
}

public struct DoctorReport: Codable, Equatable {
    public var generatedAt: String
    public var checks: [DoctorCheck]
    public var okCount: Int
    public var warningCount: Int
    public var errorCount: Int
}

public enum DoctorSupport {

    /// Povinný profil rozšíření (§10.5) — jmenovitě pro kontrolu `php -m`.
    public static let requiredExtensions = [
        "curl", "fileinfo", "gd", "intl", "mbstring", "openssl", "pdo_mysql",
        "mysqli", "zip", "xml", "simplexml", "dom", "tokenizer", "bcmath",
        "ctype", "iconv", "soap", "xsl", "exif", "pcntl",
    ]

    /// Parsuje výstup `php -m` na množinu malých názvů modulů (bez [Zend Modules]).
    public static func parsePhpModules(_ output: String) -> Set<String> {
        var result: Set<String> = []
        for rawLine in output.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[Zend Modules]") { break }
            if line.isEmpty || line.hasPrefix("[") || line.hasPrefix("PHP") { continue }
            result.insert(line.lowercased())
        }
        return result
    }

    public static func isProcessAlive(pid: Int) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid_t(pid), 0) == 0 { return true }
        // Cizí (root) proces: kill(0) vrací EPERM — proces ale žije.
        return errno == EPERM
    }

    /// Velikost stromu adresáře v bajtech (0, když adresář neexistuje).
    public static func treeSize(atPath path: String) -> Int64 {
        guard FileManager.default.fileExists(atPath: path) else { return 0 }
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(atPath: path) {
            for case let item as String in enumerator {
                let full = (path as NSString).appendingPathComponent(item)
                if let attrs = try? FileManager.default.attributesOfItem(atPath: full),
                   attrs[.type] as? FileAttributeType == .typeRegular,
                   let size = attrs[.size] as? NSNumber {
                    total += size.int64Value
                }
            }
        }
        return total
    }
}

extension LocalNestEngine {

    public func doctorReport(extraRoots: [String] = []) throws -> DoctorReport {
        var checks: [DoctorCheck] = []
        let settings = store.loadSettings()
        let projects = try loadAll(extraRoots: extraRoots)
        let status = status(projects: projects)
        let serviceByName = Dictionary(uniqueKeysWithValues: status.services.map { ($0.name, $0) })

        func add(_ id: String, _ title: String, _ status: String, _ detail: String) {
            checks.append(DoctorCheck(id: id, title: title, status: status, detail: detail))
        }

        // MARK: porty (volný, nebo ho drží naše vlastní služba)
        let portChecks: [(String, String, Int, String?)] = [
            ("port-http", "Port HTTP", settings.httpPort ?? 8080, "nginx"),
            ("port-https", "Port HTTPS", settings.httpsPort ?? 8443, nil),
            ("port-mariadb", "Port MariaDB", settings.mariadbPort ?? 3306, "mariadb"),
        ]
        for (id, title, port, serviceName) in portChecks {
            if let serviceName, serviceByName[serviceName]?.running == true {
                add(id, title, "ok", "Port \(port) používá naše služba \(serviceName).")
            } else if PortPicker.isFree(port) {
                add(id, title, "ok", "Port \(port) je volný.")
            } else {
                add(id, title, "error", "Port \(port) je obsazený jinou službou (typicky MAMP). V Nastavení zvolte jiný předvolený port.")
            }
        }

        // MARK: služby
        let stopped = status.services.filter { !$0.running }.map { $0.name }
        if stopped.isEmpty {
            add("services", "Služby", "ok", "Všechny služby běží (nginx, MariaDB, pooly PHP).")
        } else {
            add("services", "Služby", "warning",
                "Neběží: \(stopped.joined(separator: ", ")). Spusťte stack tlačítkem Start.")
        }

        // MARK: MariaDB odpovídá (jen když proces běží)
        if serviceByName["mariadb"]?.running == true {
            if database.ping() {
                add("mariadb-ping", "MariaDB", "ok", "Instance odpovídá na ping přes socket.")
            } else {
                add("mariadb-ping", "MariaDB", "error", "Proces MariaDB běží, ale instance neodpovídá — zkontrolujte logy MariaDB.")
            }
        }

        // MARK: rozšíření PHP vůči profilu
        let installed = installedPhpVersions()
        var extensionProblems: [String] = []
        for version in installed {
            guard let phpBin = try? paths.phpBinary(version: version, manifest: manifest) else { continue }
            let pool = "php" + version.rawValue.replacingOccurrences(of: ".", with: "")
            let iniPath = paths.run + "/\(pool).ini"
            var args: [String] = []
            if FileManager.default.fileExists(atPath: iniPath) { args += ["-c", iniPath] }
            args += ["-m"]
            let r = Shell.run(phpBin, args)
            guard r.ok else {
                extensionProblems.append("PHP \(version.rawValue): modul nelze načíst (`php -m` selhal)")
                continue
            }
            let present = DoctorSupport.parsePhpModules(r.stdout)
            let missing = DoctorSupport.requiredExtensions.filter { !present.contains($0) }
            if !missing.isEmpty {
                extensionProblems.append("PHP \(version.rawValue) chybí: \(missing.joined(separator: ", "))")
            }
        }
        if extensionProblems.isEmpty {
            add("extensions", "Rozšíření PHP", "ok",
                installed.isEmpty
                    ? "Není nainstalované žádné PHP — rozšíření se zkontrolují po instalaci."
                    : "Všechny povinné extensiony profilu jsou dostupné pro verze: \(installed.map { $0.rawValue }.joined(separator: ", ")).")
        } else {
            add("extensions", "Rozšíření PHP", "warning",
                extensionProblems.joined(separator: "; ") + ". V Nastavení → PHP verze a rozšíření je zapněte, případně verzi přeinstalujte.")
        }

        // MARK: soubory .php-version u projektů
        var versionFileProblems: [String] = []
        for project in projects {
            let file = (project.path as NSString).appendingPathComponent(".php-version")
            let content = ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if content != project.phpVersion.rawValue {
                versionFileProblems.append(project.id)
            }
        }
        if versionFileProblems.isEmpty {
            add("php-version-files", "Soubory .php-version", "ok",
                "Všechny projekty mají .php-version odpovídající registru.")
        } else {
            let shown = versionFileProblems.prefix(6).joined(separator: ", ")
            let more = versionFileProblems.count > 6 ? " a další (\(versionFileProblems.count) celkem)" : ""
            add("php-version-files", "Soubory .php-version", "warning",
                "Chybí nebo nesouhlasí u projektů: \(shown)\(more). Shimy pak mohou vzít jinou verzi — doplňte je tlačítkem níže.")
        }

        // MARK: složky projektů a docrooty existují
        var folderProblems: [String] = []
        for project in projects where !FileManager.default.fileExists(atPath: project.docrootPath) {
            folderProblems.append(project.id)
        }
        if folderProblems.isEmpty {
            add("project-folders", "Složky projektů", "ok", "Docrooty všech projektů existují.")
        } else {
            add("project-folders", "Složky projektů", "warning",
                "Chybí složka projektu/docroot u: \(folderProblems.prefix(6).joined(separator: ", ")).")
        }

        // MARK: zastaralé PID soubory (proces mrtvý, soubor zůstal)
        var stalePids: [String] = []
        if let items = try? FileManager.default.contentsOfDirectory(atPath: paths.run) {
            for item in items.sorted() where item.hasSuffix(".pid") {
                let full = (paths.run as NSString).appendingPathComponent(item)
                if let pid = processes.readPid(full), !DoctorSupport.isProcessAlive(pid: pid) {
                    stalePids.append(item)
                }
            }
        }
        if stalePids.isEmpty {
            add("stale-pids", "Zastaralé procesy", "ok", "Žádné osiřelé PID soubory.")
        } else {
            add("stale-pids", "Zastaralé procesy", "warning",
                "PID soubory bez běžícího procesu: \(stalePids.joined(separator: ", ")). Další start tyto soubory přepíše.")
        }

        // MARK: certifikáty HTTPS zapnutých projektů
        let httpsProjects = projects.filter { $0.httpsEnabled }
        let missingCerts = httpsProjects.filter { project in
            !FileManager.default.fileExists(atPath: paths.certs + "/\(project.id).crt")
                || !FileManager.default.fileExists(atPath: paths.certs + "/\(project.id).key")
        }
        if missingCerts.isEmpty {
            add("https-certificates", "Certifikáty HTTPS", "ok",
                httpsProjects.isEmpty
                    ? "Žádný projekt nemá zapnuté HTTPS."
                    : "Všechny zapnuté projekty mají certifikát i klíč.")
        } else {
            add("https-certificates", "Certifikáty HTTPS", "warning",
                "Chybí certifikát u projektů: \(missingCerts.map { $0.id }.joined(separator: ", ")). Vygenerujte je tlačítkem níže.")
        }

        // MARK: velikosti a volné místo
        let runtimeSize = DoctorSupport.treeSize(atPath: paths.runtimes)
        let dataSize = DoctorSupport.treeSize(atPath: paths.mariadbData)
        let freeSpace = (try? FileManager.default.attributesOfFileSystem(forPath: paths.base)[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        let freeGB = Double(freeSpace) / 1_073_741_824.0
        let sizeDetail = "Runtime binárky: \(Int(runtimeSize / 1_048_576)) MB, data databází: \(Int(dataSize / 1_048_576)) MB, volné místo na disku: \(String(format: "%.1f", freeGB).replacingOccurrences(of: ".", with: ",")) GB."
        add("disk", "Disk", freeSpace > 10_000_000_000 ? "ok" : "warning", sizeDetail)

        // MARK: hosts blok (informativní)
        add("hosts", "Domény v /etc/hosts", "ok",
            hostsBlockInstalled()
                ? "Blok LocalNest je v /etc/hosts zapsaný."
                : "Blok LocalNest není zapsaný (volitelné — bez něj fungují adresy přes 127.0.0.1 s portem).")

        let formatter = ISO8601DateFormatter()
        return DoctorReport(
            generatedAt: formatter.string(from: Date()),
            checks: checks,
            okCount: checks.filter { $0.status == "ok" }.count,
            warningCount: checks.filter { $0.status == "warning" }.count,
            errorCount: checks.filter { $0.status == "error" }.count)
    }

    // MARK: - opravné akce (jen přes vědomé tlačítko/příkaz)

    /// Zapíše chybějící/neodpovídající `.php-version` všem projektům podle registru
    /// (standardní chování aplikace při přiřazení verze, §8 zadání).
    @discardableResult
    public func repairPhpVersionFiles(extraRoots: [String] = []) throws -> Int {
        let projects = try loadAll(extraRoots: extraRoots)
        var fixed = 0
        for project in projects {
            let file = (project.path as NSString).appendingPathComponent(".php-version")
            let content = ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if content != project.phpVersion.rawValue {
                try (project.phpVersion.rawValue + "\n").write(toFile: file, atomically: true, encoding: .utf8)
                fixed += 1
            }
        }
        return fixed
    }

    /// Vygeneruje chybějící certifikáty projektům s zapnutým HTTPS a reloadne configy.
    public func repairHttpsCertificates() throws {
        let projects = try loadAll()
        for project in projects where project.httpsEnabled {
            _ = try ensureCertificate(project: project)
        }
        try reloadIfRunning(projects: projects)
    }

    /// Odinstaluje stažené runtime binárky (PHP/MariaDB/Nginx v `runtimes/`).
    /// Projekty, registr, databáze, nastavení ani certifikáty se nemění;
    /// runtime se stáhne znovu při příštím startu stacku.
    public func uninstallRuntimeData() throws {
        // vývojové procesy projektů nejdřív korektně zastavit
        let projects = (try? loadAll()) ?? []
        for project in projects {
            _ = try? devStop(projectId: project.id)
        }
        try? stopAll()
        let dir = paths.runtimes
        if FileManager.default.fileExists(atPath: dir) {
            try FileManager.default.removeItem(atPath: dir)
        }
    }
}
