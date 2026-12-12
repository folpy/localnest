import Foundation

/// Inicializace a správa výchozí instance MariaDB (§10.6).
/// Kořenový účet lokální instance je bez hesla přes socket (jen lokální provoz);
/// projektové účty mají vygenerovaná hesla v `secrets.json` (0600, mimo projekty).
public final class DatabaseManager {
    public let paths: AppPaths
    public let manifest: ManifestFile
    public let processes: ProcessManager

    public init(paths: AppPaths, manifest: ManifestFile, processes: ProcessManager) {
        self.paths = paths; self.manifest = manifest; self.processes = processes
    }

    public var isInitialized: Bool {
        FileManager.default.fileExists(atPath: (paths.mariadbData as NSString).appendingPathComponent("mysql"))
    }

    /// Prázdný datadir → `mariadb-install-db`. Idempotentní (existující datadir nechá být).
    /// Skript mariadb-install-db nezvládá mezery v cestách (skutečný runtime je pod
    /// „Application Support“), proto mu obě cesty předáváme přes zástupné odkazy
    /// v dočasné složce bez mezer — data skončí ve skutečném datadiru.
    public func ensureInitialized(progress: (String) -> Void) throws {
        if isInitialized { return }
        let basedirReal = try basedir()
        try FileManager.default.createDirectory(atPath: paths.mariadbData, withIntermediateDirectories: true)
        progress("Inicializuji datové složky MariaDB…")
        let fm = FileManager.default
        let tmpRoot = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("LocalNestMariaInit-\(UUID().uuidString)")
        try fm.createDirectory(atPath: tmpRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tmpRoot) }
        let basedirLink = (tmpRoot as NSString).appendingPathComponent("basedir")
        let datadirLink = (tmpRoot as NSString).appendingPathComponent("datadir")
        try fm.createSymbolicLink(atPath: basedirLink, withDestinationPath: basedirReal)
        try fm.createSymbolicLink(atPath: datadirLink, withDestinationPath: paths.mariadbData)
        let installDb = (basedirLink as NSString).appendingPathComponent("bin/mariadb-install-db")
        let r = Shell.run(installDb, [
            "--basedir=\(basedirLink)",
            "--datadir=\(datadirLink)",
            "--auth-root-authentication-method=normal",
            "--skip-test-db",
        ])
        guard r.ok else {
            let detail = (r.stderr + "\n" + r.stdout).trimmingCharacters(in: .whitespacesAndNewlines)
            throw LocalNestError.serviceFailed("Inicializace MariaDB selhala: \(detail)")
        }
    }

    public func basedir() throws -> String {
        let mariadbd = try paths.mariadbBinary(name: "mariadbd", manifest: manifest)
        // bin/mariadbd -> strom je o úroveň výš
        return (mariadbd as NSString).deletingLastPathComponent.components(separatedBy: "/").dropLast().joined(separator: "/")
    }

    /// Jedna dávka SQL přes socket: databáze + uživatelé (localhost i 127.0.0.1)
    /// pro všechny projekty. Idempotentní (IF NOT EXISTS / GRANT se opakují bezpečně).
    public func ensureProjectDatabases(projects: [Project], secrets: [String: String]) throws {
        let client = try paths.mariadbBinary(name: "mariadb", manifest: manifest)
        var statements: [String] = []
        for project in projects {
            guard let password = secrets[project.id] else { continue }
            let db = project.database.name
            let user = project.database.user
            statements.append("CREATE DATABASE IF NOT EXISTS `\(db)` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;")
            for host in ["localhost", "127.0.0.1"] {
                statements.append("CREATE USER IF NOT EXISTS '\(user)'@'\(host)' IDENTIFIED BY '\(password)';")
                // synchronizace hesla s registrem (kdyby se secrets.json obnovil)
                statements.append("ALTER USER '\(user)'@'\(host)' IDENTIFIED BY '\(password)';")
                statements.append("GRANT ALL PRIVILEGES ON `\(db)`.* TO '\(user)'@'\(host)';")
            }
        }
        guard !statements.isEmpty else { return }
        let sql = statements.joined(separator: "\n")
        let r = Shell.run(client, ["-S", processes.mariadbSocket, "-u", "root", "-e", sql])
        guard r.ok else {
            throw LocalNestError.serviceFailed("Vytvoření databází selhalo: \(r.stderr)")
        }
    }

    /// Seznam existujících databází (pro stav DB v GUI seznamu projektů).
    public func existingDatabases() -> Set<String> {
        guard let client = try? paths.mariadbBinary(name: "mariadb", manifest: manifest) else { return [] }
        let r = Shell.run(client, ["-S", processes.mariadbSocket, "-u", "root", "-N", "-e", "SHOW DATABASES;"])
        guard r.ok else { return [] }
        return Set(r.stdout.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    /// Zruší databázi a uživatele projektu (jen při explicitním odebrání projektu).
    public func dropProjectDatabase(_ project: Project) throws {
        let client = try paths.mariadbBinary(name: "mariadb", manifest: manifest)
        let db = project.database.name
        let user = project.database.user
        let sql = "DROP DATABASE IF EXISTS `\(db)`; DROP USER IF EXISTS '\(user)'@'localhost'; DROP USER IF EXISTS '\(user)'@'127.0.0.1';"
        let r = Shell.run(client, ["-S", processes.mariadbSocket, "-u", "root", "-e", sql])
        guard r.ok else {
            throw LocalNestError.serviceFailed("Odebrání databáze projektu selhalo: \(r.stderr)")
        }
    }

    /// Rychlá živost instance přes admin ping.
    public func ping() -> Bool {
        guard let admin = try? paths.mariadbBinary(name: "mariadb-admin", manifest: manifest) else { return false }
        return Shell.run(admin, ["-S", processes.mariadbSocket, "-u", "root", "ping"]).ok
    }
}
