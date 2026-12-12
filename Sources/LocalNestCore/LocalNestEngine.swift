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
public final class LocalNestEngine {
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
    /// zmizelé vyřadí. Nikdy nesahá do složek projektů (§9/§18) — `.php-version`
    /// vzniká až při vědomém přiřazení verze (setPhpVersion).
    @discardableResult
    public func loadAll(extraRoots: [String] = []) throws -> [Project] {
        try paths.ensureDirectories()
        var projects = store.loadProjects().filter {
            FileManager.default.fileExists(atPath: $0.path)
        }
        var secrets = store.loadSecrets()
        // Jednorázová migrace hostů z éry LocalDev (*.localdev → *.localnest).
        // Jména databází a účtů se záměrně NEmění (jinak by se rozbilo přihlášení).
        var hostsMigrated = 0
        for index in projects.indices where projects[index].host.hasSuffix(".localdev") {
            projects[index].host = String(projects[index].host.dropLast(".localdev".count)) + ".localnest"
            hostsMigrated += 1
        }
        if hostsMigrated > 0 {
            let stamp = ISO8601DateFormatter().string(from: Date())
            let line = "[\(stamp)] Migrace hostů *.localdev → *.localnest u \(hostsMigrated) projektů (jména databází zůstávají localdev_*).\n"
            let logPath = (paths.base as NSString).appendingPathComponent("migration.log")
            if let existing = try? String(contentsOfFile: logPath, encoding: .utf8) {
                try? (existing + line).write(toFile: logPath, atomically: true, encoding: .utf8)
            } else {
                try? line.write(toFile: logPath, atomically: true, encoding: .utf8)
            }
            FileHandle.standardError.write(Data(line.utf8))
        }
        let knownPaths = Set(projects.map { $0.path })
        let roots = defaultRoots() + extraRoots.filter { !defaultRoots().contains($0) }
        let discovered = ProjectDiscovery.scan(roots: roots).projects
        var changed = false
        for found in discovered where !knownPaths.contains(found.path) {
            let slug = Slug.unique(Slug.make(found.folderName),
                                   taken: Set(projects.map { $0.id }))
            let dbName = "localnest_" + slug.replacingOccurrences(of: "-", with: "_")
            // výchozí verze = doporučení advisor (je to jen nabídka, uživatel může změnit)
            let suggested = VersionAdvisor.suggest(path: found.path).version ?? .v83
            projects.append(Project(
                id: slug, path: found.path, docroot: found.docroot,
                framework: found.framework, phpVersion: suggested,
                host: "\(slug).localnest",
                database: DatabaseAssignment(instance: "default-11.4", name: dbName, user: dbName)))
            let (password, updated) = store.secret(for: slug, in: secrets)
            _ = password
            secrets = updated
            changed = true
        }
        if changed || hostsMigrated > 0 || projects.count != store.loadProjects().count {
            try store.saveProjects(projects)
            try store.saveSecrets(secrets)
        }
        return projects.sorted { $0.id < $1.id }
    }

    // MARK: - přidání a odebrání projektu (dialog / přetažení v GUI)

