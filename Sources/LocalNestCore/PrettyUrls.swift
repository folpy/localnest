import Foundation
import Darwin

/// Adresy bez portu (varianta D, na žádost uživatele): pomocná privilegovaná
/// instance Nginx naslouchající na 80/443 a obsluhující stejné vygenerované
/// server bloky projektů (jen s převedenými porty). Masters běží jako root
/// (protože <1024), workeři jako aktuální uživatel (`user` direktiva) —
/// soubory projektů tak čte stejná identita jako u běžné instance.
/// Start/stop vyžaduje admin prompt (osascript), nikdy tiše.

public struct Port80Status: Codable, Equatable {
    public var running: Bool
    public var pid: Int?

    public init(running: Bool, pid: Int?) {
        self.running = running; self.pid = pid
    }
}

extension LocalNestEngine {

    public var port80Dir: String { paths.run + "/port80" }

    private var port80ConfPath: String { port80Dir + "/nginx80.conf" }
    private var port80PidPath: String { port80Dir + "/nginx80.pid" }

    /// Připraví konfiguraci port80 instance: kopie aktuálních site bloků
    /// s porty převedenými na 80 (HTTP) a 443 (HTTPS), vč. redirect cílů.
    public func preparePort80Proxy() throws -> (conf: String, dir: String, nginxBin: String) {
        let dir = port80Dir
        let sitesDir = dir + "/sites"
        let fm = FileManager.default
        let settings = store.loadSettings()
        let httpPort = settings.httpPort ?? 8081
        let httpsPort = settings.httpsPort ?? 8443

        try fm.createDirectory(atPath: sitesDir, withIntermediateDirectories: true)
        for sub in ["tmp/client_body", "tmp/proxy", "tmp/fastcgi", "tmp/uwsgi", "tmp/scgi"] {
            try fm.createDirectory(atPath: (dir as NSString).appendingPathComponent(sub),
                                   withIntermediateDirectories: true)
        }
        let sitesSource = paths.run + "/sites"
        guard let siteFiles = try? fm.contentsOfDirectory(atPath: sitesSource), !siteFiles.isEmpty else {
            throw LocalNestError.serviceFailed("Zatím nejsou vygenerované konfigurace projektů — nejdřív spusťte stack tlačítkem Start.")
        }
        for name in siteFiles where name.hasSuffix(".conf") {
            let source = (sitesSource as NSString).appendingPathComponent(name)
            var text = try String(contentsOfFile: source, encoding: .utf8)
            text = text.replacingOccurrences(of: "127.0.0.1:\(httpsPort)", with: "127.0.0.1:443")
            text = text.replacingOccurrences(of: "127.0.0.1:\(httpPort)", with: "127.0.0.1:80")
            if httpsPort != 443 {
                text = text.replacingOccurrences(of: ":\(httpsPort)/", with: ":443/")
            }
            try text.write(toFile: (sitesDir as NSString).appendingPathComponent(name),
                           atomically: true, encoding: .utf8)
        }

        func q(_ path: String) -> String { "\"\(path)\"" }
        let groupName = getgrgid(getgid()).map { String(cString: $0.pointee.gr_name) } ?? "staff"
        let conf = """
        user \(NSUserName()) \(groupName);
        pid \(q(port80PidPath));
        error_log \(q(dir + "/error.log"));
        worker_processes 1;

        events {
            worker_connections 256;
        }

        http {
            access_log \(q(dir + "/access.log"));
            client_max_body_size 256M;
            sendfile on;
            tcp_nopush on;
            gzip on;
            gzip_types text/plain text/css application/javascript application/json image/svg+xml;
            gzip_min_length 1024;
            client_body_temp_path \(q(dir + "/tmp/client_body"));
            proxy_temp_path \(q(dir + "/tmp/proxy"));
            fastcgi_temp_path \(q(dir + "/tmp/fastcgi"));
            uwsgi_temp_path \(q(dir + "/tmp/uwsgi"));
            scgi_temp_path \(q(dir + "/tmp/scgi"));
            include \(q(sitesDir + "/*.conf"));
        }
        """
        try (conf + "\n").write(toFile: port80ConfPath, atomically: true, encoding: .utf8)
        let nginxBin = try paths.nginxBinary(manifest: manifest)
        return (port80ConfPath, dir, nginxBin)
    }

    public func port80Status() -> Port80Status {
        guard let pid = processes.readPid(port80PidPath), DoctorSupport.isProcessAlive(pid: pid) else {
            return Port80Status(running: false, pid: nil)
        }
        let running = processes.isOurProcess(pid: pid, anyOf: [port80ConfPath])
        return Port80Status(running: running, pid: running ? pid : nil)
    }

    /// Spustí privilegovanou instanci na portech 80/443 (admin prompt).
    public func startPort80Proxy() throws {
        if port80Status().running { return }
        let prep = try preparePort80Proxy()
        func sh(_ path: String) -> String {
            "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let command = "\(sh(prep.nginxBin)) -t -c \(sh(prep.conf)) -p \(sh(prep.dir)) && "
            + "\(sh(prep.nginxBin)) -c \(sh(prep.conf)) -p \(sh(prep.dir)) -g 'daemon on;'"
        let code = runAdminShell(command)
        guard code == 0 else {
            throw LocalNestError.serviceFailed("Spuštění adres bez portu bylo zrušeno nebo selhalo (zkontrolujte log v \(port80Dir)/error.log).")
        }
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if port80Status().running { return }
            Thread.sleep(forTimeInterval: 0.25)
        }
        throw LocalNestError.serviceFailed("Adresy bez portu se nepodařilo nastartovat (viz log v \(port80Dir)/error.log).")
    }

    /// Zastaví privilegovanou instanci na portech 80/443 (admin prompt).
    public func stopPort80Proxy() throws {
        guard processes.readPid(port80PidPath) != nil else { return }
        let prep = try preparePort80Proxy()
        func sh(_ path: String) -> String {
            "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let command = "\(sh(prep.nginxBin)) -c \(sh(prep.conf)) -p \(sh(prep.dir)) -s quit"
        let code = runAdminShell(command)
        guard code == 0 else {
            throw LocalNestError.serviceFailed("Zastavení adres bez portu bylo zrušeno nebo selhalo.")
        }
    }

    /// `do shell script "..." with administrator privileges` — systémový dialog
    /// pro heslo správce; bez něj se privilegovaná akce nikdy nespustí.
    func runAdminShell(_ command: String) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "do shell script \"\(command)\" with administrator privileges"]
        do { try process.run() } catch { return 1 }
        process.waitUntilExit()
        guard process.terminationReason == .exit else { return 1 }
        return process.terminationStatus
    }
}
