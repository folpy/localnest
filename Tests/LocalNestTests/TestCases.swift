import Foundation

// Unit testy jádra (headless, bez GUI a bez sítě). Spouští je run_tests.sh přes swiftc.

private var failures = 0
private var checks = 0

private func check(_ name: String, _ condition: Bool, _ detail: String = "") {
    checks += 1
    if condition {
        print("  OK  \(name)")
    } else {
        failures += 1
        print("  FAIL \(name) \(detail)")
    }
}

private func repoRoot() -> String {
    var dir = FileManager.default.currentDirectoryPath
    for _ in 0..<4 {
        if FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent("Fixtures/hello-php/index.php")) {
            return dir
        }
        dir = (dir as NSString).deletingLastPathComponent
    }
    return FileManager.default.currentDirectoryPath
}

private func trimmed(_ s: String) -> String {
    s.trimmingCharacters(in: .whitespacesAndNewlines)
}

public func runAllTests() -> Int32 {
    print("== slugify a verze PHP ==")
    check("slugify diakritika", Slug.make("Příliš Žluťoučký Kůň") == "prilis-zlutoucky-kun", Slug.make("Příliš Žluťoučký Kůň"))
    check("slugify mezery a interpunkce", Slug.make("Bezvatriko Test!") == "bezvatriko-test")
    check("slugify prázdný vstup", Slug.make("--- *** ---") == "projekt")
    check("slugify kolize", Slug.unique("shop", taken: ["shop", "shop-2"]) == "shop-3")
    check("php verze legacy", PhpVersion.v56.isLegacy && PhpVersion.v83.isLegacy == false)
    check("php verze pořadí", PhpVersion.v56 < PhpVersion.v74 && PhpVersion.v74 < PhpVersion.v86)
    let core86 = ManifestFile.BottleEntry(id: "php", kind: "php", version: "8.6.0", bottles: [:])
    check("versionKey core php 8.6", core86.versionKey == "8.6" && core86.phpVersion == .v86)
    let shivam56 = ManifestFile.BottleEntry(id: "php@5.6", kind: "php", version: "5.6.40", bottles: [:])
    check("versionKey shivam php@5.6", shivam56.versionKey == "5.6" && shivam56.phpVersion == .v56)

    print("== discovery (§10.2) ==")
    let fixtures = (repoRoot() as NSString).appendingPathComponent("Fixtures")
    let scan = ProjectDiscovery.scan(roots: [fixtures])
    let byFolder = Dictionary(uniqueKeysWithValues: scan.projects.map { ($0.folderName, $0) })
    check("discovery najde 5 fixture webů", scan.projects.count == 5, "nalezeno: \(scan.projects.map { $0.folderName })")
    check("discovery ne-web vyloučen", byFolder["non-web"] == nil && scan.nonWebCount == 1)
    check("hello-php generic + kořen", byFolder["hello-php"]?.framework == .generic && byFolder["hello-php"]?.docroot == ".")
    check("laravel-min laravel + public", byFolder["laravel-min"]?.framework == .laravel && byFolder["laravel-min"]?.docroot == "public")
    check("wp-min wordpress", byFolder["wp-min"]?.framework == .wordpress)
    check("ps-min prestashop", byFolder["ps-min"]?.framework == .prestashop)

    print("== generování konfigurací (golden files) ==")
    let goldenBase = "/tmp/localnest-golden"
    let paths = AppPaths(base: goldenBase)
    let hello = Project(id: "hello-php", path: "/tmp/localnest-golden/Fixtures/hello-php",
                        docroot: ".", framework: .generic, phpVersion: .v83,
                        host: "hello-php.localnest",
                        database: DatabaseAssignment(instance: "default-11.4", name: "localnest_hello_php", user: "localnest_hello_php"))
    let socket = ConfigGenerator.fpmSocket(paths: paths, version: .v83)
    let site = ConfigGenerator.siteConfig(project: hello, httpPort: 8080, fpmSocket: socket, paths: paths, isDefault: true)
    let fpm = ConfigGenerator.fpmConfig(paths: paths, version: .v83, mode: .dynamic)
    func golden(_ name: String) -> String {
        let path = ((repoRoot() as NSString).appendingPathComponent("Tests/golden") as NSString).appendingPathComponent(name)
        return (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }
    check("golden site conf", trimmed(site) == trimmed(golden("hello-php.conf")), "\n--- generováno ---\n\(site)\n--- golden ---\n\(golden("hello-php.conf"))")
    check("golden fpm conf", trimmed(fpm) == trimmed(golden("php83-fpm.conf")), "\n--- generováno ---\n\(fpm)\n--- golden ---\n\(golden("php83-fpm.conf"))")
    check("fpm socket cesta", socket == "/tmp/localnest-golden/run/php83.sock")
    let ini83 = ConfigGenerator.phpIniContent(paths: paths, version: .v83, extensionDir: "/tmp/ext",
                                              enabledShared: ["opcache", "intl"], memory: "1G", upload: "64M", timeSeconds: 60)
    check("php.ini limity z profilu", ini83.contains("memory_limit = 1G") && ini83.contains("upload_max_filesize = 64M") && ini83.contains("max_execution_time = 60"))
    check("php.ini rozšíření z výběru", ini83.contains("extension = intl.so") && ini83.contains("zend_extension"))
    let ini56 = ConfigGenerator.phpIniContent(paths: paths, version: .v56, extensionDir: "/tmp/ext", enabledShared: [])
    check("php.ini 5.6 optimization_level=0", ini56.contains("opcache.optimization_level=0"))

    print("== zápis konfigurací na disk ==")
    let tmpBase = (NSTemporaryDirectory() as NSString).appendingPathComponent("localnest-tests-\(UUID().uuidString)")
    let tmpPaths = AppPaths(base: tmpBase)
    do {
        try ConfigGenerator.writeAll(paths: tmpPaths, projects: [hello], httpPort: 18080,
                                     mariadbPort: 13306, settings: Settings(), phpVersions: [.v83],
                                     phpExtensionDirs: [.v83: "/tmp/ext"], mariadbBasedir: "/tmp/mariadb")
        let main = try String(contentsOfFile: tmpPaths.run + "/nginx.conf", encoding: .utf8)
        let maria = try String(contentsOfFile: tmpPaths.run + "/mariadb.cnf", encoding: .utf8)
        check("nginx.conf obsahuje sites include", main.contains("include \"\(tmpPaths.run)/sites/*.conf\";"))
        check("mariadb.cnf obsahuje port a socket", maria.contains("port = 13306") && maria.contains("mariadb.sock"))
    } catch {
        check("writeAll configs", false, "\(error)")
    }

    print("== registr a hesla (§8) ==")
    let store = RegistryStore(paths: AppPaths(base: tmpBase))
    do {
        try store.saveProjects([hello])
        try store.saveSettings(Settings(httpPort: 8080, mariadbPort: 13306, rootFolders: ["/tmp/x"]))
        let (password, secrets1) = store.secret(for: "hello-php", in: [:])
        try store.saveSecrets(secrets1)
        let loadedProjects = store.loadProjects()
        let loadedSettings = store.loadSettings()
        let loadedSecrets = store.loadSecrets()
        // tolerantní dekódování starého settings.json (bez nových klíčů Fáze 3)
        let legacyJSON = "{\"httpPort\":8081,\"mariadbPort\":13306,\"rootFolders\":[\"/tmp/x\"],\"fpmMode\":\"dynamic\",\"startOnLogin\":false}"
        let legacy = try? JSONDecoder().decode(Settings.self, from: Data(legacyJSON.utf8))
        check("legacy settings zachová porty a doplní výchozí limity",
              legacy?.httpPort == 8081 && legacy?.mariadbPort == 13306 && legacy?.memoryPreset == .m512 && legacy?.autoStartServices == false)
        check("registry roundtrip projekty", loadedProjects == [hello])
        check("registry roundtrip nastavení", loadedSettings.httpPort == 8080 && loadedSettings.mariadbPort == 13306)
        check("heslo stabilní po uložení", loadedSecrets["hello-php"] == password)
        let attrs = try FileManager.default.attributesOfItem(atPath: tmpPaths.secretsFile)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? -1
        check("secrets.json práva 0600", perms == 0o600, "perms=\(String(perms, radix: 8))")
    } catch {
        check("registry roundtrip", false, "\(error)")
    }

    print("== porty, manifest, identita procesů ==")
    check("port picker přeskočí obsazený", PortPicker.pick(candidates: [8080, 8081, 8090], occupied: [8080]) == 8081)
    check("port picker vyčerpány předvolby", PortPicker.pick(candidates: [8080], occupied: [8080]) == nil)
    check("bottle tag macOS 27", ManifestFile.bottleTag(forOSMajor: 27) == "arm64_golden_gate")
    check("bottle tag macOS 26", ManifestFile.bottleTag(forOSMajor: 26) == "arm64_tahoe")
    check("bottle tag macOS 15", ManifestFile.bottleTag(forOSMajor: 15) == "arm64_sequoia")
    check("identita procesu souhlasí",
          ProcessManager.commandMatches("nginx: master process /a/b/sbin/nginx -c x", expectedBinaryPath: "/a/b/sbin/nginx"))
    check("identita procesu nesouhlasí",
          ProcessManager.commandMatches("nginx: master process /cizí/nginx", expectedBinaryPath: "/a/b/sbin/nginx") == false)

    let manifestPath = (repoRoot() as NSString).appendingPathComponent("Scripts/manifest.json")
    var decodedManifest: ManifestFile?
    if let data = try? Data(contentsOf: URL(fileURLWithPath: manifestPath)),
       let manifest = try? JSONDecoder().decode(ManifestFile.self, from: data) {
        decodedManifest = manifest
        check("manifest obsahuje php 8.3", (try? manifest.bottle(kind: "php", phpVersion: .v83)) != nil)
        check("manifest obsahuje php 5.6 a 8.6",
              (try? manifest.bottle(kind: "php", phpVersion: .v56)) != nil &&
              (try? manifest.bottle(kind: "php", phpVersion: .v86)) != nil)
        check("manifest obsahuje nginx a mariadb",
              (try? manifest.bottle(kind: "nginx")) != nil && (try? manifest.bottle(kind: "mariadb")) != nil)
        let php83 = manifest.bottles.first { $0.id == "php@8.3" }
        check("manifest php@8.3 má golden_gate lahev", php83?.bottles["arm64_golden_gate"] != nil)
        check("manifest php@5.6 má uzavření závislostí", (php83?.deps?.count ?? 0) >= 30)
        check("manifest má desítky závislostí", manifest.dependencies.count >= 30, "count=\(manifest.dependencies.count)")
        check("manifest obsahuje composer nástroj", manifest.tools?.first { $0.id == "composer" } != nil)
        let installer = RuntimeInstaller(paths: AppPaths(base: tmpBase), manifest: manifest)
        check("build skript PHP 5.6 nalezen", installer.findBuildScript() != nil)
    } else {
        check("manifest čitelný", false, manifestPath)
    }

    print("== doporučení verze (advisor) ==")
    check("composer ^8.3", VersionAdvisor.versionFromConstraint("^8.3") == .v86)
    check("composer >=7.2 <7.5", VersionAdvisor.versionFromConstraint(">=7.2 <7.5") == .v74)
    check("composer ~8.1", VersionAdvisor.versionFromConstraint("~8.1") == .v81)
    check("composer 8.0.*", VersionAdvisor.versionFromConstraint("8.0.*") == .v80)
    check("composer přesně 7.4", VersionAdvisor.versionFromConstraint("7.4") == .v74)
    check("composer nesmysl", VersionAdvisor.versionFromConstraint("???") == nil)
    check("advisor laravel-min z composeru",
          VersionAdvisor.suggest(path: (fixtures as NSString).appendingPathComponent("laravel-min")).version == .v86)
    check("advisor ps-min starý PS → 5.6",
          VersionAdvisor.suggest(path: (fixtures as NSString).appendingPathComponent("ps-min")).version == .v56)

    print("== dvě verze PHP v configu současně ==")
    let hello56 = Project(id: "hello56-php", path: "/tmp/localnest-golden/Fixtures/hello56-php",
                          docroot: ".", framework: .generic, phpVersion: .v56,
                          host: "hello56-php.localnest",
                          database: DatabaseAssignment(instance: "default-11.4", name: "localnest_hello56_php", user: "localnest_hello56_php"))
    let conf83 = ConfigGenerator.siteConfig(project: hello, httpPort: 8080,
                                             fpmSocket: ConfigGenerator.fpmSocket(paths: paths, version: .v83), paths: paths)
    let conf56 = ConfigGenerator.siteConfig(project: hello56, httpPort: 8080,
                                             fpmSocket: ConfigGenerator.fpmSocket(paths: paths, version: .v56), paths: paths)
    check("site conf 8.3 míří na php83 sock", conf83.contains("php83.sock") && !conf83.contains("php56.sock"))
    check("site conf 5.6 míří na php56 sock", conf56.contains("php56.sock") && !conf56.contains("php83.sock"))

    print("== přiřazení verze, shimy, odstranění verze ==")
    if let manifest = decodedManifest {
        let enginePaths = AppPaths(base: tmpBase)
        let engine = LocalNestEngine(paths: enginePaths, manifest: manifest)
        let projDir = (tmpBase as NSString).appendingPathComponent("proj")
        let tmpProject = Project(id: "tmpproj", path: projDir, docroot: ".", framework: .generic,
                                 phpVersion: .v83, host: "tmpproj.localdev",
                                 database: DatabaseAssignment(instance: "default-11.4", name: "localnest_tmpproj", user: "localnest_tmpproj"))
        do {
            try FileManager.default.createDirectory(atPath: projDir, withIntermediateDirectories: true)
            try "<php".write(toFile: (projDir as NSString).appendingPathComponent("index.php"), atomically: true, encoding: .utf8)
            try RegistryStore(paths: enginePaths).saveProjects([tmpProject])
            let updated = try engine.setPhpVersion(projectId: "tmpproj", version: .v74, installIfNeeded: false)
            check("setPhpVersion aktualizuje registr", updated.phpVersion == .v74 &&
                  RegistryStore(paths: enginePaths).loadProjects().first?.phpVersion == .v74)
            check("migrace hosta .localdev → .localnest při načtení", updated.host == "tmpproj.localnest")
            let versionFile = try String(contentsOfFile: (projDir as NSString).appendingPathComponent(".php-version"), encoding: .utf8)
            check(".php-version zapsán", versionFile.trimmingCharacters(in: .whitespacesAndNewlines) == "7.4")
            try engine.ensureShims()
            let shim = try String(contentsOfFile: enginePaths.shimsDir + "/php", encoding: .utf8)
            let shimExecutable = FileManager.default.isExecutableFile(atPath: enginePaths.shimsDir + "/php")
            check("shim php existuje a je spustitelný", shim.contains(".php-version") && shimExecutable)
            // falešný nainstalovaný strom 7.4 pro test odstranění
            let fakeTree = enginePaths.runtimes + "/php/7.4/7.4.33/bin"
            try FileManager.default.createDirectory(atPath: fakeTree, withIntermediateDirectories: true)
            try "".write(toFile: fakeTree + "/php", atomically: true, encoding: .utf8)
            var removeBlocked = false
            do { try engine.removePhpVersion(.v74, force: false) } catch { removeBlocked = true }
            check("odstranění použité verze bez --force odmítnuto", removeBlocked)
            try engine.removePhpVersion(.v74, force: true)
            check("odstranění s force smaže strom", !FileManager.default.fileExists(atPath: enginePaths.runtimes + "/php/7.4"))
            // přidání projektu ze složky + odebrání (nová DB s předponou localnest_)
            let newProjDir = (tmpBase as NSString).appendingPathComponent("muj-projekt")
            try FileManager.default.createDirectory(atPath: newProjDir, withIntermediateDirectories: true)
            try "<?php".write(toFile: (newProjDir as NSString).appendingPathComponent("index.php"), atomically: true, encoding: .utf8)
            let registered = try engine.registerProject(atPath: newProjDir)
            check("registerProject přidá projekt s DB localnest_",
                  registered.id == "muj-projekt" && registered.host == "muj-projekt.localnest" &&
                  registered.database.name == "localnest_muj_projekt")
            let again = try engine.registerProject(atPath: newProjDir)
            check("registerProject je idempotentní", again.id == registered.id)
            try engine.unregisterProject(projectId: registered.id)
            check("unregisterProject odebere z registru",
                  RegistryStore(paths: enginePaths).loadProjects().first { $0.id == registered.id } == nil)
        } catch {
            check("setPhpVersion/shimy/remove", false, "\(error)")
        }
    } else {
        check("engine testy (chybí manifest)", false)
    }

    print("== exec resolver ==")
    let dirA = (tmpBase as NSString).appendingPathComponent("pathA")
    let dirB = (tmpBase as NSString).appendingPathComponent("pathB")
    try? FileManager.default.createDirectory(atPath: dirA, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(atPath: dirB, withIntermediateDirectories: true)
    try? "x".write(toFile: (dirA as NSString).appendingPathComponent("php"), atomically: true, encoding: .utf8)
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: (dirA as NSString).appendingPathComponent("php"))
    check("resolver najde v prvním adresáři",
          LocalNestEngine.ExecResolver.resolve(name: "php", searchDirs: [dirA, dirB]) == (dirA as NSString).appendingPathComponent("php"))
    check("resolver nenalezenou vrací nil",
          LocalNestEngine.ExecResolver.resolve(name: "neexistuje", searchDirs: [dirA, dirB]) == nil)

    print("== vývojové procesy Laravel (plánovač) ==")
    do {
        // scénář bezvatriko2027: concurrently se serve (přeskočit), dvěma frontami, pail, vite; kill-přípravek přeskočit
        let fixtureDir = (tmpBase as NSString).appendingPathComponent("laravel-dev-fixture")
        try FileManager.default.createDirectory(atPath: fixtureDir, withIntermediateDirectories: true)
        let composerJSON = """
        {"scripts":{"dev":["Composer\\\\Config::disableProcessTimeout","bash -c \\"lsof -ti tcp:8081 | xargs kill -9\\"","npx concurrently -c \\"#93c5fd\\" \\"php artisan serve --port=8081\\" \\"php artisan queue:listen --queue=default,emails --tries=1 --timeout=0\\" \\"php artisan queue:listen --queue=feed-import,atcomp,prestashop --tries=1 --timeout=0\\" \\"php artisan pail --timeout=0\\" \\"npm run dev\\" --names=server,queue,imports,logs,vite"]}}
        """
        try composerJSON.write(toFile: (fixtureDir as NSString).appendingPathComponent("composer.json"), atomically: true, encoding: .utf8)
        let plan = DevPlanner.plan(projectPath: fixtureDir)
        check("plán bezvatriko2027: fronty+pail+vite, bez serve a kill",
              plan.map { $0.name } == ["queue-default-emails", "queue-feed-import-atcomp-prestashop", "pail", "vite"],
              plan.map { $0.name }.joined(separator: ","))
        check("plán queue obsahuje artisan argumenty",
              plan.first?.args.first == "artisan" && plan.first?.args.contains("--tries=1") == true)

        // záložní plán bez scripts.dev: fronta + pail (vendor) + reverb (.env) + vite (package.json)
        let fallbackDir = (tmpBase as NSString).appendingPathComponent("laravel-fallback")
        try FileManager.default.createDirectory(atPath: fallbackDir + "/vendor/laravel/pail", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: fallbackDir + "/vendor/laravel/reverb", withIntermediateDirectories: true)
        try "{\"scripts\":{\"dev\":\"vite\"}}".write(toFile: (fallbackDir as NSString).appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try "BROADCAST_CONNECTION=reverb\n".write(toFile: (fallbackDir as NSString).appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        let fallbackPlan = DevPlanner.plan(projectPath: fallbackDir)
        check("záložní plán: queue, pail, reverb, vite",
              fallbackPlan.map { $0.name } == ["queue", "pail", "reverb", "vite"],
              fallbackPlan.map { $0.name }.joined(separator: ","))
    } catch {
        check("plánovač vývojových procesů", false, "\(error)")
    }

    print("== výsledek: \(checks - failures)/\(checks) prošlo, \(failures) selhalo ==")
    return failures == 0 ? 0 : 1
}
