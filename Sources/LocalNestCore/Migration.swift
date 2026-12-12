import Foundation

/// Migrace z MAMP (Fáze 4): inventář DB údajů z konfiguračních souborů projektu,
/// export dumpu z MAMP a import do LocalNest MariaDB. Aplikace sama konfigurační
/// soubory projektů needituje (§9 Fáze 4) — jen je čte a ukazuje, co zkontrolovat.

public struct MigrationInventoryDisplay: Codable, Equatable {
    public var projectId: String
    public var configFile: String
    public var dbHost: String
    public var dbName: String
    public var dbUser: String
}

/// Souhrn projektu pro průvodce migrací (zdroj v MAMPu → cíl v LocalNest).
public struct MigrationProjectSummary: Codable, Equatable {
    public var projectId: String
    public var host: String
    public var framework: String
    public var phpVersion: String
    public var sourceConfigFile: String?
    public var sourceDbHost: String?
    public var sourceDbName: String?
    public var sourceDbUser: String?
    public var targetDatabase: String
    public var dumpFile: String?
    public var dumpSizeBytes: Int64?
    /// Počet tabulek v cílové DB (nil, když MariaDB neběží).
    public var targetTables: Int?
    public var inventoryError: String?
}

struct ParsedDbCredentials {
    var host: String
    var name: String
    var user: String
    var password: String
    var configFile: String
}

public enum MigrationInventoryParser {

    static func parse(project: Project) -> ParsedDbCredentials? {
        switch project.framework {
        case .prestashop:
            return parsePrestashop(project: project)
                ?? parseEnv(project: project)
                ?? parseWordpress(project: project)
        case .wordpress:
            return parseWordpress(project: project)
        case .laravel:
            return parseEnv(project: project)
        case .generic, .unknown:
            return parseEnv(project: project)
                ?? parseWordpress(project: project)
                ?? parsePrestashop(project: project)
        }
    }

    private static func read(_ path: String) -> String? {
        try? String(contentsOfFile: path, encoding: .utf8)
    }

    /// Zachycovací skupiny prvního zápasu (index 0 = skupina 1); chybějící skupina = prázdný řetězec.
    private static func matches(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        guard match.numberOfRanges > 1 else { return [] }
        return (1..<match.numberOfRanges).map { i in
            guard let r = Range(match.range(at: i), in: text) else { return "" }
            return String(text[r])
        }
    }

    private static func capture(_ pattern: String, in text: String, group: Int = 1) -> String? {
        guard let groups = matches(pattern, in: text), groups.count > group else { return nil }
        return groups[group]
    }

    /// Hodnota konstanty define('NAME', 'value') (jednoduché i dvojité uvozovky).
    private static func phpDefine(_ name: String, in text: String) -> String? {
        capture("define\\(\\s*['\"]\(name)['\"]\\s*,\\s*(['\"])(.*?)\\1\\s*\\)", in: text, group: 1)
    }

    private static func parsePrestashop(project: Project) -> ParsedDbCredentials? {
        // PS 1.6: config/settings.inc.php s _DB_* konstantami
        let settingsPath = (project.path as NSString).appendingPathComponent("config/settings.inc.php")
        if let text = read(settingsPath),
           let server = phpDefine("_DB_SERVER_", in: text),
           let name = phpDefine("_DB_NAME_", in: text),
           let user = phpDefine("_DB_USER_", in: text) {
            return ParsedDbCredentials(host: server, name: name, user: user,
                                       password: phpDefine("_DB_PASSWD_", in: text) ?? "", configFile: settingsPath)
        }
        // PS 1.7–9: app/config/parameters.php („database_host“ => …), pak parameters.yml
        let phpPath = (project.path as NSString).appendingPathComponent("app/config/parameters.php")
        if let text = read(phpPath) {
            func param(_ key: String) -> String? {
                capture("'\(key)'\\s*=>\\s*(['\"])(.*?)\\1", in: text, group: 1)
            }
            if let host = param("database_host"), let name = param("database_name"), let user = param("database_user") {
                return ParsedDbCredentials(host: host, name: name, user: user,
                                           password: param("database_password") ?? "", configFile: phpPath)
            }
        }
        let ymlPath = (project.path as NSString).appendingPathComponent("app/config/parameters.yml")
        if let text = read(ymlPath) {
            func yml(_ key: String) -> String? {
                for line in text.components(separatedBy: "\n") {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("\(key):") {
                        return String(trimmed.dropFirst(key.count + 1))
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
                    }
                }
                return nil
            }
            if let host = yml("database_host"), let name = yml("database_name"), let user = yml("database_user") {
                return ParsedDbCredentials(host: host, name: name, user: user,
                                           password: yml("database_password") ?? "", configFile: ymlPath)
            }
        }
        return nil
    }

