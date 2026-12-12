import Foundation
import Darwin

public struct ServiceState: Codable {
    public var name: String        // "nginx" | "php-fpm-8.3" | "mariadb"
    public var running: Bool
    public var pid: Int?
    public var detail: String

    public init(name: String, running: Bool, pid: Int?, detail: String) {
        self.name = name; self.running = running; self.pid = pid; self.detail = detail
    }
}

/// Spravuje procesy služeb: PID soubory v run/, ověření identity před každým signálem
/// (zabíjí se jen proces, jehož cesta k binárce aplikace poznává — §9/§18 zadání).
public final class ProcessManager {
    public let paths: AppPaths
    public let manifest: ManifestFile
    private var detachedChildren: [Process] = []

    public init(paths: AppPaths, manifest: ManifestFile) {
        self.paths = paths; self.manifest = manifest
    }

    // MARK: - pomocné kontroly

    public func readPid(_ file: String) -> Int? {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8),
              let pid = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return pid > 0 ? pid : nil
    }

    /// Čistá kontrola identity z výstupu `ps` (testovatelná bez živých procesů).
    public static func commandMatches(_ psCommandOutput: String, expectedBinaryPath: String) -> Bool {
        psCommandOutput.contains(expectedBinaryPath)
    }

    public func isOurProcess(pid: Int, expectedBinaryPath: String) -> Bool {
        isOurProcess(pid: pid, anyOf: [expectedBinaryPath])
    }

    /// Stačí shoda jednoho ze značek. PHP-FPM si přepisuje titulky procesu
    /// („php-fpm: master process (…/php83-fpm.conf)“) — cesta k binárce v `ps`
    /// není, proto u FPM přijímáme i cestu k našemu konfiguračnímu souboru.
    public func isOurProcess(pid: Int, anyOf markers: [String]) -> Bool {
        let r = Shell.run("/bin/ps", ["-p", "\(pid)", "-o", "command="])
        guard r.ok else { return false }
        return markers.contains { Self.commandMatches(r.stdout, expectedBinaryPath: $0) }
    }

    private func waitForProcessExit(pid: Int, timeoutSeconds: Double = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if kill(pid_t(pid), 0) != 0 && errno == ESRCH { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return kill(pid_t(pid), 0) != 0
    }

    public func waitForSocket(_ path: String, timeoutSeconds: Double = 15) -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: path) { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return FileManager.default.fileExists(atPath: path)
    }

    /// HTTP health check (stačí jakákoli odpověď — i 404 od výchozího serveru).
    public func httpResponds(port: Int, hostHeader: String? = nil) -> Bool {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!)
        request.timeoutInterval = 3
        if let hostHeader { request.setValue(hostHeader, forHTTPHeaderField: "Host") }
        let sem = DispatchSemaphore(value: 0)
        var responded = false
        URLSession.shared.dataTask(with: request) { _, response, error in
            responded = (response != nil && error == nil)
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 5)
        return responded
    }

    private func runOrThrow(_ exe: String, _ args: [String], _ what: String) throws -> Shell.Result {
        let r = Shell.run(exe, args)
        guard r.ok else {
            let detail = (r.stderr + r.stdout).trimmingCharacters(in: .whitespacesAndNewlines)
            throw LocalNestError.serviceFailed("\(what) selhalo: \(detail)")
        }
        return r
    }

    // MARK: - Nginx

    public func nginxPid() -> Int? { readPid(paths.run + "/nginx.pid") }

    public func startNginx() throws {
        let nginx = try paths.nginxBinary(manifest: manifest)
        let conf = paths.run + "/nginx.conf"
        _ = try runOrThrow(nginx, ["-t", "-c", conf, "-p", paths.run], "Ověření nginx konfigurace")
        _ = try runOrThrow(nginx, ["-c", conf, "-p", paths.run, "-g", "daemon on;"], "Start Nginx")
    }

    /// Reload po změně konfigurace (přepnutí PHP verze projektu): nejdřív `nginx -t`,
    /// při chybě zůstává běžet starý platný config (§5 zadání).
    public func reloadNginx() throws {
        guard let pid = nginxPid() else { return }
        let nginx = try paths.nginxBinary(manifest: manifest)
        guard isOurProcess(pid: pid, expectedBinaryPath: nginx) else { return }
        _ = try runOrThrow(nginx, ["-t", "-c", paths.run + "/nginx.conf", "-p", paths.run],
                           "Ověření nginx konfigurace před reloadem")
        _ = try runOrThrow(nginx, ["-c", paths.run + "/nginx.conf", "-p", paths.run, "-s", "reload"],
                           "Reload Nginx")
    }

    public func stopNginx() throws {
        guard let pid = nginxPid() else { return }
        let nginx = try paths.nginxBinary(manifest: manifest)
        guard isOurProcess(pid: pid, expectedBinaryPath: nginx) else { return }
        _ = Shell.run(nginx, ["-c", paths.run + "/nginx.conf", "-p", paths.run, "-s", "quit"])
        if !waitForProcessExit(pid: pid, timeoutSeconds: 8) {
            kill(pid_t(pid), SIGQUIT)
            _ = waitForProcessExit(pid: pid, timeoutSeconds: 5)
        }
    }

    // MARK: - PHP-FPM

    public func fpmPid(version: PhpVersion) -> Int? {
        readPid("\(paths.run)/php\(version.rawValue.replacingOccurrences(of: ".", with: ""))-fpm.pid")
    }

    public func startFpm(version: PhpVersion) throws {
        let fpm = try paths.phpFpmBinary(version: version, manifest: manifest)
        let pool = "php" + version.rawValue.replacingOccurrences(of: ".", with: "")
        let conf = "\(paths.run)/\(pool)-fpm.conf"
        let ini = "\(paths.run)/\(pool).ini"
        var args = ["-t", "-y", conf]
        if FileManager.default.fileExists(atPath: ini) { args += ["-c", ini] }
        _ = try runOrThrow(fpm, args, "Ověření php-fpm konfigurace")
        args = ["-y", conf]
        if FileManager.default.fileExists(atPath: ini) { args += ["-c", ini] }
        _ = try runOrThrow(fpm, args, "Start PHP-FPM \(version.rawValue)")
    }

    public func stopFpm(version: PhpVersion) throws {
        guard let pid = fpmPid(version: version) else { return }
        let fpm = try paths.phpFpmBinary(version: version, manifest: manifest)
        let pool = "php" + version.rawValue.replacingOccurrences(of: ".", with: "")
        let conf = "\(paths.run)/\(pool)-fpm.conf"
        guard isOurProcess(pid: pid, anyOf: [fpm, conf]) else { return }
        kill(pid_t(pid), SIGQUIT)
        _ = waitForProcessExit(pid: pid, timeoutSeconds: 8)
    }

    // MARK: - MariaDB

    public func mariadbPid() -> Int? { readPid(paths.run + "/mariadbd.pid") }
    public var mariadbSocket: String { paths.run + "/mariadb.sock" }

    public func startMariaDB() throws {
        let mariadbd = try paths.mariadbBinary(name: "mariadbd", manifest: manifest)
        let logPath = paths.logs + "/mariadbd-stdout.log"
        FileManager.default.createFile(atPath: logPath, contents: nil)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: mariadbd)
        process.arguments = ["--defaults-file=\(paths.run)/mariadb.cnf"]
        if let handle = FileHandle(forWritingAtPath: logPath) {
            process.standardOutput = handle
            process.standardError = handle
        }
        do {
            try process.run()
        } catch {
            throw LocalNestError.serviceFailed("Start MariaDB selhal: \(error.localizedDescription)")
        }
        detachedChildren.append(process)
        guard waitForSocket(mariadbSocket, timeoutSeconds: 20) else {
            throw LocalNestError.serviceFailed("MariaDB se nenastartovala (socket \(mariadbSocket) se neobjevil; viz logy)")
        }
    }

    public func stopMariaDB() throws {
        guard let pid = mariadbPid() else { return }
        let mariadbd = try paths.mariadbBinary(name: "mariadbd", manifest: manifest)
        guard isOurProcess(pid: pid, expectedBinaryPath: mariadbd) else { return }
        // graceful shutdown přes admin klienta; až pak případně SIGTERM. Nikdy SIGKILL (§10.1).
        if let admin = try? paths.mariadbBinary(name: "mariadb-admin", manifest: manifest) {
            _ = Shell.run(admin, ["-S", mariadbSocket, "-u", "root", "shutdown"])
        }
        if !waitForProcessExit(pid: pid, timeoutSeconds: 12) {
            kill(pid_t(pid), SIGTERM)
            _ = waitForProcessExit(pid: pid, timeoutSeconds: 8)
        }
    }

    // MARK: - stav

    public func statusAll(phpVersions: [PhpVersion]) -> [ServiceState] {
        var states: [ServiceState] = []
        if let nginx = try? paths.nginxBinary(manifest: manifest), let pid = nginxPid() {
            let running = isOurProcess(pid: pid, expectedBinaryPath: nginx)
            states.append(ServiceState(name: "nginx", running: running, pid: running ? pid : nil,
                                       detail: running ? "běží" : "zastavený (zastaralý PID soubor)"))
        } else {
            states.append(ServiceState(name: "nginx", running: false, pid: nil, detail: "nenainstalovaný"))
        }
        for version in phpVersions {
            let name = "php-fpm-\(version.rawValue)"
            if let fpm = try? paths.phpFpmBinary(version: version, manifest: manifest), let pid = fpmPid(version: version) {
                let pool = "php" + version.rawValue.replacingOccurrences(of: ".", with: "")
                let conf = "\(paths.run)/\(pool)-fpm.conf"
                let running = isOurProcess(pid: pid, anyOf: [fpm, conf])
                states.append(ServiceState(name: name, running: running, pid: running ? pid : nil,
                                           detail: running ? "běží" : "zastavený (zastaralý PID soubor)"))
            } else {
                states.append(ServiceState(name: name, running: false, pid: nil, detail: "nenainstalovaný"))
            }
        }
        if let mariadbd = try? paths.mariadbBinary(name: "mariadbd", manifest: manifest), let pid = mariadbPid() {
            let running = isOurProcess(pid: pid, expectedBinaryPath: mariadbd)
            states.append(ServiceState(name: nameForMaria(), running: running, pid: running ? pid : nil,
                                       detail: running ? "běží" : "zastavený (zastaralý PID soubor)"))
        } else {
            states.append(ServiceState(name: nameForMaria(), running: false, pid: nil, detail: "nenainstalovaný"))
        }
        return states
    }

    private func nameForMaria() -> String { "mariadb" }
}
