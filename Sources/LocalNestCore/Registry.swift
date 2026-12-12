import Foundation

/// Uživatelské nastavení aplikace. Porty se nikdy nepíšou — aplikace si vybere
/// volný z předvoleb a uloží ho sem (§10.7: v GUI se pak jen zobrazuje/vybírá).
public struct Settings: Codable, Equatable {
    public var httpPort: Int?
    public var httpsPort: Int?
    public var mariadbPort: Int?
    public var rootFolders: [String]
    public var fpmMode: FpmMode
    public var startOnLogin: Bool

    public init(httpPort: Int? = nil, httpsPort: Int? = nil, mariadbPort: Int? = nil,
                rootFolders: [String] = [], fpmMode: FpmMode = .dynamic, startOnLogin: Bool = false) {
        self.httpPort = httpPort; self.httpsPort = httpsPort; self.mariadbPort = mariadbPort
        self.rootFolders = rootFolders; self.fpmMode = fpmMode; self.startOnLogin = startOnLogin
    }
}

/// Centrální registr projektů + nastavení + hesla (§8). Souboryformát JSON;
/// hesla zvlášť v souboru s právy 0600, nikdy v projektech (§14).
public final class RegistryStore {
    public let paths: AppPaths

    public init(paths: AppPaths) { self.paths = paths }

    // MARK: - projekty

    public func loadProjects() -> [Project] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: paths.projectsFile)),
              let list = try? JSONDecoder().decode([Project].self, from: data) else {
            return []
        }
        return list.sorted { $0.id < $1.id }
    }

    public func saveProjects(_ projects: [Project]) throws {
        try writeJSON(projects.sorted { $0.id < $1.id }, to: paths.projectsFile)
    }

    // MARK: - hesla (projekt -> heslo DB; kořenové heslo MariaDB je prázdné - jen lokální socket)

    public func loadSecrets() -> [String: String] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: paths.secretsFile)),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return map
    }

    public func saveSecrets(_ secrets: [String: String]) throws {
        try writeJSON(secrets, to: paths.secretsFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.secretsFile)
    }

    /// Heslo pro projekt; když chybí, vygeneruje se (uživatel ho v GUI nikdy nevymýšlí, §10.7).
    public func secret(for projectId: String, in secrets: [String: String]) -> (password: String, updated: [String: String]) {
        if let existing = secrets[projectId] { return (existing, secrets) }
        var copy = secrets
        copy[projectId] = Self.generatePassword()
        return (copy[projectId]!, copy)
    }

    public static func generatePassword(length: Int = 24) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return String((0..<length).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
    }

    // MARK: - nastavení

    public func loadSettings() -> Settings {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: paths.settingsFile)),
              let settings = try? JSONDecoder().decode(Settings.self, from: data) else {
            return Settings()
        }
        return settings
    }

    public func saveSettings(_ settings: Settings) throws {
        try writeJSON(settings, to: paths.settingsFile)
    }

    private func writeJSON<T: Encodable>(_ value: T, to path: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try data.write(to: URL(fileURLWithPath: path), options: [.atomic])
    }
}

/// Výběr volného portu z předvoleb (čisté funkce + socketový test volnosti).
public enum PortPicker {
    public static let httpPresets = [8080, 8081, 8090, 18080]
    public static let httpsPresets = [8443, 18443]
    public static let mariadbPresets = [3306, 13306, 13307]

    /// Čistá logika nad množinou obsazených portů (testovatelná bez socketů).
    public static func pick(candidates: [Int], occupied: Set<Int>) -> Int? {
        candidates.first { !occupied.contains($0) }
    }

    public static func isFree(_ port: Int) -> Bool {
        // Zkusíme se skutečně navázat na 127.0.0.1:port — cizí službě nic nesebere,
        // při obsazení bind selže a port přeskočíme (§15 zadání).
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port)).bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return bound == 0
    }

    public static func pickFree(candidates: [Int]) -> Int? {
        candidates.first { isFree($0) }
    }
}
