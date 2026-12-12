import Foundation

public struct EngineStatus: Codable {
    public var services: [ServiceState]
    public var httpPort: Int?
    public var mariadbPort: Int?
    public var mariadbSocket: String
    public var phpVersionsInstalled: [String]
    public var projectsCount: Int
}

/// Fasáda jádra pro GUI i CLI — jediný vstupní bod operací (§5 zadání).
public final class LocalDevEngine {
    public let paths: AppPaths
    public let manifest: ManifestFile
    public let store: RegistryStore
    public let installer: RuntimeInstaller
    public let processes: ProcessManager
    public let database: DatabaseManager

    public init(paths: AppPaths = .live, manifest: ManifestFile) {
        self.paths = paths
        self.manifest = manifest
        self.store = RegistryStore(paths: paths)
        self.installer = RuntimeInstaller(paths: paths, manifest: manifest)
        let sharedProcesses = ProcessManager(paths: paths, manifest: manifest)
        self.processes = sharedProcesses
        self.database = DatabaseManager(paths: paths, manifest: manifest, processes: sharedProcesses)
    }

    // MARK: - registry + discovery

    public func defaultRoots() -> [String] {
        let settings = store.loadSettings()
        if !settings.rootFolders.isEmpty { return settings.rootFolders }
        return [(FileManager.default.homeDirectoryForCurrentUser.path as NSString)
            .appendingPathComponent("Sites/dev")]
    }

    /// Sloučí discovery do registru: nové složky zaregistruje (s DB údaji a heslem),
    /// zmizelé vyřadí. Nikdy nesahá do složek projektů (§9/§18).
    @discardableResult
    public func loadAll(extraRoots: [String] = []) throws -> [Project] {
        try paths.ensureDirectories()
        var projects = store.loadProjects().filter {
            FileManager.default.fileExists(atPath: $0.path)
        }
        var secrets = store.loadSecrets()
        let knownPaths = Set(projects.map { $0.path })
        let roots = defaultRoots() + extraRoots.filter { !defaultRoots().contains($0) }
        let discovered = ProjectDiscovery.scan(roots: roots).projects
        var changed = false
        for found in discovered where !knownPaths.contains(found.path) {
            let slug = Slug.unique(Slug.make(found.folderName),
                                   taken: Set(projects.map { $0.id }))
            let dbName = "localdev_" + slug.replacingOccurrences(of: "-", with: "_")
            projects.append(Project(
                id: slug, path: found.path, docroot: found.docroot,
                framework: found.framework, phpVersion: .v83,
                host: "\(slug).localdev",
                database: DatabaseAssignment(instance: "default-11.4", name: dbName, user: dbName)))
            let (password, updated) = store.secret(for: slug, in: secrets)
            _ = password
            secrets = updated
            changed = true
        }
        if changed || projects.count != store.loadProjects().count {
            try store.saveProjects(projects)
            try store.saveSecrets(secrets)
        }
        return projects.sorted { $0.id < $1.id }
    }

    // MARK: - porty

    /// Vybere (nebo potvrdí) volné porty a uloží je do nastavení. Obsazený
    /// cizí port nikdy nesebere — přeskočí na další předvolbu (§15 zadání).
    public func resolvePorts() throws -> (http: Int, mariadb: Int) {
        var settings = store.loadSettings()
        let running = processes.statusAll(phpVersions: [.v83]).contains { $0.name == "nginx" && $0.running }
        func resolve(saved: Int?, presets: [Int]) -> Int {
            if let saved, running || PortPicker.isFree(saved) { return saved }
            if let picked = PortPicker.pickFree(candidates: presets) { return picked }
            return presets[0]
        }
        let http = resolve(saved: settings.httpPort, presets: PortPicker.httpPresets)
        let mariadb = resolve(saved: settings.mariadbPort, presets: PortPicker.mariadbPresets)
        if settings.httpPort != http || settings.mariadbPort != mariadb {
            settings.httpPort = http
            settings.mariadbPort = mariadb
            try store.saveSettings(settings)
        }
        return (http, mariadb)
    }

    // MARK: - start/stop