    /// Zaregistruje projekt ze zvolené složky (dialog „Přidat projekt“ nebo drag&drop).
    /// Složka musí být web (marker podle §10.2); už zaregistrovaná složka se jen vrátí.
    @discardableResult
    public func registerProject(atPath rawPath: String) throws -> Project {
        let path = (rawPath as NSString).standardizingPath
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw LocalNestError.serviceFailed("Složka neexistuje: \(path)")
        }
        guard ProjectDiscovery.isWebFolder(path) else {
            throw LocalNestError.serviceFailed(
                "Složka \(path) neobsahuje web (chybí index.php, wp-config.php, composer.json, artisan nebo config/autoload.php).")
        }
        var projects = try loadAll()
        if let existing = projects.first(where: { $0.path == path }) {
            return existing
        }
        let folderName = (path as NSString).lastPathComponent
        let slug = Slug.unique(Slug.make(folderName), taken: Set(projects.map { $0.id }))
        let dbName = "localnest_" + slug.replacingOccurrences(of: "-", with: "_")
        let suggested = VersionAdvisor.suggest(path: path).version ?? .v83
        let project = Project(
            id: slug, path: path,
            docroot: ProjectDiscovery.detectDocroot(path: path),
            framework: ProjectDiscovery.detectFramework(path: path),
            phpVersion: suggested,
            host: "\(slug).localnest",
            database: DatabaseAssignment(instance: "default-11.4", name: dbName, user: dbName))
        projects.append(project)
        var secrets = store.loadSecrets()
        let (_, updatedSecrets) = store.secret(for: slug, in: secrets)
        secrets = updatedSecrets
        try store.saveProjects(projects)
        try store.saveSecrets(secrets)
        // databázi založit hned, pokud instance běží (jinak vznikne při příštím startu)
        let mariadbRunning = processes.statusAll(phpVersions: [])
            .first { $0.name == "mariadb" }?.running ?? false
        if mariadbRunning {
            try database.ensureProjectDatabases(projects: [project], secrets: secrets)
        }
        try reloadIfRunning(projects: projects)
        return project
    }

    /// Odebere projekt z registru (a při běžící MariaDB i jeho databázi/uživatele).
    /// Soubory projektu na disku se nedotýkají.
    public func unregisterProject(projectId: String) throws {
        var projects = try loadAll()
        guard let index = projects.firstIndex(where: { $0.id == projectId }) else {
            throw LocalNestError.serviceFailed("Projekt '\(projectId)' nenalezen")
        }
        let removed = projects.remove(at: index)
        try store.saveProjects(projects)
        var secrets = store.loadSecrets()
        secrets.removeValue(forKey: projectId)
        if !secrets.isEmpty || FileManager.default.fileExists(atPath: paths.secretsFile) {
            try store.saveSecrets(secrets)
        }
        let mariadbRunning = processes.statusAll(phpVersions: [])
            .first { $0.name == "mariadb" }?.running ?? false
        if mariadbRunning {
            try database.dropProjectDatabase(removed)
        }
        try reloadIfRunning(projects: projects)
    }

    // MARK: - verze PHP (instalace, přiřazení, odstranění)

    public func installedPhpVersions() -> [PhpVersion] {
        PhpVersion.allCases.filter {
            (try? paths.runtimeDir(kind: "php", phpVersion: $0, manifest: manifest)) != nil
        }
    }

    public func supportedPhpVersions() -> [PhpVersion] {
        PhpVersion.allCases.filter { (try? manifest.bottle(kind: "php", phpVersion: $0)) != nil }
    }

    private func fpmRunning(_ version: PhpVersion) -> Bool {
        processes.statusAll(phpVersions: [version])
            .first { $0.name == "php-fpm-\(version.rawValue)" }?.running ?? false
    }

    private func nginxRunning() -> Bool {
        processes.statusAll(phpVersions: []).first { $0.name == "nginx" }?.running ?? false
    }

    public func phpExtensionDir(version: PhpVersion) throws -> String {
        let dir = try paths.runtimeDir(kind: "php", phpVersion: version, manifest: manifest)
        let extensionsRoot = (dir as NSString).appendingPathComponent("lib/php")
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: extensionsRoot) else {
            throw LocalNestError.runtimeNotInstalled("PHP \(version.rawValue): chybí adresář extensionů")
        }
        for item in items {
            let candidate = (extensionsRoot as NSString).appendingPathComponent(item)
            if FileManager.default.fileExists(atPath: (candidate as NSString).appendingPathComponent("opcache.so")) {
                return candidate
            }
        }
        throw LocalNestError.runtimeNotInstalled("PHP \(version.rawValue): nenalezen opcache.so")
    }

    private func regenerateConfigs(projects: [Project]) throws {
        let ports = try resolvePorts()
        var extDirs: [PhpVersion: String] = [:]
        for version in installedPhpVersions() {
            if let dir = try? phpExtensionDir(version: version) { extDirs[version] = dir }
        }
        try ConfigGenerator.writeAll(
            paths: paths, projects: projects, httpPort: ports.http,
            mariadbPort: ports.mariadb, settings: store.loadSettings(),
            phpVersions: Array(extDirs.keys).sorted(), phpExtensionDirs: extDirs,
            mariadbBasedir: try database.basedir())
    }

    /// Přegeneruje configy a pokud stack běží, nastartuje chybějící FPM pool a udělá reload Nginxu.
    private func reloadIfRunning(projects: [Project]) throws {
        guard nginxRunning() else { return }
        try regenerateConfigs(projects: projects)
        for version in installedPhpVersions() where !fpmRunning(version) {
            try processes.startFpm(version: version)
        }
        try processes.reloadNginx()
    }

    public func installPhpVersion(_ version: PhpVersion, extraRoots: [String] = [],
                                  progress: @escaping (String) -> Void = { _ in }) throws {
        // u 5.6 se strom nahrazuje vlastním buildem — běžící pool nejdřív zastavit
        if version == .v56 && fpmRunning(.v56) { try? processes.stopFpm(version: .v56) }
        progress("Instaluji PHP \(version.rawValue)…")
        try installer.ensureInstalled(phpVersions: [version], progress: progress)
        try installer.ensureTools(progress: progress)
        try ensureShims()
        let projects = try loadAll(extraRoots: extraRoots)
        try reloadIfRunning(projects: projects)
    }

    public func removePhpVersion(_ version: PhpVersion, force: Bool = false,
                                  extraRoots: [String] = []) throws {
        let projects = try loadAll(extraRoots: extraRoots)
        let users = projects.filter { $0.phpVersion == version }.map { $0.id }
        if !users.isEmpty && !force {
            throw LocalNestError.serviceFailed(
                "PHP \(version.rawValue) používají projekty: \(users.joined(separator: ", ")). Odebrání přes --force.")
        }
        if fpmRunning(version) { try? processes.stopFpm(version: version) }
        let dir = (paths.runtimes as NSString).appendingPathComponent("php/\(version.rawValue)")
        if FileManager.default.fileExists(atPath: dir) {
            try FileManager.default.removeItem(atPath: dir)
        }
        try reloadIfRunning(projects: projects)
    }

    /// Vědomé přiřazení verze projektu (§8): registr + `.php-version` v projektu + reload.
    @discardableResult
    public func setPhpVersion(projectId: String, version: PhpVersion, extraRoots: [String] = [],
                              installIfNeeded: Bool = true,
                              progress: @escaping (String) -> Void = { _ in }) throws -> Project {
        var projects = try loadAll(extraRoots: extraRoots)
        guard let index = projects.firstIndex(where: { $0.id == projectId }) else {
            throw LocalNestError.serviceFailed("Projekt '\(projectId)' nenalezen (viz `localnest site list`)")
        }
        if installIfNeeded && !installedPhpVersions().contains(version) {
            try installer.ensureInstalled(phpVersions: [version], progress: progress)
            try installer.ensureTools(progress: progress)
        }
        projects[index].phpVersion = version
        try store.saveProjects(projects)
        let file = (projects[index].path as NSString).appendingPathComponent(".php-version")
        try (version.rawValue + "\n").write(toFile: file, atomically: true, encoding: .utf8)
        try ensureShims()
        try reloadIfRunning(projects: projects)
        return projects[index]
    }

    // MARK: - shimy pro terminál (§9 Fáze 2 bod 4)

    /// Zapíše `bin/php`, `bin/composer`, `bin/php-fpm` do Application Support/LocalNest/bin.
    /// Shim hledá `.php-version` od aktuální složky nahoru; bez něj bere nejvyšší nainstalovanou verzi.
    public func ensureShims() throws {
        try FileManager.default.createDirectory(atPath: paths.shimsDir, withIntermediateDirectories: true)
        let base = paths.base
        let versionList = PhpVersion.allCases.reversed().map { $0.rawValue }.joined(separator: " ")
        let resolver = """
        BASE="\(base)"
        # přednost: LOCALNEST_* prostředí, pak staré LOCALDEV_* (otevřené terminály), pak .php-version
        ver="${LOCALNEST_PHP_VERSION:-$LOCALDEV_PHP_VERSION}"
        if [ -z "$ver" ]; then
          dir="$PWD"
          while [ "$dir" != "/" ]; do
            if [ -f "$dir/.php-version" ]; then ver=$(tr -d ' \\r\\n\\t' < "$dir/.php-version"); break; fi
            dir=$(dirname "$dir")
          done
        fi
        if [ -z "$ver" ]; then
          for v in \(versionList); do
            if [ -d "$BASE/runtimes/php/$v" ]; then ver="$v"; break; fi
          done
        fi
        """
        func writeShim(_ name: String, _ body: String) throws {
            let path = (paths.shimsDir as NSString).appendingPathComponent(name)
            try body.write(toFile: path, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        }
        try writeShim("php", """
        #!/bin/zsh
        # LocalNest php shim — verze podle .php-version v aktuální složce projektu (nebo nejvyšší nainstalovaná).
        \(resolver)
        bin=$(echo "$BASE"/runtimes/php/$ver/*/bin/php)
        if [ ! -x "$bin" ]; then echo "LocalNest: PHP ${ver:-?} není nainstalované (localnest php install ${ver:-<verze>})" >&2; exit 127; fi
        exec "$bin" "$@"
        """)
        try writeShim("php-fpm", """
        #!/bin/zsh
        # LocalNest php-fpm shim — verze podle .php-version (nebo nejvyšší nainstalovaná).
        \(resolver)
        bin=$(echo "$BASE"/runtimes/php/$ver/*/sbin/php-fpm)
        if [ ! -x "$bin" ]; then echo "LocalNest: PHP ${ver:-?} není nainstalované" >&2; exit 127; fi
        exec "$bin" "$@"
        """)
        try writeShim("composer", """
        #!/bin/zsh
        # LocalNest composer shim — běží pod PHP verze aktuálního projektu.
        BASE="\(base)"
        exec "$(dirname "$0")/php" "$BASE/runtimes/tools/composer.phar" "$@"
        """)
        // aliasy CLI: `localnest` (nový název) + `localdev` (dočasný alias z éry LocalDev,
        // odstraní se ve Fázi 5 — do té doby nesmí skriptům s `localdev` přestat fungovat)
        var cliTarget: String?
        let argv0 = ProcessInfo.processInfo.arguments.first ?? ""
        let argv0Base = (argv0 as NSString).lastPathComponent
        if argv0Base == "localnest" || argv0Base == "localdev" {
            cliTarget = argv0.hasPrefix("/") ? argv0 :
                ((FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(argv0) as NSString).standardizingPath
        } else if let bundled = Bundle.main.path(forResource: "localnest", ofType: nil) {
            cliTarget = bundled
        }
        if let cliTarget {
            for alias in ["localnest", "localdev"] {
                let aliasPath = (paths.shimsDir as NSString).appendingPathComponent(alias)
                if aliasPath != cliTarget {
                    try writeShim(alias, "#!/bin/sh\nexec \"\(cliTarget)\" \"$@\"\n")
                }
            }
        }
    }

    // MARK: - exec pro agenty (§10.3)

    public enum ExecResolver {
        public static func resolve(name: String, searchDirs: [String]) -> String? {
            let fm = FileManager.default
            if name.contains("/") {
                return fm.isExecutableFile(atPath: name) ? name : nil
            }
            for dir in searchDirs {
                let candidate = (dir as NSString).appendingPathComponent(name)
                if fm.isExecutableFile(atPath: candidate) { return candidate }
            }
            return nil
        }
    }

    /// Spustí příkaz v prostředí projektu se správným PHP (working dir = složka projektu).
    /// `php`/`composer`/`php-fpm` se mapují přímo na binárky verze; ostatní se hledají v PATH
    /// (shimy mají přednost). Vrací exit kód procesu.
    @discardableResult
    public func exec(projectId: String, argv: [String], extraRoots: [String] = []) throws -> Int32 {
        guard !argv.isEmpty else { throw LocalNestError.serviceFailed("Chybí příkaz pro exec") }
        let projects = try loadAll(extraRoots: extraRoots)
        guard let project = projects.first(where: { $0.id == projectId }) else {
            throw LocalNestError.serviceFailed("Projekt '\(projectId)' nenalezen (viz `localnest site list`)")
        }
        try ensureShims()
        let phpBin = try paths.phpBinary(version: project.phpVersion, manifest: manifest)
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = paths.shimsDir + ":" + (environment["PATH"] ?? "")
        environment["LOCALNEST_PHP"] = phpBin
        environment["LOCALNEST_PROJECT"] = project.id
        environment["LOCALNEST_PHP_VERSION"] = project.phpVersion.rawValue

        let executable: String
        let args: [String]
        switch argv[0] {
        case "php":
            executable = phpBin; args = Array(argv.dropFirst())
        case "composer":
            try installer.ensureTools(progress: { FileHandle.standardError.write(Data("\($0)\n".utf8)) })
            executable = phpBin; args = [paths.composerPhar] + Array(argv.dropFirst())
        case "php-fpm":
            executable = try paths.phpFpmBinary(version: project.phpVersion, manifest: manifest)
            args = Array(argv.dropFirst())
        default:
            let dirs = [paths.shimsDir] + (environment["PATH"] ?? "").components(separatedBy: ":")
            guard let resolved = ExecResolver.resolve(name: argv[0], searchDirs: dirs) else {
                throw LocalNestError.serviceFailed("Příkaz '\(argv[0])' nebyl nalezen v PATH")
            }
            executable = resolved; args = Array(argv.dropFirst())
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.currentDirectoryURL = URL(fileURLWithPath: project.path)
        process.environment = environment
        process.standardInput = FileHandle.standardInput
        process.standardOutput = FileHandle.standardOutput
        process.standardError = FileHandle.standardError
        try process.run()
        process.waitUntilExit()
        if process.terminationReason == .uncaughtSignal {
            return 128 + process.terminationStatus
        }
        return process.terminationStatus
    }

    /// Řádky pro `eval $(localnest env <projekt>)` v shellu agenta.
    public func envLines(projectId: String, extraRoots: [String] = []) throws -> [String] {
        let projects = try loadAll(extraRoots: extraRoots)
        guard let project = projects.first(where: { $0.id == projectId }) else {
            throw LocalNestError.serviceFailed("Projekt '\(projectId)' nenalezen (viz `localnest site list`)")
        }
        let phpBin = try paths.phpBinary(version: project.phpVersion, manifest: manifest)
        return [
            "export PATH=\"\(paths.shimsDir):$PATH\"",
            "export LOCALNEST_PHP=\"\(phpBin)\"",
            "export LOCALNEST_PROJECT=\"\(project.id)\"",
            "export LOCALNEST_PHP_VERSION=\"\(project.phpVersion.rawValue)\"",
            "export LOCALNEST_HOST=\"\(project.host)\"",
        ]
    }

    // MARK: - nastavení z GUI (jen výběr hodnot, §10.7)

    public func updateSettings(_ mutate: (inout Settings) -> Void) throws {
        var settings = store.loadSettings()
        mutate(&settings)
        try store.saveSettings(settings)
    }

    /// Zastaví a znovu nastartuje všechny FPM pooly (pro změny php.ini / režimu poolu).
    public func restartFpmPools() throws {
        for version in installedPhpVersions() { try? processes.stopFpm(version: version) }
        for version in installedPhpVersions() { try processes.startFpm(version: version) }
    }

    private func reloadAllowingPoolRestart(extraRoots: [String] = []) throws {
        let projects = try loadAll(extraRoots: extraRoots)
        try regenerateConfigs(projects: projects)
        if nginxRunning() {
            for version in installedPhpVersions() where fpmRunning(version) {
                try? processes.stopFpm(version: version)
            }
            try reloadIfRunning(projects: projects)
        }
    }

    public func setFpmMode(_ mode: FpmMode) throws {
        try updateSettings { $0.fpmMode = mode }
        try reloadAllowingPoolRestart()
    }

    public func setPhpProfile(memory: MemoryPreset, upload: UploadPreset, time: TimePreset) throws {
        try updateSettings {
            $0.memoryPreset = memory; $0.uploadPreset = upload; $0.timePreset = time
        }
        try reloadAllowingPoolRestart()
    }

    /// Sdílená rozšíření (.so) dostupná pro danou verzi — zjištěno ze stromu verze.
    public func availableSharedExtensions(version: PhpVersion) -> [String] {
        guard let extDir = try? phpExtensionDir(version: version),
              let items = try? FileManager.default.contentsOfDirectory(atPath: extDir) else { return [] }
        return items.filter { $0.hasSuffix(".so") }.map { String($0.dropLast(3)) }.sorted()
    }

    /// Zapnutá sdílená rozšíření pro verzi (výchozí opcache+intl, pokud existují).
    public func enabledSharedExtensions(version: PhpVersion) -> [String] {
        let settings = store.loadSettings()
        if let saved = settings.enabledExtensions[version.rawValue] { return saved }
        return availableSharedExtensions(version: version).filter { ["opcache", "intl"].contains($0) }
    }

    public func setEnabledExtensions(version: PhpVersion, enabled: [String]) throws {
        try updateSettings { $0.enabledExtensions[version.rawValue] = enabled }
        try reloadAllowingPoolRestart()
    }

    /// Nastavení portů z GUI pickeru. HTTP se projeví reloadem Nginxu,
    /// MariaDB vyžaduje restart instance (proběhne automaticky, pokud běží).
    public func setPorts(http: Int, mariadb: Int) throws {
        let before = store.loadSettings()
        try updateSettings {
            $0.httpPort = http; $0.mariadbPort = mariadb
        }
        _ = try resolvePorts()
        let after = store.loadSettings()
        let projects = try loadAll()
        try regenerateConfigs(projects: projects)
        if nginxRunning() { try processes.reloadNginx() }
        let mariadbWasRunning = processes.statusAll(phpVersions: [])
            .first { $0.name == "mariadb" }?.running ?? false
        if mariadbWasRunning, before.mariadbPort != after.mariadbPort {
            try processes.stopMariaDB()
            try processes.startMariaDB()
            guard database.ping() else {
                throw LocalNestError.serviceFailed("MariaDB po změně portu neodpovídá")
            }
        }
    }

    public struct ProjectDbInfo: Codable {
        public var host: String
        public var port: Int
        public var socket: String
        public var database: String
        public var user: String
        public var password: String
    }

    /// Údaje k DB projektu pro detail v GUI (zobrazení jen pro čtení + kopírování, §10.7).
    public func projectDbInfo(projectId: String, extraRoots: [String] = []) throws -> ProjectDbInfo {
        let projects = try loadAll(extraRoots: extraRoots)
        guard let project = projects.first(where: { $0.id == projectId }) else {
            throw LocalNestError.serviceFailed("Projekt '\(projectId)' nenalezen")
        }
        let settings = store.loadSettings()
        let secrets = store.loadSecrets()
        return ProjectDbInfo(
            host: "127.0.0.1", port: settings.mariadbPort ?? 3306,
            socket: processes.mariadbSocket,
            database: project.database.name, user: project.database.user,
            password: secrets[project.id] ?? "")
    }

    /// Změna frameworku projektu (picker v GUI) + reload konfigurace.
    @discardableResult
    public func setFramework(projectId: String, framework: FrameworkType,
                             extraRoots: [String] = []) throws -> Project {
        try mutateProject(projectId: projectId, extraRoots: extraRoots) { $0.framework = framework }
    }

    /// Změna docrootu projektu (picker kandidátů v GUI) + reload konfigurace.
    @discardableResult
    public func setDocroot(projectId: String, docroot: String,
                           extraRoots: [String] = []) throws -> Project {
        try mutateProject(projectId: projectId, extraRoots: extraRoots) { $0.docroot = docroot }
    }

    @discardableResult
    private func mutateProject(projectId: String, extraRoots: [String],
                               apply: (inout Project) -> Void) throws -> Project {
        var projects = try loadAll(extraRoots: extraRoots)
        guard let index = projects.firstIndex(where: { $0.id == projectId }) else {
            throw LocalNestError.serviceFailed("Projekt '\(projectId)' nenalezen")
        }
        apply(&projects[index])
        try store.saveProjects(projects)
        try reloadIfRunning(projects: projects)
        return projects[index]
    }

    // MARK: - porty

    /// Vybere (nebo potvrdí) volné porty a uloží je do nastavení. Obsazený
    /// cizí port nikdy nesebere — přeskočí na další předvolbu (§15 zadání).
    public func resolvePorts() throws -> (http: Int, mariadb: Int) {
        var settings = store.loadSettings()
        let running = processes.statusAll(phpVersions: []).contains { $0.name == "nginx" && $0.running }
        // Port, který právě používá naše vlastní služba, nesmí vypadat jako „obsazený cizím":
        // jinak by restart při běžící MariaDB tiše přepnul port na jinou předvolbu.
        func configuredMariaPort() -> Int? {
            guard let text = try? String(contentsOfFile: paths.run + "/mariadb.cnf", encoding: .utf8) else { return nil }
            for line in text.components(separatedBy: "\n") where line.hasPrefix("port") {
                if let value = Int(line.components(separatedBy: "=").last?.trimmingCharacters(in: .whitespaces) ?? "") {
                    return value
                }
            }
            return nil
        }
        func configuredHttpPort() -> Int? {
            let sitesDir = paths.run + "/sites"
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: sitesDir),
                  let first = files.first,
                  let text = try? String(contentsOfFile: (sitesDir as NSString).appendingPathComponent(first), encoding: .utf8),
                  let range = text.range(of: "listen 127.0.0.1:", options: .literal) else { return nil }
            let tail = text[range.upperBound...]
            return Int(tail.prefix { $0.isNumber })
        }
        func resolve(saved: Int?, presets: [Int], configuredPort: Int?) -> Int {
            if let saved, saved == configuredPort { return saved }
            if let saved, running || PortPicker.isFree(saved) { return saved }
            if let picked = PortPicker.pickFree(candidates: presets) { return picked }
            return presets[0]
        }
        let http = resolve(saved: settings.httpPort, presets: PortPicker.httpPresets, configuredPort: configuredHttpPort())
        let mariadb = resolve(saved: settings.mariadbPort, presets: PortPicker.mariadbPresets, configuredPort: configuredMariaPort())
        if settings.httpPort != http || settings.mariadbPort != mariadb {
            settings.httpPort = http
            settings.mariadbPort = mariadb
            try store.saveSettings(settings)
        }
        return (http, mariadb)
    }

    // MARK: - start/stop

    public func startAll(extraRoots: [String] = [], progress: @escaping (String) -> Void = { _ in }) throws -> EngineStatus {
        let projects = try loadAll(extraRoots: extraRoots)
        _ = try resolvePorts()
        let versionsNeeded = Array(Set(installedPhpVersions() + projects.map { $0.phpVersion })).sorted()
        try installer.ensureInstalled(phpVersions: versionsNeeded, progress: progress)
        try installer.ensureTools(progress: progress)
        try ensureShims()
        try regenerateConfigs(projects: projects)

        try database.ensureInitialized(progress: progress)
        let mariadbRunning = processes.statusAll(phpVersions: [])
            .first { $0.name == "mariadb" }?.running ?? false
        if !mariadbRunning {
            progress("Startuji MariaDB…")
            try processes.startMariaDB()
        }
        guard database.ping() else {
            throw LocalNestError.serviceFailed("MariaDB neodpovídá na ping přes socket")
        }
        progress("Vytvářím databáze projektů…")
        try database.ensureProjectDatabases(projects: projects, secrets: store.loadSecrets())

        for version in installedPhpVersions() where !fpmRunning(version) {
            progress("Startuji PHP-FPM \(version.rawValue)…")
            try processes.startFpm(version: version)
        }
        if !nginxRunning() {
            progress("Startuji Nginx…")
            try processes.startNginx()
        }
        // health check: Nginx musí odpovědět (jinak je start „hotový“ předčasně, §10.1)
        let ports = try resolvePorts()
        let deadline = Date().addingTimeInterval(10)
        var healthy = false
        while Date() < deadline {
            if processes.httpResponds(port: ports.http) { healthy = true; break }
            Thread.sleep(forTimeInterval: 0.3)
        }
        guard healthy else {
            throw LocalNestError.serviceFailed("Nginx na portu \(ports.http) neodpovídá — viz logy v \(paths.logs)")
        }
        progress("Stack běží na http://127.0.0.1:\(ports.http)")
        return status(projects: projects)
    }

    public func stopAll() throws {
        try processes.stopNginx()
        for version in installedPhpVersions() {
            try processes.stopFpm(version: version)
        }
        try processes.stopMariaDB()
    }

    public func restartAll(extraRoots: [String] = [], progress: @escaping (String) -> Void = { _ in }) throws -> EngineStatus {
        try stopAll()
        return try startAll(extraRoots: extraRoots, progress: progress)
    }

    // MARK: - stav a logy

    public func status(projects: [Project]? = nil) -> EngineStatus {
        let settings = store.loadSettings()
        let list = projects ?? store.loadProjects()
        let installed = installedPhpVersions()
        return EngineStatus(
            services: processes.statusAll(phpVersions: installed.isEmpty ? [.v83] : installed),
            httpPort: settings.httpPort, mariadbPort: settings.mariadbPort,
            mariadbSocket: processes.mariadbSocket,
            phpVersionsInstalled: installed.map { $0.rawValue }, projectsCount: list.count)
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
