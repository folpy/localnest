import Foundation

// CLI `localnest` — plnohodnotné ovládání bez GUI (zadání §10.3, Fáze 1 subset).
// Kontrakt pro agenty: --json = strojově čitelný výstup na stdout, průběh na stderr,
// žádné interaktivní dotazy. Exit kódy: 0 OK, 1 chyba služby/runtime, 2 špatné použití.

func printError(_ message: String, json: Bool) {
    if json {
        let escaped = message.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        FileHandle.standardError.write(Data("{\"error\":\"\(escaped)\"}\n".utf8))
    } else {
        FileHandle.standardError.write(Data("Chyba: \(message)\n".utf8))
    }
}

func printJSON<T: Encodable>(_ value: T) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    if let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) {
        print(text)
    }
}

let usage = """
Použití:
  localnest status [--json]
  localnest start [--json]          nastartuje služby (případně nejdřív nainstaluje runtime)
  localnest stop [--json]
  localnest restart [--json]
  localnest site list [--json]
  localnest site set-php <projekt> <verze> [--yes] [--json]
  localnest site set-https <projekt> on|off [--json]
  localnest site set-https-redirect <projekt> on|off [--json]
  localnest db info <projekt> [--json]
  localnest migrate inventory [<projekt>] [--json]
  localnest migrate export <projekt> [--json]
  localnest migrate import <projekt> <soubor.sql[.gz]> [--json]
  localnest hosts status [--json]
  localnest hosts install [--json]
  localnest hosts remove [--json]
  localnest port80 start [--json]
  localnest port80 stop [--json]
  localnest port80 status [--json]
  localnest doctor [--json]
  localnest uninstall-data --yes [--json]
  localnest php versions [--installed] [--json]
  localnest php install <verze> [--json]
  localnest php remove <verze> [--yes] [--json]
  localnest exec <projekt> -- <příkaz…>
  localnest env <projekt>
  localnest dev start <projekt> [--json]
  localnest dev stop <projekt> [--json]
  localnest dev status [<projekt>] [--json]
  localnest logs [projekt] [access|error] [--tail N]
"""

let argv = Array(CommandLine.arguments.dropFirst())
let json = argv.contains("--json")
let assumeYes = argv.contains("--yes")
let onlyInstalled = argv.contains("--installed")
var tailLines = 50
var positional: [String] = []
var i = 0
while i < argv.count {
    let arg = argv[i]
    if arg == "--" {
        positional += argv[(i + 1)...]
        break
    }
    if arg == "--tail", i + 1 < argv.count, let n = Int(argv[i + 1]) {
        tailLines = n; i += 2; continue
    }
    if arg.hasPrefix("-") && arg != "--json" && arg != "--yes" && arg != "--installed" {
        printError("Neznámý přepínač \(arg)", json: json)
        exit(2)
    }
    if arg != "--json" && arg != "--yes" && arg != "--installed" { positional.append(arg) }
    i += 1
}

func confirm(_ question: String) -> Bool {
    print("\(question) [ano/ne]")
    guard let answer = readLine() else { return false }
    return ["a", "ano", "y", "yes"].contains(answer.trimmingCharacters(in: .whitespaces).lowercased())
}

if positional.isEmpty || positional[0] == "--help" || positional[0] == "help" {
    print(json ? "{}" : usage)
    exit(positional.isEmpty ? 0 : 0)
}

