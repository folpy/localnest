import Foundation
import Darwin

/// Specifikace jednoho vývojového procesu Laravel projektu (fronta, Vite, Pail,
/// Reverb…) odvozená z `composer.json` scripts.dev projektu (§10.3/Fáze 3.5).
public struct DevProcessSpec: Codable, Equatable {
    public var name: String          // slug pro PID/log soubory, např. queue-default-emails
    public var label: String         // český popisek do UI
    public var kind: String          // "php" | "npm" | "shell"
    public var args: [String]        // php: argumenty za php binárkou (artisan …); npm: ["run","dev"]; shell: [příkaz]
    public var marker: String        // podřetězec pro ověření identity procesu v `ps`

    public init(name: String, label: String, kind: String, args: [String], marker: String) {
        self.name = name; self.label = label; self.kind = kind; self.args = args; self.marker = marker
    }

    public var commandDescription: String {
        switch kind {
        case "php": return (["php"] + args).joined(separator: " ")
        case "npm": return "npm " + args.joined(separator: " ")
        default: return args.first ?? kind
        }
    }
}

public struct DevProcessState: Codable, Equatable {
    public var name: String
    public var label: String
    public var running: Bool
    public var pid: Int?

    public init(name: String, label: String, running: Bool, pid: Int?) {
        self.name = name; self.label = label; self.running = running; self.pid = pid
    }
}

/// Odvozuje plán vývojových procesů z composer.json/package.json projektu.
/// `php artisan serve` záměrně vynechává (web obsluhuje LocalNest přes
/// Nginx+FPM) a příkazové přípravky typu `lsof ... kill` také (mohly by zabít
/// i LocalNest na stejném portu).
public enum DevPlanner {

    public static func plan(projectPath: String) -> [DevProcessSpec] {
        var specs: [DevProcessSpec] = []
        var usedNames: Set<String> = []

        func uniqueName(_ base: String) -> String {
            if !usedNames.contains(base) { usedNames.insert(base); return base }
            var i = 2
            while usedNames.contains("\(base)-\(i)") { i += 1 }
            let name = "\(base)-\(i)"
            usedNames.insert(name)
            return name
        }

        func addSpec(_ spec: DevProcessSpec) {
            var copy = spec
            copy.name = uniqueName(spec.name)
            if !specs.contains(where: { $0.commandDescription == copy.commandDescription }) {
                specs.append(copy)
            }
        }

        for command in devScriptCommands(projectPath: projectPath) {
            classify(command, add: addSpec)
        }

        if specs.isEmpty {
            // záložní plán pro projekty bez scripts.dev
            addSpec(DevProcessSpec(name: "queue", label: "Fronta", kind: "php",
                                   args: ["artisan", "queue:listen", "--tries=1"],
                                   marker: "artisan queue:listen"))
            let fm = FileManager.default
            if fm.fileExists(atPath: (projectPath as NSString).appendingPathComponent("vendor/laravel/pail")) {
                addSpec(DevProcessSpec(name: "pail", label: "Logy (Pail)", kind: "php",
                                       args: ["artisan", "pail", "--timeout=0"], marker: "artisan pail"))
            }
            if fm.fileExists(atPath: (projectPath as NSString).appendingPathComponent("vendor/laravel/reverb")),
               broadcastIsReverb(projectPath: projectPath) {
                addSpec(DevProcessSpec(name: "reverb", label: "Reverb (websocket)", kind: "php",
                                       args: ["artisan", "reverb:start"], marker: "artisan reverb:start"))
            }
            if packageDevScript(projectPath: projectPath) != nil {
                addSpec(DevProcessSpec(name: "vite", label: "Vite (frontend)", kind: "npm",
                                       args: ["run", "dev"], marker: "run dev"))
            }
        }
        return specs
    }

    /// Příkazové řetězce z composer.json scripts.dev (prázdné, když skript chybí).
    static func devScriptCommands(projectPath: String) -> [String] {
        let file = (projectPath as NSString).appendingPathComponent("composer.json")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scripts = json["scripts"] as? [String: Any],
              let dev = scripts["dev"] else { return [] }
        if let single = dev as? String { return [single] }
        if let list = dev as? [String] { return list }
        return []
    }

