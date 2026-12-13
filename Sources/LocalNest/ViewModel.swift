import SwiftUI
import AppKit
import ServiceManagement

// View model pro celou aplikaci (vzor Lumichat: @Observable, žádná @State makra
// ve swiftc buildu). Veškeré nastavení jde jen výběrem — nikde není TextField
// pro nastavení (jediná výjimka: vyhledávání v seznamu projektů, §10.7).

struct DetectedApp: Equatable {
    var name: String
    var path: String
}

@Observable
final class MainViewModel {
    var services: [ServiceState] = []
    var projects: [Project] = []
    var installedPhpVersions: [PhpVersion] = []
    var httpPort: Int?
    var mariadbPort: Int?
    var busy: Bool = false
    var message: String = "Připraveno"
    var errorText: String?

    // vyhledávání (jediné povolené textové pole v GUI, §10.7)
    var searchText: String = ""
    var selectedProjectId: String?
    /// Projekt, pro který je v řádku otevřený popover s výběrem PHP verze.
    var pickerProjectId: String?
    /// Cache pro stav MariaDB v řádcích seznamu: řádky čtou jen tento Bool,
    /// takže periodický refresh služeb nepřekresluje celý seznam (plynulý scroll).
    var mariadbRunningCached: Bool = false

    // nastavení (zrcadlo engine.Settings pro SwiftUI bindingy)
    var settings: Settings = Settings()
    var databasesExisting: Set<String> = []
    var pendingRemoveVersion: PhpVersion?
    var dataLocationPendingRestart: Bool = false

    // detail projektu
    var migrationInventory: MigrationInventoryDisplay?
    var migrationInventoryError: String?
    var hostsBlockInstalled: Bool = false
    var port80Running: Bool = false
    var showMigrationWizard: Bool = false
    var migrationSummaries: [MigrationProjectSummary] = []
    var migrationSelection: Set<String> = []
    var doctorChecks: [DoctorCheck] = []
    var doctorLoaded: Bool = false
    var pendingUninstallRuntime: Bool = false
    var devPlan: [DevProcessSpec] = []
    var devPlanProjectId: String?
    var devStates: [DevProcessState] = []
    var logKind: String = "access"
    var logText: String = ""
    var detailDbInfo: LocalNestEngine.ProjectDbInfo?
    var showPassword: Bool = false

    // editor / terminál (preference GUI, ne engine nastavení)
    var editorAppName: String {
        get { UserDefaults.standard.string(forKey: "editorApp") ?? defaultEditorName }
        set { UserDefaults.standard.set(newValue, forKey: "editorApp") }
    }
    var terminalAppName: String {
        get { UserDefaults.standard.string(forKey: "terminalApp") ?? defaultTerminalName }
        set { UserDefaults.standard.set(newValue, forKey: "terminalApp") }
    }

    let engine: LocalNestEngine?
    private var statusTimer: Timer?
    private var logTimer: Timer?

