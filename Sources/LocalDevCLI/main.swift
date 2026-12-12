import Foundation

// CLI `localdev` — plnohodnotné ovládání bez GUI (zadání §10.3, Fáze 1 subset).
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
  localdev status [--json]
  localdev start [--json]          nastartuje služby (případně nejdřív nainstaluje runtime)
  localdev stop [--json]
  localdev restart [--json]
  localdev site list [--json]
  localdev logs [projekt] [access|error] [--tail N]
"""

let argv = Array(CommandLine.arguments.dropFirst())
let json = argv.contains("--json")
var tailLines = 50
var positional: [String] = []
var i = 0
while i < argv.count {
    let arg = argv[i]
    if arg == "--tail", i + 1 < argv.count, let n = Int(argv[i + 1]) {
        tailLines = n; i += 2; continue
    }
    if arg.hasPrefix("-") && arg != "--json" {
        printError("Neznámý přepínač \(arg)", json: json)
        exit(2)
    }
    if arg != "--json" { positional.append(arg) }
    i += 1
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

let engine: LocalDevEngine
do {
    let manifest = try ManifestFile.load()
    engine = LocalDevEngine(paths: .live, manifest: manifest)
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
    print("LocalDev — stav služeb")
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
        _ = try engine.loadAll(extraRoots: fixtureRoots())
        let status = try engine.startAll(progress: progress)
        if json { printJSON(statusOutput(status)) } else { humanStatus(status) }

    case "stop":
        try engine.stopAll()
        let status = engine.status()
        if json { printJSON(statusOutput(status)) } else { humanStatus(status) }

    case "restart":
        _ = try engine.loadAll(extraRoots: fixtureRoots())
        let status = try engine.restartAll(progress: progress)
        if json { printJSON(statusOutput(status)) } else { humanStatus(status) }

    case "site":
        guard positional.count >= 2 && positional[1] == "list" else {
            printError("Podporováno je jen `localdev site list`", json: json)
            exit(2)
        }
        let projects = try engine.loadAll(extraRoots: fixtureRoots())
        struct SiteRow: Codable {
            var id: String; var path: String; var host: String
            var phpVersion: String; var framework: String; var docroot: String
            var database: String; var databaseUser: String; var databaseInstance: String
        }
        let rows = projects.map {
            SiteRow(id: $0.id, path: $0.path, host: $0.host, phpVersion: $0.phpVersion.rawValue,
                    framework: $0.framework.rawValue, docroot: $0.docroot,
                    database: $0.database.name, databaseUser: $0.database.user,
                    databaseInstance: $0.database.instance)
        }
        if json {
            printJSON(rows)
        } else {
            for r in rows {
                print("\(r.id)  http://\(r.host)  PHP \(r.phpVersion)  \(r.framework)  \(r.path)")
            }
            print("Celkem projektů: \(rows.count)")
        }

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