    static func packageDevScript(projectPath: String) -> String? {
        let file = (projectPath as NSString).appendingPathComponent("package.json")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)),
             let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
             let scripts = json["scripts"] as? [String: Any],
             let dev = scripts["dev"] as? String else { return nil }
        return dev
    }

    static func broadcastIsReverb(projectPath: String) -> Bool {
        let file = (projectPath as NSString).appendingPathComponent(".env")
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return false }
        return text.components(separatedBy: "\n").contains { $0.hasPrefix("BROADCAST_CONNECTION=reverb") }
    }

    /// Rozloží řetězce na jednotlivé příkazy (concurrently položky zvlášť) a překlasifikuje je.
    static func classify(_ rawCommand: String, add: (DevProcessSpec) -> Void) {
        let command = rawCommand.trimmingCharacters(in: .whitespaces)
        if command.isEmpty || command.contains("Composer\\Config::") { return }
        if command.contains("lsof") || command.contains("kill -9") { return }

        let subcommands: [String]
        if command.contains("concurrently") {
            let quoted = quotedStrings(in: command)
            // první uvozovaný řetězec bývá paleta barev (#93c5fd,...)
            subcommands = quoted.filter { !$0.hasPrefix("#") && !$0.hasPrefix("-") }
        } else {
            subcommands = [command]
        }

        for sub in subcommands {
            let trimmed = sub.trimmingCharacters(in: .whitespaces)
            if trimmed.contains("artisan serve") { continue } // web obsluhuje LocalNest
            if trimmed.contains("queue:listen") {
                let args = shellTokens(trimmed)
                let queues = value(option: "--queue", in: args) ?? "default"
                let slug = queues.replacingOccurrences(of: ",", with: "-")
                add(DevProcessSpec(name: "queue-\(slug)", label: "Fronta (\(queues))", kind: "php",
                                   args: phpArgs(from: trimmed), marker: "artisan queue:listen"))
            } else if trimmed.contains("reverb:start") {
                add(DevProcessSpec(name: "reverb", label: "Reverb (websocket)", kind: "php",
                                   args: phpArgs(from: trimmed), marker: "artisan reverb:start"))
            } else if trimmed.contains("pail") {
                add(DevProcessSpec(name: "pail", label: "Logy (Pail)", kind: "php",
                                   args: phpArgs(from: trimmed), marker: "artisan pail"))
            } else if trimmed == "vite" || trimmed.contains("npm run dev") || trimmed.hasSuffix("vite") && trimmed.contains("vite") {
                add(DevProcessSpec(name: "vite", label: "Vite (frontend)", kind: "npm",
                                   args: ["run", "dev"], marker: "run dev"))
            } else if trimmed.hasPrefix("php ") {
                let args = phpArgs(from: trimmed)
                let name = Slug.make(args.dropFirst().first ?? "php")
                add(DevProcessSpec(name: name, label: trimmed, kind: "php",
                                   args: args, marker: String(args.dropFirst().first ?? "")))
            } else if !trimmed.isEmpty {
                let first = shellTokens(trimmed).first ?? "shell"
                add(DevProcessSpec(name: Slug.make(first), label: trimmed, kind: "shell",
                                   args: [trimmed], marker: first))
            }
        }
    }

    /// Argumenty za `php` z příkazu (artisan cesta se doplní až při spuštění podle projektu).
    static func phpArgs(from command: String) -> [String] {
        var tokens = shellTokens(command)
        if tokens.first == "php" { tokens.removeFirst() }
        // "artisan" necháváme jako první token; manager ho nahradí absolutní cestou
        return tokens
    }

    static func quotedStrings(in text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        for ch in text {
            if let q = quote {
                if ch == q { result.append(current); current = ""; quote = nil }
                else { current.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            }
        }
        return result
    }

    static func shellTokens(_ command: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quote: Character?
        for ch in command {
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == " " || ch == "\t" {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    static func value(option: String, in args: [String]) -> String? {
        for arg in args where arg.hasPrefix(option + "=") {
            return String(arg.dropFirst(option.count + 1))
        }
        return nil
    }
}

// MARK: - správa běžících procesů (PID soubory v run/dev)

extension LocalNestEngine {

    private func devPidPath(projectId: String, name: String) -> String {
        let safe = name.replacingOccurrences(of: "[^a-zA-Z0-9-]", with: "-", options: .regularExpression)
        return "\(paths.run)/dev/\(projectId)-\(safe).pid"
    }

    private func devLogPath(projectId: String, name: String) -> String {
        let safe = name.replacingOccurrences(of: "[^a-zA-Z0-9-]", with: "-", options: .regularExpression)
        return "\(paths.logs)/\(projectId)-dev-\(safe).log"
    }

    public func devPlan(projectId: String) throws -> [DevProcessSpec] {
        let projects = try loadAll()
        guard let project = projects.first(where: { $0.id == projectId }) else {
            throw LocalNestError.serviceFailed("Projekt '\(projectId)' nenalezen")
        }
        return DevPlanner.plan(projectPath: project.path)
    }

    public func devStatus(projectId: String) throws -> [DevProcessState] {
        let plan = try devPlan(projectId: projectId)
        // Jedno `ps` pro všechny PID najednou (periodický refresh z GUI pak
        // nespouští proces pro každý vývojový proces zvlášť).
        var commandsByPid: [Int: String] = [:]
        let pids = plan.compactMap { devPid(projectId: projectId, name: $0.name) }
        if !pids.isEmpty {
            let r = Shell.run("/bin/ps", ["-p", pids.map(String.init).joined(separator: ","), "-o", "pid=,command="])
            if r.ok {
                for line in r.stdout.components(separatedBy: "\n") {
                    let parts = line.split(separator: " ", maxSplits: 1)
                    if parts.count == 2, let pid = Int(parts[0]) {
                        commandsByPid[pid] = String(parts[1])
                    }
                }
            }
        }
        return plan.map { spec in
            let pid = devPid(projectId: projectId, name: spec.name)
            let running = pid != nil && (commandsByPid[pid!] ?? "").contains(spec.marker)
            return DevProcessState(name: spec.name, label: spec.label, running: running, pid: pid)
        }
    }

    public func devStart(projectId: String) throws -> [DevProcessState] {
        let projects = try loadAll()
        guard let project = projects.first(where: { $0.id == projectId }) else {
            throw LocalNestError.serviceFailed("Projekt '\(projectId)' nenalezen")
        }
        try FileManager.default.createDirectory(atPath: paths.run + "/dev", withIntermediateDirectories: true)
        let plan = DevPlanner.plan(projectPath: project.path)
        let phpBin = try paths.phpBinary(version: project.phpVersion, manifest: manifest)
        let artisanPath = (project.path as NSString).appendingPathComponent("artisan")

        for spec in plan where !devProcessRunning(spec: spec, projectId: projectId) {
            let logPath = devLogPath(projectId: projectId, name: spec.name)
            FileManager.default.createFile(atPath: logPath, contents: nil)
            let process = Process()
            process.currentDirectoryURL = URL(fileURLWithPath: project.path)
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "")
            environment["LOCALNEST_PHP_VERSION"] = project.phpVersion.rawValue
            environment["LOCALNEST_PROJECT"] = project.id
            switch spec.kind {
            case "php":
                var args = spec.args
                if args.first == "artisan" { args[0] = artisanPath }
                process.executableURL = URL(fileURLWithPath: phpBin)
                process.arguments = args
            case "npm":
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-lc", "exec npm run dev"]
            default:
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-lc", "exec " + (spec.args.first ?? "true")]
            }
            process.environment = environment
            if let handle = FileHandle(forWritingAtPath: logPath) {
                process.standardOutput = handle
                process.standardError = handle
            }
            do {
                try process.run()
            } catch {
                throw LocalNestError.serviceFailed("Proces \(spec.label) se nepodařilo spustit: \(error.localizedDescription)")
            }
            let pid = process.processIdentifier
            try "\(pid)\n".write(toFile: devPidPath(projectId: projectId, name: spec.name),
                                  atomically: true, encoding: .utf8)
            Thread.sleep(forTimeInterval: 0.4)
        }
        return try devStatus(projectId: projectId)
    }

    @discardableResult
    public func devStop(projectId: String) throws -> [DevProcessState] {
        let plan = try devPlan(projectId: projectId)
        for spec in plan {
            guard let pid = devPid(projectId: projectId, name: spec.name) else { continue }
            guard devProcessRunning(spec: spec, projectId: projectId) else {
                try? FileManager.default.removeItem(atPath: devPidPath(projectId: projectId, name: spec.name))
                continue
            }
            stopProcessTree(pid: pid)
            try? FileManager.default.removeItem(atPath: devPidPath(projectId: projectId, name: spec.name))
        }
        return try devStatus(projectId: projectId)
    }

    private func devPid(projectId: String, name: String) -> Int? {
        processes.readPid(devPidPath(projectId: projectId, name: name))
    }

    private func devProcessRunning(spec: DevProcessSpec, projectId: String) -> Bool {
        guard let pid = devPid(projectId: projectId, name: spec.name) else { return false }
        let r = Shell.run("/bin/ps", ["-p", "\(pid)", "-o", "command="])
        guard r.ok else { return false }
        return r.stdout.contains(spec.marker)
    }

    /// SIGTERM celému stromu procesu (nejdřív potomci), po grace periodě SIGKILL zbytku.
    /// Volat jen po ověření identity kořene (volající to dělá přes devProcessRunning).
    private func stopProcessTree(pid: Int) {
        let descendants = descendantPids(of: pid)
        for child in descendants.reversed() { kill(pid_t(child), SIGTERM) }
        kill(pid_t(pid), SIGTERM)
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if kill(pid_t(pid), 0) != 0 { return }
            Thread.sleep(forTimeInterval: 0.2)
        }
        for child in descendants where kill(pid_t(child), 0) == 0 { kill(pid_t(child), SIGKILL) }
        if kill(pid_t(pid), 0) == 0 { kill(pid_t(pid), SIGKILL) }
    }

    private func descendantPids(of root: Int) -> [Int] {
        let r = Shell.run("/bin/ps", ["-axo", "pid=,ppid="])
        guard r.ok else { return [] }
        var childrenOf: [Int: [Int]] = [:]
        for line in r.stdout.components(separatedBy: "\n") {
            let parts = line.split(separator: " ").compactMap { Int($0) }
            guard parts.count == 2 else { continue }
            childrenOf[parts[1], default: []].append(parts[0])
        }
        var result: [Int] = []
        var queue = childrenOf[root] ?? []
        var index = 0
        while index < queue.count {
            let pid = queue[index]
            index += 1
            result.append(pid)
            queue.append(contentsOf: childrenOf[pid] ?? [])
        }
        return result
    }
}