    private static func parseWordpress(project: Project) -> ParsedDbCredentials? {
        let path = (project.path as NSString).appendingPathComponent("wp-config.php")
        guard let text = read(path),
              let name = phpDefine("DB_NAME", in: text),
              let user = phpDefine("DB_USER", in: text) else { return nil }
        return ParsedDbCredentials(host: phpDefine("DB_HOST", in: text) ?? "localhost",
                                   name: name, user: user,
                                   password: phpDefine("DB_PASSWORD", in: text) ?? "", configFile: path)
    }

    private static func parseEnv(project: Project) -> ParsedDbCredentials? {
        let path = (project.path as NSString).appendingPathComponent(".env")
        guard let text = read(path) else { return nil }
        func env(_ key: String) -> String? {
            for line in text.components(separatedBy: "\n") where line.hasPrefix(key + "=") {
                return String(line.dropFirst(key.count + 1))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
            }
            return nil
        }
        guard let name = env("DB_DATABASE"), let user = env("DB_USERNAME") else { return nil }
        let hostPort = env("DB_HOST") ?? "localhost"
        let port = env("DB_PORT")
        let host = port.map { "\($0 == "3306" || $0.isEmpty ? hostPort : "\(hostPort):\($0)")" } ?? hostPort
        return ParsedDbCredentials(host: host, name: name, user: user,
                                   password: env("DB_PASSWORD") ?? "", configFile: path)
    }
}

/// Spravovaný blok v /etc/hosts — jen řádky označené značkami aplikace (§6/8 zadání).
public enum HostsBlock {
    public static let beginMarker = "# --- LocalNest ---"
    public static let endMarker = "# --- LocalNest end ---"

    public static func block(for hosts: [String]) -> String? {
        let unique = Array(Set(hosts)).sorted()
        guard !unique.isEmpty else { return nil }
        let lines = unique.map { "127.0.0.1 \($0)" }.joined(separator: "\n")
        return "\(beginMarker)\n\(lines)\n\(endMarker)\n"
    }

    /// Nahradí (nebo odebere) blok LocalNest v obsahu /etc/hosts; ostatní řádky zachová.
    public static func replacing(in existing: String, block: String?) -> String {
        var kept: [String] = []
        var insideBlock = false
        for line in existing.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces) == beginMarker { insideBlock = true; continue }
            if line.trimmingCharacters(in: .whitespaces) == endMarker { insideBlock = false; continue }
            if !insideBlock { kept.append(line) }
        }
        var result = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if let block {
            if !result.isEmpty { result += "\n" }
            result += "\n" + block.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result + "\n"
    }
}

extension LocalNestEngine {

    // MARK: - inventář a export/import

    public func migrationInventory(projectId: String) throws -> MigrationInventoryDisplay {
        let projects = try loadAll()
        guard let project = projects.first(where: { $0.id == projectId }) else {
            throw LocalNestError.serviceFailed("Projekt '\(projectId)' nenalezen")
        }
        guard let creds = MigrationInventoryParser.parse(project: project) else {
            throw LocalNestError.serviceFailed(
                "Údaje k databázi se nepodařilo přečíst z konfigurace projektu \(project.id) (hledá se settings.inc.php / parameters.php / wp-config.php / .env).")
        }
        return MigrationInventoryDisplay(projectId: project.id, configFile: creds.configFile,
                                         dbHost: creds.host, dbName: creds.name, dbUser: creds.user)
    }