    init() {
        detectedApps = Self.detectInstalledApps()
        do {
            engine = LocalNestEngine(paths: .live, manifest: try ManifestFile.load())
        } catch {
            engine = nil
            errorText = "\(error)"
            message = "Aplikaci se nepodařilo spustit"
        }
        refresh()
        startStatusTimer()
        // spuštění služeb po startu aplikace, jen když je to v nastavení zapnuté (§17)
        if let engine, settings.autoStartServices {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, !self.allRunning else { return }
                self.start()
            }
            _ = engine
        }
    }

    var allRunning: Bool { !services.isEmpty && services.allSatisfy { $0.running } }

    var filteredProjects: [Project] {
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return projects }
        return projects.filter {
            $0.id.lowercased().contains(query) || $0.host.lowercased().contains(query) ||
            $0.path.lowercased().contains(query)
        }
    }

    var selectedProject: Project? {
        projects.first { $0.id == selectedProjectId }
    }

    var defaultEditorName: String {
        let apps = detectedApps.map { $0.name }
        for candidate in ["Visual Studio Code", "Code", "Sublime Text", "PhpStorm", "TextEdit"] {
            if apps.contains(candidate) { return candidate }
        }
        return apps.first ?? "TextEdit"
    }

    var defaultTerminalName: String {
        let apps = detectedApps.map { $0.name }
        for candidate in ["Terminal", "iTerm", "iTerm2", "Warp"] where apps.contains(candidate) {
            return candidate
        }
        return apps.first ?? "Terminal"
    }

    var detectedApps: [DetectedApp] = []

    static func detectInstalledApps() -> [DetectedApp] {
        var result: [DetectedApp] = []
        for dir in ["/Applications", NSHomeDirectory() + "/Applications"] {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                result.append(DetectedApp(name: String(item.dropLast(4)),
                                          path: (dir as NSString).appendingPathComponent(item)))
            }
        }
        return result.sorted { $0.name < $1.name }
    }

    // MARK: - načtení stavu

    func refresh() {
        guard let engine else { return }
        let projects = (try? engine.loadAll(extraRoots: fixtureRoots())) ?? []
        let status = engine.status(projects: projects)
        self.projects = projects
        self.services = status.services
        self.httpPort = status.httpPort
        self.mariadbPort = status.mariadbPort
        self.installedPhpVersions = engine.installedPhpVersions()
        self.settings = engine.store.loadSettings()
        self.hostsBlockInstalled = engine.hostsBlockInstalled()
        self.port80Running = engine.port80Status().running
        let mariadbIsRunning = status.services.first { $0.name == "mariadb" }?.running ?? false
        self.databasesExisting = mariadbIsRunning ? engine.database.existingDatabases() : []
        self.mariadbRunningCached = mariadbIsRunning
        self.dataLocationPendingRestart = customDataLocation() != nil &&
            customDataLocation() != engine.paths.base
        if let selectedProjectId, !projects.contains(where: { $0.id == selectedProjectId }) {
            self.selectedProjectId = nil
        }
    }

    func refreshLight() {
        guard let engine, !busy else { return }
        let status = engine.status(projects: projects)
        services = status.services
        httpPort = status.httpPort
        mariadbPort = status.mariadbPort
        mariadbRunningCached = status.services.first { $0.name == "mariadb" }?.running ?? false
        loadDevStatus()
    }

    /// Stav vývojových procesů vybraného Laravel projektu (detail + periodický refresh).
    func loadDevStatus() {
        guard let engine, let projectId = selectedProjectId,
              let project = projects.first(where: { $0.id == projectId }),
              project.framework == .laravel else {
            devPlan = []
            devStates = []
            devPlanProjectId = nil
            return
        }
        // Plán se čte z disku jen při změně projektu; periodický refresh
        // (kousek po 5 s) pak už jen ověřuje běžící procesy — míň práce při scrollování.
        if devPlanProjectId != project.id {
            devPlan = (try? engine.devPlan(projectId: project.id)) ?? []
            devPlanProjectId = project.id
        }
        devStates = (try? engine.devStatus(projectId: project.id)) ?? []
    }

    func startDevProcesses() {
        guard let projectId = selectedProjectId else { return }
        runAsync(message: "Spouštím vývojové procesy…") { engine in
            _ = try engine.devStart(projectId: projectId)
        }
    }

    func stopDevProcesses() {
        guard let projectId = selectedProjectId else { return }
        runAsync(message: "Zastavuji vývojové procesy…") { engine in
            _ = try engine.devStop(projectId: projectId)
        }
    }

    // MARK: - Fáze 4: migrace z MAMP, HTTPS, hosts

    func loadMigrationInventory() {
        guard let engine, let projectId = selectedProjectId else {
            migrationInventory = nil
            migrationInventoryError = nil
            return
        }
        do {
            migrationInventory = try engine.migrationInventory(projectId: projectId)
            migrationInventoryError = nil
        } catch {
            migrationInventory = nil
            migrationInventoryError = "\(error)"
        }
    }

    func exportMigrationDump() {
        guard let projectId = selectedProjectId else { return }
        runAsync(message: "Exportuji databázi z MAMP…") { engine in
            _ = try engine.exportMigrationDump(projectId: projectId)
        }
    }

    func importMigrationDumpViaDialog() {
        guard selectedProjectId != nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Importovat"
        panel.message = "Zvolte dump (.sql nebo .sql.gz) — naimportuje se do databáze vybraného projektu"
        guard panel.runModal() == .OK, let url = panel.url, let projectId = selectedProjectId else { return }
        runAsync(message: "Importuji dump do databáze projektu…") { engine in
            try engine.importMigrationDump(projectId: projectId, dumpPath: url.path)
        }
    }

    func setHttpsEnabled(_ on: Bool) {
        guard let projectId = selectedProjectId else { return }
        runAsync(message: on ? "Zapínám HTTPS…" : "Vypínám HTTPS…") { engine in
            _ = try engine.setHttpsEnabled(projectId: projectId, enabled: on)
        }
    }

    func setHttpsRedirect(_ on: Bool) {
        guard let projectId = selectedProjectId else { return }
        runAsync(message: "Nastavuji přesměrování HTTP→HTTPS…") { engine in
            _ = try engine.setHttpsRedirect(projectId: projectId, redirect: on)
        }
    }

    func setHttpsPort(_ port: Int) {
        runAsync(message: "Nastavuji port HTTPS…") { engine in
            try engine.setHttpsPort(port)
        }
    }

    /// Otevření průvodce migrací z Nastavení (varianta D: tlačítko už není v hlavním okně).
    func openMigrationWizard() {
        loadMigrationSummaries()
        showMigrationWizard = true
    }

    func loadMigrationSummaries() {
        guard let engine else { return }
        migrationSummaries = (try? engine.migrationSummaries()) ?? []
    }

    func exportSelectedMigrations() {
        let ids = migrationSelection.sorted()
        guard !ids.isEmpty else { return }
        runAsync(message: "Exportuji vybrané databáze z MAMP…") { engine in
            var errors: [String] = []
            for id in ids {
                do { _ = try engine.exportMigrationDump(projectId: id) }
                catch { errors.append("\(id): \(error)") }
            }
            if !errors.isEmpty {
                throw LocalNestError.serviceFailed(errors.joined(separator: " | "))
            }
        }
    }

    func importExportedMigrations() {
        let ids = migrationSelection.sorted()
        guard !ids.isEmpty else { return }
        runAsync(message: "Importuji exportované dumpy…") { engine in
            var errors: [String] = []
            var importedAny = false
            for id in ids {
                let dump = engine.migrationDumpPath(projectId: id)
                guard FileManager.default.fileExists(atPath: dump) else { continue }
                do {
                    try engine.importMigrationDump(projectId: id, dumpPath: dump)
                    importedAny = true
                } catch { errors.append("\(id): \(error)") }
            }
            if errors.isEmpty && !importedAny {
                throw LocalNestError.serviceFailed("Žádný vybraný projekt nemá exportovaný dump — nejdřív použijte „Exportovat vybrané z MAMP“.")
            }
            if !errors.isEmpty {
                throw LocalNestError.serviceFailed(errors.joined(separator: " | "))
            }
        }
    }

    /// Privilegovaný zápis do /etc/hosts přes systémový admin prompt (záloha vznikne v jádru).
    private func privilegedHostsWrite(engine: LocalNestEngine, install: Bool) throws {
        let content = install ? try engine.hostsFileContent() : try engine.hostsRemovalContent()
        _ = try engine.backupHostsFile()
        let temp = try engine.writeHostsTemp(content: content)
        let quoted = temp.replacingOccurrences(of: "'", with: "'\\''")
        let script = "do shell script \"cp '\(quoted)' /etc/hosts\" with administrator privileges"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        try process.run()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw LocalNestError.serviceFailed("Zápis do /etc/hosts byl zrušen nebo selhal. Předchozí obsah zůstává (záloha je v datové složce aplikace).")
        }
    }

    func installHostsBlock() {
        runAsync(message: "Zapisuji domény do /etc/hosts (potvrďte heslo správce)…") { engine in
            try self.privilegedHostsWrite(engine: engine, install: true)
        }
    }

    func removeHostsBlock() {
        runAsync(message: "Odebírám domény LocalNest z /etc/hosts (potvrďte heslo správce)…") { engine in
            try self.privilegedHostsWrite(engine: engine, install: false)
        }
    }

    // MARK: - Fáze 5: diagnostika (doctor) a odinstalace runtime dat

    func startPort80() {
        runAsync(message: "Zapínám adresy bez portu (potvrďte heslo správce)…") { engine in
            try engine.startPort80Proxy()
        }
    }

    func stopPort80() {
        runAsync(message: "Vypínám adresy bez portu (potvrďte heslo správce)…") { engine in
            try engine.stopPort80Proxy()
        }
    }

    func loadDoctor() {
        guard let engine else { return }
        doctorLoaded = true
        if let report = try? engine.doctorReport(extraRoots: fixtureRoots()) {
            doctorChecks = report.checks
        }
    }

    func repairPhpVersionFiles() {
        runAsync(message: "Doplňuji soubory .php-version…") { engine in
            _ = try engine.repairPhpVersionFiles(extraRoots: self.fixtureRoots())
        }
    }

    func repairHttpsCertificates() {
        runAsync(message: "Generuji chybějící certifikáty…") { engine in
            try engine.repairHttpsCertificates()
        }
    }

    func uninstallRuntimeData() {
        pendingUninstallRuntime = false
        runAsync(message: "Odinstalovávám runtime data…") { engine in
            try engine.uninstallRuntimeData()
        }
    }

    private func startStatusTimer() {
        statusTimer?.invalidate()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.refreshLight()
        }
    }

    func fixtureRoots() -> [String] {
        var dir = Bundle.main.bundlePath
        for _ in 0..<6 {
            let candidate = (dir as NSString).appendingPathComponent("Fixtures")
            if FileManager.default.fileExists(atPath: (candidate as NSString).appendingPathComponent("hello-php/index.php")) {
                return [candidate]
            }
            dir = (dir as NSString).deletingLastPathComponent
            if dir.isEmpty || dir == "/" { break }
        }
        return []
    }

    // MARK: - běhové akce služeb a projektů

    func start() { runAsync(message: "Startuji…") { try $0.startAll(extraRoots: self.fixtureRoots(), progress: { _ in }) } }
    func stop() { runAsync(message: "Zastavuji…") { try $0.stopAll() } }
    func restart() { runAsync(message: "Restartuji…") { _ = try $0.restartAll(extraRoots: self.fixtureRoots(), progress: { _ in }) } }

    func setPhpVersion(projectId: String, version: PhpVersion) {
        runAsync(message: "Nastavuji PHP \(version.rawValue)…") {
            _ = try $0.setPhpVersion(projectId: projectId, version: version,
                                     extraRoots: self.fixtureRoots(), progress: { _ in })
        }
    }

    func setFramework(projectId: String, framework: FrameworkType) {
        runAsync(message: "Nastavuji framework…") {
            _ = try $0.setFramework(projectId: projectId, framework: framework, extraRoots: self.fixtureRoots())
        }
    }

    func setDocroot(projectId: String, docroot: String) {
        runAsync(message: "Nastavuji docroot…") {
            _ = try $0.setDocroot(projectId: projectId, docroot: docroot, extraRoots: self.fixtureRoots())
        }
    }

    func installPhp(version: PhpVersion) {
        runAsync(message: "Instaluji PHP \(version.rawValue)…") {
            try $0.installPhpVersion(version, extraRoots: self.fixtureRoots(), progress: { _ in })
        }
    }

    func removePhp(version: PhpVersion) {
        runAsync(message: "Odebírám PHP \(version.rawValue)…") {
            try $0.removePhpVersion(version, force: true, extraRoots: self.fixtureRoots())
        }
    }

    func setPorts(http: Int, mariadb: Int) {
        runAsync(message: "Nastavuji porty…") { try $0.setPorts(http: http, mariadb: mariadb) }
    }

    func setFpmMode(_ mode: FpmMode) {
        runAsync(message: "Nastavuji režim poolu…") { try $0.setFpmMode(mode) }
    }

    func setProfile(memory: MemoryPreset, upload: UploadPreset, time: TimePreset) {
        runAsync(message: "Nastavuji limity PHP…") {
            try $0.setPhpProfile(memory: memory, upload: upload, time: time)
        }
    }

    func setExtension(version: PhpVersion, name: String, enabled: Bool) {
        guard let engine else { return }
        var list = engine.enabledSharedExtensions(version: version)
        if enabled && !list.contains(name) { list.append(name) }
        if !enabled { list.removeAll { $0 == name } }
        runAsync(message: "Nastavuji rozšíření…") {
            try $0.setEnabledExtensions(version: version, enabled: list.sorted())
        }
    }

    func setAutoStartServices(_ on: Bool) {
        runAsync(message: on ? "Zapínám automatický start služeb…" : "Vypínám automatický start služeb…") {
            try $0.updateSettings { $0.autoStartServices = on }
        }
        if on && !allRunning { start() }
    }

    var startOnLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setStartOnLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            message = on ? "Start při přihlášení zapnut (platí pro aplikaci v /Applications)"
                         : "Start při přihlášení vypnut"
        } catch {
            errorText = "Start při přihlášení se nepodařilo změnit: \(error.localizedDescription)"
        }
    }

    func addRootFolder(_ url: URL) {
        runAsync(message: "Přidávám kořenovou složku…") { engine in
            try engine.updateSettings { settings in
                if !settings.rootFolders.contains(url.path) {
                    settings.rootFolders.append(url.path)
                }
            }
            _ = try engine.loadAll(extraRoots: self.fixtureRoots())
        }
    }

    func removeRootFolder(_ path: String) {
        runAsync(message: "Odebírám kořenovou složku…") { engine in
            try engine.updateSettings { settings in
                settings.rootFolders.removeAll { $0 == path }
            }
            _ = try engine.loadAll(extraRoots: self.fixtureRoots())
        }
    }

    func chooseDataFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Vybrat"
        panel.message = "Zvolte NADŘAZENOU složku — data půjdou do její podsložky LocalNest (přesune se po restartu aplikace)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let target = (url.path as NSString).appendingPathComponent("LocalNest")
        UserDefaults.standard.set(target, forKey: "LocalNestDataLocation")
        dataLocationPendingRestart = true
        message = "Umístění dat se změní po restartu aplikace (data se přesunou automaticky)"
    }

    func useStandardDataLocation() {
        UserDefaults.standard.removeObject(forKey: "LocalNestDataLocation")
        dataLocationPendingRestart = engine?.paths.base != standardDataBase()
        message = "Po restartu aplikace se budou data používat ze standardního umístění"
    }

    func customDataLocation() -> String? {
        UserDefaults.standard.string(forKey: "LocalNestDataLocation")
    }

    func standardDataBase() -> String {
        (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/LocalNest")
    }

    func restartApplication() {
        if let engine { try? engine.stopAll() }
        NSApplication.shared.terminate(nil)
    }

    // MARK: - detail projektu: logy, DB údaje, otevírání

    func onSelectionChanged() {
        showPassword = false
        detailDbInfo = nil
        logTimer?.invalidate()
        guard let engine, let projectId = selectedProjectId,
              let project = projects.first(where: { $0.id == projectId }) else { return }
        detailDbInfo = try? engine.projectDbInfo(projectId: project.id, extraRoots: fixtureRoots())
        loadMigrationInventory()
        loadDevStatus()
        reloadLog()
        logTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.reloadLog()
        }
    }

    func stopLogTimer() {
        logTimer?.invalidate()
        logTimer = nil
    }

    var dropTargeted: Bool = false

    /// Dialog „Přidat projekt“: výběr složky projektu (systémový dialog, žádné psaní cesty).
    /// Povoluje i vytvoření nové (klidně prázdné) složky přímo v dialogu.
    func addProjectViaDialog() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Přidat projekt"
        panel.message = "Zvolte složku projektu (může být i prázdná — nový projekt)"
        if let root = engine?.defaultRoots().first,
           FileManager.default.fileExists(atPath: root) {
            panel.directoryURL = URL(fileURLWithPath: root)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addProject(at: url)
    }

    /// Přidání projektu ze složky (dialog i přetažení na okno); po přidání projekt rovnou vybere.
    func addProject(at url: URL) {
        var path = url.path
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue {
            path = (path as NSString).deletingLastPathComponent
        }
        runAsync(message: "Přidávám projekt…") { engine in
            let created = try engine.registerProject(atPath: path)
            DispatchQueue.main.async { self.selectedProjectId = created.id }
        }
    }

    func chooseRootFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Přidat"
        panel.message = "Zvolte kořenovou složku projektů (její přímé podsložky s webem se zaregistrují)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addRootFolder(url)
    }

    /// Verze vybraná pro správu rozšíření v Nastavení (jen nainstalované verze).
    var extensionVersion: PhpVersion = .v83

    func availableExtensions(for version: PhpVersion) -> [String] {
        engine?.availableSharedExtensions(version: version) ?? []
    }

    func enabledExtensionsList(for version: PhpVersion) -> [String] {
        engine?.enabledSharedExtensions(version: version) ?? []
    }

    /// Signál pro ScrollViewReader v detailu (tlačítko „Zobrazit logy“ scrolluje na sekci logů).
    var scrollToLogsSignal: Int = 0

    func showLogs() {
        scrollToLogsSignal += 1
    }

    func reloadLog() {
        guard let engine, let projectId = selectedProjectId else { return }
        let path = engine.logFile(projectId: projectId, kind: logKind)
        logText = engine.tailLog(path: path, lines: 120)
    }

    func docrootCandidates(project: Project) -> [String] {
        var candidates = ["."]
        let publicIndex = (project.path as NSString).appendingPathComponent("public/index.php")
        if FileManager.default.fileExists(atPath: publicIndex) { candidates.append("public") }
        if !candidates.contains(project.docroot) { candidates.append(project.docroot) }
        return candidates
    }

    func chooseDocrootFolder(project: Project) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Vybrat"
        panel.message = "Zvolte docroot (složku uvnitř projektu, ze které se obsluhuje web)"
        panel.directoryURL = URL(fileURLWithPath: project.path)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let relative = PathRelative.relative(from: project.path, to: url.path)
        guard let relative else {
            errorText = "Zvolená složka musí být uvnitř projektu"
            return
        }
        setDocroot(projectId: project.id, docroot: relative.isEmpty ? "." : relative)
    }

    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        message = "Zkopírováno"
    }

    func openProjectFolder(_ project: Project) {
        NSWorkspace.shared.open(URL(fileURLWithPath: project.path))
    }

    /// Adresa projektu pro zobrazení i otevření: bez portu, když běží
    /// adresy bez portu (80/443); jinak s portem dle schématu (HTTP/HTTPS).
    func projectUrlText(_ project: Project) -> String {
        let scheme = project.httpsEnabled ? "https" : "http"
        if port80Running { return "\(scheme)://\(project.host)/" }
        let port = project.httpsEnabled ? (settings.httpsPort ?? 8443) : (httpPort ?? settings.httpPort ?? 8081)
        return "\(scheme)://\(project.host):\(port)"
    }

    func openProjectUrl(_ project: Project) {
        if let url = URL(string: projectUrlText(project)) {
            NSWorkspace.shared.open(url)
        }
    }

    func openWithApp(_ appName: String, folderPath: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-a", appName, folderPath]
        do {
            try process.run()
            message = "Otevírám v aplikaci \(appName)…"
        } catch {
            errorText = "Aplikaci \(appName) se nepodařilo otevřít: \(error.localizedDescription)"
        }
    }

    func openLogsFolder() {
        guard let engine else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: engine.paths.logs))
    }

    /// Porty pro picker: předvolby + právě vybraný + nově detekované volné.
    func portOptions(presets: [Int], current: Int?) -> [Int] {
        var options = presets
        if let current, !options.contains(current) { options.insert(current, at: 0) }
        for port in presets where PortPicker.isFree(port) && !options.contains(port) {
            options.append(port)
        }
        return options.sorted()
    }

    func quit() {
        if let engine { try? engine.stopAll() }
        NSApplication.shared.terminate(nil)
    }

    // MARK: - pomocné

    private func runAsync(message: String, operation: @escaping (LocalNestEngine) throws -> Void) {
        guard let engine else { return }
        busy = true
        errorText = nil
        self.message = message
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try operation(engine)
                DispatchQueue.main.async {
                    self.busy = false
                    self.message = "Hotovo"
                    self.refresh()
                    self.onSelectionChanged()
                    if self.doctorLoaded { self.loadDoctor() }
                }
            } catch {
                DispatchQueue.main.async {
                    self.busy = false
                    self.errorText = "\(error)"
                    self.message = "Nastala chyba"
                    self.refreshLight()
                }
            }
        }
    }
}

enum PathRelative {
    static func relative(from base: String, to target: String) -> String? {
        let baseParts = base.components(separatedBy: "/").filter { !$0.isEmpty }
        let targetParts = target.components(separatedBy: "/").filter { !$0.isEmpty }
        guard targetParts.count >= baseParts.count,
              Array(targetParts.prefix(baseParts.count)) == baseParts else { return nil }
        return targetParts.dropFirst(baseParts.count).joined(separator: "/")
    }
}