func fixtureRoots() -> [String] {
    // Vývojový režim: binárka v build/ repozitáře najde Fixtures/ kolem sebe.
    let exeDir = (CommandLine.arguments.first ?? ".").split(separator: "/").dropLast().joined(separator: "/")
    var dir = exeDir.isEmpty ? "." : exeDir
    if !dir.hasPrefix("/") { dir = (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(dir) }
    for _ in 0..<4 {
        let candidate = (dir as NSString).appendingPathComponent("Fixtures")
        if FileManager.default.fileExists(atPath: (candidate as NSString).appendingPathComponent("hello-php/index.php")) {
            return [candidate]
        }
        dir = (dir as NSString).deletingLastPathComponent
        if dir.isEmpty || dir == "/" { break }
    }
    return []
}

let engine: LocalNestEngine
do {
    let manifest = try ManifestFile.load()
    engine = LocalNestEngine(paths: .live, manifest: manifest)
} catch {
    printError("\(error)", json: json)
    exit(1)
}

func progress(_ message: String) {
    if json {
        FileHandle.standardError.write(Data("\(message)\n".utf8))
    } else {
        print(message)
    }
}

struct StatusOutput: Codable {
    var services: [ServiceState]
    var httpPort: Int?
    var mariadbPort: Int?
    var mariadbSocket: String
    var phpVersionsInstalled: [String]
    var projectsCount: Int
    var httpUrl: String?
}

func statusOutput(_ status: EngineStatus) -> StatusOutput {
    StatusOutput(services: status.services, httpPort: status.httpPort,
                 mariadbPort: status.mariadbPort, mariadbSocket: status.mariadbSocket,
                 phpVersionsInstalled: status.phpVersionsInstalled,
                 projectsCount: status.projectsCount,
                 httpUrl: status.httpPort.map { "http://127.0.0.1:\($0)" })
}

func humanStatus(_ status: EngineStatus) {
    print("LocalNest — stav služeb")
    for s in status.services {
        let pidText = s.pid.map { " (PID \($0))" } ?? ""
        print("  \(s.name.padding(toLength: 12, withPad: " ", startingAt: 0)) \(s.running ? "BĚŽÍ" : "STOP")\(pidText) — \(s.detail)")
    }
    if let http = status.httpPort { print("HTTP:  http://127.0.0.1:\(http)") }
    if let port = status.mariadbPort {
        print("MariaDB: 127.0.0.1:\(port) (socket \(status.mariadbSocket))")
    }
    print("Projekty: \(status.projectsCount)   PHP nainstalováno: \(status.phpVersionsInstalled.joined(separator: ", "))")
}

do {
    switch positional[0] {
    case "status":
        let projects = try engine.loadAll(extraRoots: fixtureRoots())
        let status = engine.status(projects: projects)
        if json { printJSON(statusOutput(status)) } else { humanStatus(status) }

    case "start":
        let status = try engine.startAll(extraRoots: fixtureRoots(), progress: progress)
        if json { printJSON(statusOutput(status)) } else { humanStatus(status) }

    case "stop":
        try engine.stopAll()
        let status = engine.status()
        if json { printJSON(statusOutput(status)) } else { humanStatus(status) }

    case "restart":
        let status = try engine.restartAll(extraRoots: fixtureRoots(), progress: progress)
        if json { printJSON(statusOutput(status)) } else { humanStatus(status) }

    case "site":
        if positional.count >= 2 && positional[1] == "set-php" {
            guard positional.count >= 4, let version = PhpVersion(rawValue: positional[3]) else {
                printError("Použití: localnest site set-php <projekt> <verze> [--yes] [--json]; platné verze: \(PhpVersion.allCases.map { $0.rawValue }.joined(separator: ", "))", json: json)
                exit(2)
            }
            let projectId = positional[2]
            if !json && !assumeYes {
                guard confirm("Nastavit projektu \(projectId) PHP \(version.rawValue) (zapíše .php-version do složky projektu)?") else {
                    print("Zrušeno"); exit(0)
                }
            }
            let project = try engine.setPhpVersion(projectId: projectId, version: version,
                                                    extraRoots: fixtureRoots(), progress: progress)
            struct SetPhpOutput: Codable {
                var id: String; var phpVersion: String; var phpVersionFile: String
            }
            let out = SetPhpOutput(id: project.id, phpVersion: project.phpVersion.rawValue,
                                   phpVersionFile: (project.path as NSString).appendingPathComponent(".php-version"))
            if json { printJSON(out) } else { print("\(project.id): PHP \(project.phpVersion.rawValue)") }
            break
        }
        if positional.count >= 2 && (positional[1] == "set-https" || positional[1] == "set-https-redirect") {
            guard positional.count >= 4, ["on", "off"].contains(positional[3]) else {
                printError("Použití: localnest site \(positional[1]) <projekt> on|off [--json]", json: json)
                exit(2)
            }
            let projectId = positional[2]
            let on = positional[3] == "on"
            let project: Project
            if positional[1] == "set-https" {
                project = try engine.setHttpsEnabled(projectId: projectId, enabled: on)
            } else {
                project = try engine.setHttpsRedirect(projectId: projectId, redirect: on)
            }
            struct HttpsOutput: Codable {
                var id: String; var httpsEnabled: Bool; var httpsRedirect: Bool; var host: String
            }
            let out = HttpsOutput(id: project.id, httpsEnabled: project.httpsEnabled,
                                  httpsRedirect: project.httpsRedirect, host: project.host)
            if json { printJSON(out) }
            else { print("\(project.id): HTTPS \(project.httpsEnabled ? "zapnuto" : "vypnuto"), redirect \(project.httpsRedirect ? "zapnut" : "vypnut")") }
            break
        }
        guard positional.count >= 2 && positional[1] == "list" else {
            printError("Podporováno je `localnest site list`, `set-php`, `set-https`, `set-https-redirect`", json: json)
            exit(2)
        }
        let projects = try engine.loadAll(extraRoots: fixtureRoots())
        struct SiteRow: Codable {
            var id: String; var path: String; var host: String
            var phpVersion: String; var framework: String; var docroot: String
            var database: String; var databaseUser: String; var databaseInstance: String
            var httpsEnabled: Bool; var httpsRedirect: Bool
            var suggestedPhpVersion: String?
            var suggestionReason: String
        }
        let rows = projects.map { project -> SiteRow in
            let suggestion = VersionAdvisor.suggest(path: project.path)
            return SiteRow(id: project.id, path: project.path, host: project.host, phpVersion: project.phpVersion.rawValue,
                    framework: project.framework.rawValue, docroot: project.docroot,
                    database: project.database.name, databaseUser: project.database.user,
                    databaseInstance: project.database.instance,
                    httpsEnabled: project.httpsEnabled, httpsRedirect: project.httpsRedirect,
                    suggestedPhpVersion: suggestion.version?.rawValue,
                    suggestionReason: suggestion.reason)
        }
        if json {
            printJSON(rows)
        } else {
            for r in rows {
                print("\(r.id)  http://\(r.host)  PHP \(r.phpVersion)  \(r.framework)  \(r.path)")
            }
            print("Celkem projektů: \(rows.count)")
        }

    case "php":
        guard positional.count >= 2 else {
            printError("Použití: localnest php versions|install|remove …", json: json)
            exit(2)
        }
        switch positional[1] {
        case "versions":
            let installed = engine.installedPhpVersions()
            let supported = engine.supportedPhpVersions()
            struct VersionRow: Codable {
                var version: String; var installed: Bool; var supported: Bool
                var sizeBytes: Int64?; var legacy: Bool
            }
            func treeSize(_ version: PhpVersion) -> Int64? {
                let dir = (engine.paths.runtimes as NSString).appendingPathComponent("php/\(version.rawValue)")
                guard FileManager.default.fileExists(atPath: dir) else { return nil }
                var total: Int64 = 0
                if let enumerator = FileManager.default.enumerator(atPath: dir) {
                    for case let item as String in enumerator {
                        let full = (dir as NSString).appendingPathComponent(item)
                        if let attrs = try? FileManager.default.attributesOfItem(atPath: full),
                           attrs[.type] as? FileAttributeType == .typeRegular,
                           let size = attrs[.size] as? NSNumber {
                            total += size.int64Value
                        }
                    }
                }
                return total
            }
            var rows = PhpVersion.allCases.compactMap { version -> VersionRow? in
                let isInstalled = installed.contains(version)
                if onlyInstalled && !isInstalled { return nil }
                return VersionRow(version: version.rawValue, installed: isInstalled,
                                  supported: supported.contains(version),
                                  sizeBytes: treeSize(version), legacy: version.isLegacy)
            }
            if json {
                printJSON(rows)
            } else {
                if rows.isEmpty { print("Žádné nainstalované verze PHP") }
                for r in rows {
                    let sizeText = r.sizeBytes.map { " \($0 / 1024 / 1024) MB" } ?? ""
                    print("PHP \(r.version)\(r.legacy ? " (stará verze — jen lokálně)" : "")\(r.installed ? " nainstalováno\(sizeText)" : " nenainstalováno")")
                }
            }
            _ = rows
        case "install":
            guard positional.count >= 3, let version = PhpVersion(rawValue: positional[2]) else {
                printError("Použití: localnest php install <verze>; platné verze: \(PhpVersion.allCases.map { $0.rawValue }.joined(separator: ", "))", json: json)
                exit(2)
            }
            try engine.installPhpVersion(version, extraRoots: fixtureRoots(), progress: progress)
            struct InstallOutput: Codable { var version: String; var installed: Bool }
            if json { printJSON(InstallOutput(version: version.rawValue, installed: true)) }
            else { print("PHP \(version.rawValue) nainstalováno") }
        case "remove":
            guard positional.count >= 3, let version = PhpVersion(rawValue: positional[2]) else {
                printError("Použití: localnest php remove <verze> [--yes]", json: json)
                exit(2)
            }
            if !json && !assumeYes {
                guard confirm("Odebrat PHP \(version.rawValue) z disku?") else { print("Zrušeno"); exit(0) }
            }
            try engine.removePhpVersion(version, force: assumeYes, extraRoots: fixtureRoots())
            struct RemoveOutput: Codable { var version: String; var removed: Bool }
            if json { printJSON(RemoveOutput(version: version.rawValue, removed: true)) }
            else { print("PHP \(version.rawValue) odebráno") }
        default:
            printError("Neznámý příkaz php \(positional[1]) (versions|install|remove)", json: json)
            exit(2)
        }

    case "exec":
        guard positional.count >= 3 else {
            printError("Použití: localnest exec <projekt> -- <příkaz…>", json: json)
            exit(2)
        }
        let code = try engine.exec(projectId: positional[1], argv: Array(positional.dropFirst(2)),
                                   extraRoots: fixtureRoots())
        if code != 0 { exit(code) }

    case "env":
        guard positional.count >= 2 else {
            printError("Použití: localnest env <projekt>", json: json)
            exit(2)
        }
        for line in try engine.envLines(projectId: positional[1], extraRoots: fixtureRoots()) {
            print(line)
        }

    case "dev":
        guard positional.count >= 2, ["start", "stop", "status"].contains(positional[1]) else {
            printError("Použití: localnest dev start|stop|status [<projekt>] [--json]", json: json)
            exit(2)
        }
        struct DevRow: Codable {
            var project: String
            var name: String
            var label: String
            var running: Bool
            var pid: Int?
        }
        func devRows(projectId: String) throws -> [DevRow] {
            try engine.devStatus(projectId: projectId).map {
                DevRow(project: projectId, name: $0.name, label: $0.label, running: $0.running, pid: $0.pid)
            }
        }
        switch positional[1] {
        case "start", "stop":
            guard positional.count >= 3 else {
                printError("Použití: localnest dev \(positional[1]) <projekt>", json: json)
                exit(2)
            }
            let projectId = positional[2]
            _ = try engine.loadAll(extraRoots: fixtureRoots())
            if positional[1] == "start" {
                _ = try engine.devStart(projectId: projectId)
            } else {
                _ = try engine.devStop(projectId: projectId)
            }
            let rows = try devRows(projectId: projectId)
            if json {
                printJSON(rows)
            } else {
                for row in rows {
                    print("\(row.project) \(row.name): \(row.running ? "BĚŽÍ (PID \(row.pid ?? 0))" : "STOP")")
                }
            }
        default: // status
            let projects = try engine.loadAll(extraRoots: fixtureRoots())
            let targets: [Project]
            if positional.count >= 3 {
                guard let one = projects.first(where: { $0.id == positional[2] }) else {
                    printError("Projekt '\(positional[2])' nenalezen", json: json)
                    exit(1)
                }
                targets = [one]
            } else {
                targets = projects.filter { $0.framework == .laravel }
            }
            var allRows: [DevRow] = []
            for project in targets {
                allRows += try devRows(projectId: project.id)
            }
            if json {
                printJSON(allRows)
            } else if allRows.isEmpty {
                print("Žádné Laravel projekty s vývojovými procesy")
            } else {
                for row in allRows {
                    print("\(row.project) \(row.name): \(row.running ? "BĚŽÍ (PID \(row.pid ?? 0))" : "STOP")")
                }
            }
        }

    case "db":
        guard positional.count >= 3 && positional[1] == "info" else {
            printError("Použití: localnest db info <projekt> [--json]", json: json)
            exit(2)
        }
        let info = try engine.projectDbInfo(projectId: positional[2], extraRoots: fixtureRoots())
        if json {
            printJSON(info)
        } else {
            print("Host: \(info.host)")
            print("Port: \(info.port)")
            print("Socket: \(info.socket)")
            print("Databáze: \(info.database)")
            print("Uživatel: \(info.user)")
            print("Heslo: \(info.password)")
        }

    case "migrate":
        guard positional.count >= 2, ["inventory", "export", "import"].contains(positional[1]) else {
            printError("Použití: localnest migrate inventory [<projekt>] | export <projekt> | import <projekt> <soubor> [--json]", json: json)
            exit(2)
        }
        switch positional[1] {
        case "inventory":
            let summaries = try engine.migrationSummaries()
            let rows: [MigrationProjectSummary]
            if positional.count >= 3 {
                guard let one = summaries.first(where: { $0.projectId == positional[2] }) else {
                    printError("Projekt '\(positional[2])' nenalezen", json: json)
                    exit(1)
                }
                rows = [one]
            } else {
                rows = summaries
            }
            if json {
                printJSON(rows)
            } else {
                for r in rows {
                    if let name = r.sourceDbName, let user = r.sourceDbUser {
                        let dumpText = r.dumpSizeBytes.map { "dump \($0 / 1024 / 1024) MB" } ?? "dump zatím není"
                        let tablesText = r.targetTables.map { "cíl: \($0) tabulek" } ?? "cíl: ?"
                        print("\(r.projectId): zdroj \(user)@\(r.sourceDbHost ?? "?")/\(name) → cíl \(r.targetDatabase) (\(tablesText), \(dumpText))")
                    } else {
                        print("\(r.projectId): inventář se nepodařil — \(r.inventoryError ?? "chybí údaje")")
                    }
                }
            }
        case "export":
            guard positional.count >= 3 else {
                printError("Použití: localnest migrate export <projekt>", json: json)
                exit(2)
            }
            let projectId = positional[2]
            let dumpPath = try engine.exportMigrationDump(projectId: projectId)
            let size = (try? FileManager.default.attributesOfItem(atPath: dumpPath)[.size] as? NSNumber)?.int64Value ?? 0
            struct ExportOutput: Codable { var project: String; var dump: String; var sizeBytes: Int64 }
            if json { printJSON(ExportOutput(project: projectId, dump: dumpPath, sizeBytes: size)) }
            else { print("\(projectId): dump exportován do \(dumpPath) (\(size / 1024 / 1024) MB)") }
        default: // import
            guard positional.count >= 4 else {
                printError("Použití: localnest migrate import <projekt> <soubor.sql[.gz]>", json: json)
                exit(2)
            }
            let projectId = positional[2]
            try engine.importMigrationDump(projectId: projectId, dumpPath: positional[3])
            let after = try engine.migrationSummaries().first { $0.projectId == projectId }
            struct ImportOutput: Codable { var project: String; var dump: String; var imported: Bool; var targetTables: Int? }
            if json {
                printJSON(ImportOutput(project: projectId, dump: positional[3], imported: true, targetTables: after?.targetTables))
            } else {
                print("\(projectId): importováno, cílová DB má \(after?.targetTables ?? 0) tabulek")
            }
        }

    case "hosts":
        guard positional.count >= 2, ["status", "install", "remove"].contains(positional[1]) else {
            printError("Použití: localnest hosts status|install|remove [--json]", json: json)
            exit(2)
        }
        func adminCopy(tempPath: String) -> Int32 {
            let quoted = tempPath.replacingOccurrences(of: "'", with: "'\\''")
            let script = "do shell script \"cp '\(quoted)' /etc/hosts\" with administrator privileges"
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            do { try process.run() } catch { return 1 }
            process.waitUntilExit()
            guard process.terminationReason == .exit else { return 1 }
            return process.terminationStatus
        }
        switch positional[1] {
        case "status":
            let installed = engine.hostsBlockInstalled()
            struct HostsStatus: Codable { var blockInstalled: Bool; var marker: String }
            if json { printJSON(HostsStatus(blockInstalled: installed, marker: HostsBlock.beginMarker)) }
            else { print(installed ? "Blok LocalNest je v /etc/hosts zapsaný" : "Blok LocalNest v /etc/hosts není (adresy fungují přes 127.0.0.1 s portem)") }
        case "install", "remove":
            let content = positional[1] == "install"
                ? try engine.hostsFileContent() : try engine.hostsRemovalContent()
            let backup = try engine.backupHostsFile()
            let temp = try engine.writeHostsTemp(content: content)
            let code = adminCopy(tempPath: temp)
            if code != 0 {
                printError("Zápis do /etc/hosts se nezdařil (exit \(code)). Záloha předchozího obsahu: \(backup)", json: json)
                exit(1)
            }
            struct HostsOutput: Codable { var action: String; var backup: String }
            if json { printJSON(HostsOutput(action: positional[1], backup: backup)) }
            else { print("Hotovo. Záloha předchozího /etc/hosts: \(backup)") }
        default:
            break
        }

    case "port80":
        guard positional.count >= 2, ["start", "stop", "status"].contains(positional[1]) else {
            printError("Použití: localnest port80 start|stop|status [--json]", json: json)
            exit(2)
        }
        switch positional[1] {
        case "start":
            try engine.startPort80Proxy()
        case "stop":
            try engine.stopPort80Proxy()
        default:
            break
        }
        let status = engine.port80Status()
        if json {
            printJSON(status)
        } else if status.running {
            print("Adresy bez portu (80/443) běží (PID \(status.pid ?? 0)) — projekty jsou dostupné jen názvem, bez čísla portu.")
        } else {
            print("Adresy bez portu neběží.")
        }

    case "doctor":
        let report = try engine.doctorReport(extraRoots: fixtureRoots())
        if json {
            printJSON(report)
        } else {
            print("LocalNest doctor — \(report.checks.count) kontrol (OK \(report.okCount), varování \(report.warningCount), chyby \(report.errorCount))")
            for check in report.checks {
                let mark = check.status == "ok" ? "OK " : (check.status == "warning" ? "!  " : "X  ")
                print("[\(mark)] \(check.title): \(check.detail)")
            }
        }
        if report.errorCount > 0 { exit(1) }

    case "uninstall-data":
        guard assumeYes else {
            printError("Odinstalování runtime dat vyžaduje --yes (smažou se stažené binárky PHP/MariaDB/Nginx; projekty a databáze zůstanou).", json: json)
            exit(2)
        }
        try engine.uninstallRuntimeData()
        struct UninstallOutput: Codable { var runtimeRemoved: Bool; var dataKept: Bool }
        if json { printJSON(UninstallOutput(runtimeRemoved: true, dataKept: true)) }
        else { print("Runtime binárky odebrány. Projekty, databáze a nastavení v datové složce aplikace zůstávají — runtime se stáhne znovu při příštím startu.") }

    case "logs":
        let projectId = positional.count >= 2 ? positional[1] : nil
        let kind = positional.count >= 3 ? positional[2] : "access"
        guard ["access", "error", "mariadb", "fpm"].contains(kind) || projectId == nil else {
            printError("Druh logu musí být access nebo error", json: false)
            exit(2)
        }
        let path = engine.logFile(projectId: projectId, kind: kind)
        print(engine.tailLog(path: path, lines: tailLines))

    default:
        printError("Neznámý příkaz \(positional[0])", json: json)
        FileHandle.standardError.write(Data((usage + "\n").utf8))
        exit(2)
    }
} catch {
    printError("\(error)", json: json)
    exit(1)
}