    public func phpExtensionDir(version: PhpVersion) throws -> String {
        let dir = try paths.runtimeDir(kind: "php", phpVersion: version, manifest: manifest)
        let extensionsRoot = (dir as NSString).appendingPathComponent("lib/php")
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: extensionsRoot) else {
            throw LocalDevError.runtimeNotInstalled("PHP \(version.rawValue): chybí adresář extensionů")
        }
        for item in items {
            let candidate = (extensionsRoot as NSString).appendingPathComponent(item)
            if FileManager.default.fileExists(atPath: (candidate as NSString).appendingPathComponent("opcache.so")) {
                return candidate
            }
        }
        throw LocalDevError.runtimeNotInstalled("PHP \(version.rawValue): nenalezen opcache.so")
    }

    public func startAll(progress: (String) -> Void = { _ in }) throws -> EngineStatus {
        let projects = try loadAll()
        let ports = try resolvePorts()
        try installer.ensureInstalled(phpVersions: PhpVersion.phase1Installed, progress: progress)

        var extDirs: [PhpVersion: String] = [:]
        for version in PhpVersion.phase1Installed {
            extDirs[version] = try phpExtensionDir(version: version)
        }
        try ConfigGenerator.writeAll(
            paths: paths, projects: projects, httpPort: ports.http,
            mariadbPort: ports.mariadb, fpmMode: store.loadSettings().fpmMode,
            phpVersions: PhpVersion.phase1Installed, phpExtensionDirs: extDirs,
            mariadbBasedir: try database.basedir())

        try database.ensureInitialized(progress: progress)
        let mariadbRunning = processes.statusAll(phpVersions: [])
            .first { $0.name == "mariadb" }?.running ?? false
        if !mariadbRunning {
            progress("Startuji MariaDB…")
            try processes.startMariaDB()
        }
        guard database.ping() else {
            throw LocalDevError.serviceFailed("MariaDB neodpovídá na ping přes socket")
        }
        progress("Vytvářím databáze projektů…")
        try database.ensureProjectDatabases(projects: projects, secrets: store.loadSecrets())

        for version in PhpVersion.phase1Installed {
            let running = processes.statusAll(phpVersions: [version])
                .first { $0.name == "php-fpm-\(version.rawValue)" }?.running ?? false
            if !running {
                progress("Startuji PHP-FPM \(version.rawValue)…")
                try processes.startFpm(version: version)
            }
        }
        let nginxRunning = processes.statusAll(phpVersions: [])
            .first { $0.name == "nginx" }?.running ?? false
        if !nginxRunning {
            progress("Startuji Nginx…")
            try processes.startNginx()
        }
        // health check: Nginx musí odpovědět (jinak je start „hotový“ předčasně, §10.1)
        let deadline = Date().addingTimeInterval(10)
        var healthy = false
        while Date() < deadline {
            if processes.httpResponds(port: ports.http) { healthy = true; break }
            Thread.sleep(forTimeInterval: 0.3)
        }
        guard healthy else {
            throw LocalDevError.serviceFailed("Nginx na portu \(ports.http) neodpovídá — viz logy v \(paths.logs)")
        }
        progress("Stack běží na http://127.0.0.1:\(ports.http)")
        return status(projects: projects)
    }

    public func stopAll() throws {
        try processes.stopNginx()
        for version in PhpVersion.phase1Installed {
            try processes.stopFpm(version: version)
        }
        try processes.stopMariaDB()
    }

    public func restartAll(progress: (String) -> Void = { _ in }) throws -> EngineStatus {
        try stopAll()
        return try startAll(progress: progress)
    }

    // MARK: - stav a logy

    public func status(projects: [Project]? = nil) -> EngineStatus {
        let settings = store.loadSettings()
        let list = projects ?? store.loadProjects()
        let installed = PhpVersion.allCases.filter {
            (try? paths.runtimeDir(kind: "php", phpVersion: $0, manifest: manifest)) != nil
        }.map { $0.rawValue }
        return EngineStatus(
            services: processes.statusAll(phpVersions: PhpVersion.phase1Installed),
            httpPort: settings.httpPort, mariadbPort: settings.mariadbPort,
            mariadbSocket: processes.mariadbSocket,
            phpVersionsInstalled: installed, projectsCount: list.count)
    }

    public func logFile(projectId: String?, kind: String) -> String {
        if let projectId {
            return "\(paths.logs)/\(projectId).\(kind == "error" ? "error" : "access").log"
        }
        switch kind {
        case "error": return "\(paths.logs)/nginx-main-error.log"
        case "mariadb": return "\(paths.logs)/mariadbd-error.log"
        case "fpm": return "\(paths.logs)/php83-fpm.log"
        default: return "\(paths.logs)/nginx-access.log"
        }
    }

    public func tailLog(path: String, lines: Int = 50) -> String {
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            return "(log neexistuje: \(path))"
        }
        let all = content.components(separatedBy: "\n")
        return all.suffix(lines).joined(separator: "\n")
    }
}