    private func migrationCredentials(projectId: String) throws -> (Project, ParsedDbCredentials) {
        let projects = try loadAll()
        guard let project = projects.first(where: { $0.id == projectId }) else {
            throw LocalNestError.serviceFailed("Projekt '\(projectId)' nenalezen")
        }
        guard let creds = MigrationInventoryParser.parse(project: project) else {
            throw LocalNestError.serviceFailed("Nepodařilo se přečíst DB údaje projektu \(project.id) z jeho konfigurace.")
        }
        return (project, creds)
    }

    /// Export databáze projektu z MAMP (mysqldump, čtení — MAMP se nezastavuje).
    public func exportMigrationDump(projectId: String) throws -> String {
        let (project, creds) = try migrationCredentials(projectId: projectId)
        let dumpBinary = "/Applications/MAMP/Library/bin/mysqldump"
        guard FileManager.default.isExecutableFile(atPath: dumpBinary) else {
            throw LocalNestError.serviceFailed("MAMP nebyl nalezen (/Applications/MAMP) — export z něj nejde provést.")
        }
        let outDir = (paths.base as NSString).appendingPathComponent("migration")
        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        let outPath = (outDir as NSString).appendingPathComponent("\(project.id).sql")
        try? FileManager.default.removeItem(atPath: outPath)
        FileManager.default.createFile(atPath: outPath, contents: nil)

        let hostParts = creds.host.split(separator: ":").map(String.init)
        var args: [String] = []
        if hostParts.first == "localhost" || hostParts.first == "127.0.0.1" && hostParts.count == 1 {
            args.append("--socket=/Applications/MAMP/tmp/mysql/mysql.sock")
        } else {
            args += ["-h", hostParts.first ?? "127.0.0.1"]
            if hostParts.count > 1 { args += ["-P", hostParts[1]] }
        }
        args += ["-u", creds.user, "--single-transaction", "--quick", creds.name]

        let process = Process()
        process.executableURL = URL(fileURLWithPath: dumpBinary)
        process.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["MYSQL_PWD"] = creds.password
        process.environment = env
        if let handle = FileHandle(forWritingAtPath: outPath) {
            process.standardOutput = handle
        }
        let errPipe = Pipe()
        process.standardError = errPipe
        do {
            try process.run()
        } catch {
            throw LocalNestError.serviceFailed("Export databáze se nepodařilo spustit: \(error.localizedDescription)")
        }
        process.waitUntilExit()
        let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let size = (try? FileManager.default.attributesOfItem(atPath: outPath)[.size] as? NSNumber)?.intValue ?? 0
        guard process.terminationStatus == 0 && size > 0 else {
            throw LocalNestError.serviceFailed(
                "Export databáze \(creds.name) z MAMP selhal (exit \(process.terminationStatus)): \(errText.components(separatedBy: "\n").suffix(3).joined(separator: " "))")
        }
        return outPath
    }

    /// Import dumpu (soubor .sql nebo .sql.gz) do přiřazené databáze projektu v LocalNest MariaDB.
    public func importMigrationDump(projectId: String, dumpPath: String) throws {
        let projects = try loadAll()
        guard let project = projects.first(where: { $0.id == projectId }) else {
            throw LocalNestError.serviceFailed("Projekt '\(projectId)' nenalezen")
        }
        guard FileManager.default.fileExists(atPath: dumpPath) else {
            throw LocalNestError.serviceFailed("Soubor s dumpem neexistuje: \(dumpPath)")
        }
        guard database.ping() else {
            throw LocalNestError.serviceFailed("MariaDB neběží — nejdřív spusťte stack (tlačítkem Start).")
        }
        try database.ensureProjectDatabases(projects: [project], secrets: store.loadSecrets())

        var sqlPath = dumpPath
        var tempSQL: String?
        if dumpPath.hasSuffix(".gz") {
            let tmp = dumpPath + ".decompressed.sql"
            FileManager.default.createFile(atPath: tmp, contents: nil)
            let gunzip = Process()
            gunzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
            gunzip.arguments = ["-dc", dumpPath]
            if let handle = FileHandle(forWritingAtPath: tmp) { gunzip.standardOutput = handle }
            try gunzip.run()
            gunzip.waitUntilExit()
            guard gunzip.terminationStatus == 0 else {
                throw LocalNestError.serviceFailed("Rozbalení gzip dumpu selhalo.")
            }
            tempSQL = tmp
            sqlPath = tmp
        }
        defer { if let tempSQL { try? FileManager.default.removeItem(atPath: tempSQL) } }

        let client = try paths.mariadbBinary(name: "mariadb", manifest: manifest)
        try FileManager.default.createDirectory(
            atPath: (paths.base as NSString).appendingPathComponent("migration"), withIntermediateDirectories: true)
        let logPath = (paths.base as NSString).appendingPathComponent("migration/\(project.id)-import.log")
        FileManager.default.createFile(atPath: logPath, contents: nil)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: client)
        process.arguments = ["-S", processes.mariadbSocket, "-u", "root", project.database.name]
        process.standardInput = FileHandle(forReadingAtPath: sqlPath)
        if let handle = FileHandle(forWritingAtPath: logPath) {
            process.standardOutput = handle
            process.standardError = handle
        }
        do {
            try process.run()
        } catch {
            throw LocalNestError.serviceFailed("Import se nepodařilo spustit: \(error.localizedDescription)")
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let tail = ((try? String(contentsOfFile: logPath, encoding: .utf8)) ?? "")
                .components(separatedBy: "\n").suffix(4).joined(separator: " ")
            throw LocalNestError.serviceFailed("Import dumpu do \(project.database.name) selhal: \(tail)")
        }
    }

    // MARK: - HTTPS (vlastní certifikát per projekt přes openssl)

    public func ensureCertificate(project: Project) throws -> (crt: String, key: String) {
        let crt = paths.certs + "/\(project.id).crt"
        let key = paths.certs + "/\(project.id).key"
        if FileManager.default.fileExists(atPath: crt), FileManager.default.fileExists(atPath: key) {
            return (crt, key)
        }
        try FileManager.default.createDirectory(atPath: paths.certs, withIntermediateDirectories: true)
        let openssl = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/openssl")
            ? "/opt/homebrew/bin/openssl" : "/usr/bin/openssl"
        let r = Shell.run(openssl, [
            "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "3650",
            "-subj", "/CN=\(project.host)",
            "-addext", "subjectAltName=DNS:\(project.host),DNS:localhost,IP:127.0.0.1",
            "-keyout", key, "-out", crt,
        ])
        guard r.ok else {
            throw LocalNestError.serviceFailed("Vygenerování certifikátu selhalo: \(r.stderr)")
        }
        return (crt, key)
    }

    @discardableResult
    public func setHttpsEnabled(projectId: String, enabled: Bool) throws -> Project {
        if enabled {
            let projects = try loadAll()
            guard let project = projects.first(where: { $0.id == projectId }) else {
                throw LocalNestError.serviceFailed("Projekt '\(projectId)' nenalezen")
            }
            _ = try ensureCertificate(project: project)
        }
        return try mutateProject(projectId: projectId) { $0.httpsEnabled = enabled }
    }

    @discardableResult
    public func setHttpsRedirect(projectId: String, redirect: Bool) throws -> Project {
        try mutateProject(projectId: projectId) { $0.httpsRedirect = redirect }
    }

    public func setHttpsPort(_ port: Int) throws {
        try updateSettings { $0.httpsPort = port }
        let projects = try loadAll()
        try reloadIfRunning(projects: projects)
    }

    // MARK: - /etc/hosts (spravovaný blok; samotný zápis s právy řeší GUI/uživatel)

    public func hostsFileContent() throws -> String {
        let projects = try loadAll()
        let existing = (try? String(contentsOfFile: "/etc/hosts", encoding: .utf8)) ?? ""
        return HostsBlock.replacing(in: existing, block: HostsBlock.block(for: projects.map { $0.host }))
    }

    public func hostsRemovalContent() throws -> String {
        let existing = (try? String(contentsOfFile: "/etc/hosts", encoding: .utf8)) ?? ""
        return HostsBlock.replacing(in: existing, block: nil)
    }

    /// Záloha aktuálního /etc/hosts před privilegovanou úpravou (vrátí cestu zálohy).
    public func backupHostsFile() throws -> String {
        let dir = (paths.base as NSString).appendingPathComponent("migration")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let dest = (dir as NSString).appendingPathComponent("hosts-backup-\(formatter.string(from: Date()))")
        if FileManager.default.fileExists(atPath: dest) {
            try FileManager.default.removeItem(atPath: dest)
        }
        try FileManager.default.copyItem(atPath: "/etc/hosts", toPath: dest)
        return dest
    }

    /// Je blok LocalNest právě teď v /etc/hosts zapsaný?
    public func hostsBlockInstalled() -> Bool {
        guard let text = try? String(contentsOfFile: "/etc/hosts", encoding: .utf8) else { return false }
        return text.components(separatedBy: "\n").contains {
            $0.trimmingCharacters(in: .whitespaces) == HostsBlock.beginMarker
        }
    }

    /// Cesta k exportovanému dumpu projektu v datové složce (průvodce krok export→import).
    public func migrationDumpPath(projectId: String) -> String {
        (paths.base as NSString).appendingPathComponent("migration/\(projectId).sql")
    }

    /// Souhrny všech projektů pro průvodce migrací (inventář + vel. dumpu + počet tabulek cíle).
    public func migrationSummaries() throws -> [MigrationProjectSummary] {
        let projects = try loadAll()
        var tableCounts: [String: Int] = [:]
        if database.ping(), let client = try? paths.mariadbBinary(name: "mariadb", manifest: manifest) {
            let sql = "SELECT table_schema, COUNT(*) FROM information_schema.tables GROUP BY table_schema;"
            let r = Shell.run(client, ["-S", processes.mariadbSocket, "-u", "root", "-N", "-e", sql])
            if r.ok {
                for line in r.stdout.components(separatedBy: "\n") {
                    let parts = line.split(separator: "\t")
                    if parts.count == 2, let count = Int(parts[1]) {
                        tableCounts[String(parts[0])] = count
                    }
                }
            }
        }
        let existingDbNames = database.existingDatabases()
        return projects.map { project in
            let creds = MigrationInventoryParser.parse(project: project)
            let dumpPath = migrationDumpPath(projectId: project.id)
            let dumpExists = FileManager.default.fileExists(atPath: dumpPath)
            let dumpSize = dumpExists
                ? ((try? FileManager.default.attributesOfItem(atPath: dumpPath)[.size] as? NSNumber)?.int64Value)
                : nil
            return MigrationProjectSummary(
                projectId: project.id, host: project.host, framework: project.framework.rawValue,
                phpVersion: project.phpVersion.rawValue,
                sourceConfigFile: creds?.configFile, sourceDbHost: creds?.host,
                sourceDbName: creds?.name, sourceDbUser: creds?.user,
                targetDatabase: project.database.name,
                dumpFile: dumpExists ? dumpPath : nil, dumpSizeBytes: dumpSize,
                targetTables: tableCounts[project.database.name]
                    ?? (existingDbNames.contains(project.database.name) ? 0 : nil),
                inventoryError: creds == nil
                    ? "Údaje k DB se nepodařilo přečíst z konfigurace projektu."
                    : nil)
        }
    }

    /// Zapíše připravený obsah /etc/hosts do dočasného souboru pro privilegovaný zápis z GUI.
    public func writeHostsTemp(content: String) throws -> String {
        let dir = (paths.base as NSString).appendingPathComponent("migration")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = (dir as NSString).appendingPathComponent("hosts.new")
        try content.write(toFile: path, atomically: true, encoding: .utf8)
        return path
    }
}
