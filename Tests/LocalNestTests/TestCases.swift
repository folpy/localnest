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
            // prázdná složka (nový projekt bez webu) jde přidat ručně a přežije loadAll
            let emptyDir = (tmpBase as NSString).appendingPathComponent("prazdny-projekt")
            try FileManager.default.createDirectory(atPath: emptyDir, withIntermediateDirectories: true)
            let empty = try engine.registerProject(atPath: emptyDir)
            check("registerProject přijme i prázdnou složku",
                  empty.framework == .generic && empty.docroot == ".")
            check("ručně přidaný prázdný projekt přežije loadAll",
                  try engine.loadAll().contains { $0.id == empty.id })
            try engine.unregisterProject(projectId: empty.id)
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

    print("== Fáze 4: inventář migrace, pravidla frameworků, HTTPS, hosts ==")
    do {
        func fixtureProject(_ id: String, _ framework: FrameworkType, _ files: [String: String]) throws -> Project {
            let dir = (tmpBase as NSString).appendingPathComponent("mig-\(id)")
            for (rel, content) in files {
                let full = (dir as NSString).appendingPathComponent(rel)
                try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent,
                                                        withIntermediateDirectories: true)
                try content.write(toFile: full, atomically: true, encoding: .utf8)
            }
            return Project(id: id, path: dir, docroot: ".", framework: framework, phpVersion: .v83,
                           host: "\(id).localnest",
                           database: DatabaseAssignment(instance: "default-11.4", name: "localnest_\(id)", user: "localnest_\(id)"))
        }

        // PS 1.6: define konstanty v settings.inc.php (jednoduché i dvojité uvozovky)
        let ps16 = try fixtureProject("ps16x", .prestashop, ["config/settings.inc.php": """
        <?php
        define('_DB_SERVER_', 'localhost');
        define("_DB_NAME_", "moje_ps16");
        define('_DB_USER_', 'root');
        define('_DB_PASSWD_', 'tajne');
        """])
        let ps16Creds = MigrationInventoryParser.parse(project: ps16)
        check("inventář PS 1.6 ze settings.inc.php",
              ps16Creds?.name == "moje_ps16" && ps16Creds?.user == "root" && ps16Creds?.host == "localhost")

        // PS 1.7+: parameters.php
        let ps17 = try fixtureProject("ps17x", .prestashop, ["app/config/parameters.php": """
        <?php return ['database_host' => 'localhost', 'database_name' => 'kaufbauer_ps92',
                      'database_user' => 'root', 'database_password' => 'heslo'];
        """])
        let ps17Creds = MigrationInventoryParser.parse(project: ps17)
        check("inventář PS 17+ z parameters.php",
              ps17Creds?.name == "kaufbauer_ps92" && ps17Creds?.user == "root")

        // WordPress: wp-config.php
        let wp = try fixtureProject("wpx", .wordpress, ["wp-config.php": """
        <?php
        define( 'DB_NAME', "4fold" );
        define( 'DB_USER', 'root' );
        define( 'DB_PASSWORD', "heslo" );
        define( 'DB_HOST', 'localhost' );
        """])
        let wpCreds = MigrationInventoryParser.parse(project: wp)
        check("inventář WP z wp-config.php", wpCreds?.name == "4fold" && wpCreds?.host == "localhost")

        // Laravel: .env vč. portu (≠3306 se připojí k hostiteli)
        let lv = try fixtureProject("lvx", .laravel, [".env": """
        DB_CONNECTION=mysql
        DB_HOST=127.0.0.1
        DB_PORT=8889
        DB_DATABASE=bezvatriko2027
        DB_USERNAME=homestead
        DB_PASSWORD=heslo
        """])
        let lvCreds = MigrationInventoryParser.parse(project: lv)
        check("inventář Laravel z .env vč. portu",
              lvCreds?.name == "bezvatriko2027" && lvCreds?.host == "127.0.0.1:8889")

        // pravidla frameworků (§10.4): zákazy před obecným PHP handlerem
        let wpConf = ConfigGenerator.siteConfig(project: wp, httpPort: 8080, fpmSocket: socket, paths: paths)
        let wpDeny = wpConf.range(of: "wp-content/uploads")?.lowerBound
        let phpLoc = wpConf.range(of: "location ~ \\.php$")?.lowerBound
        check("WP: zákaz PHP v uploads před php handlerem",
              wpDeny != nil && phpLoc != nil && wpDeny! < phpLoc!)

        let ps16Conf = ConfigGenerator.siteConfig(project: ps16, httpPort: 8080, fpmSocket: socket, paths: paths)
        check("PS 1.6: zákaz PHP v img/upload, bez var/cache",
              ps16Conf.contains("^/(img|upload)/.*\\.php$") && !ps16Conf.contains("var/cache"))
        let ps17Dir = try fixtureProject("psgen17", .prestashop, ["app/AppKernel.php": "<?php"])
        var ps17Proj = ps17Dir
        ps17Proj.framework = .prestashop
        let ps17Conf = ConfigGenerator.siteConfig(project: ps17Proj, httpPort: 8080, fpmSocket: socket, paths: paths)
        check("PS 17+: zákaz PHP ve var/cache", ps17Conf.contains("^/var/cache/.*\\.php$"))
        check("detekce generace PS (16 vs 17+)",
              ConfigGenerator.prestashopGeneration(path: ps16.path) == 16 &&
              ConfigGenerator.prestashopGeneration(path: ps17Proj.path) == 17)

        // Laravel front controller
        let lvConf = ConfigGenerator.siteConfig(project: lv, httpPort: 8080, fpmSocket: socket, paths: paths)
        check("Laravel: try_files na /index.php?$query_string",
              lvConf.contains("/index.php?$query_string"))

        // HTTPS: redirect varianta i bez redirectu
        let httpsProj = Project(id: "securex", path: wp.path, docroot: ".", framework: .wordpress,
                                phpVersion: .v83, host: "securex.localnest",
                                database: DatabaseAssignment(instance: "default-11.4", name: "localnest_securex", user: "localnest_securex"),
                                httpsEnabled: true, httpsRedirect: true)
        let httpsConf = ConfigGenerator.siteConfig(project: httpsProj, httpPort: 8081, fpmSocket: socket, paths: paths,
                                                   httpsEnabled: true, httpsRedirect: true, httpsPort: 8443,
                                                   certPath: "/tmp/x.crt", keyPath: "/tmp/x.key")
        check("HTTPS+redirect: 301 na https a ssl listen",
              httpsConf.contains("return 301 https://securex.localnest:8443$request_uri;") &&
              httpsConf.contains("listen 127.0.0.1:8443 ssl;") && httpsConf.contains("ssl_certificate \"/tmp/x.crt\""))
        let httpsNoRedirect = ConfigGenerator.siteConfig(project: httpsProj, httpPort: 8081, fpmSocket: socket, paths: paths,
                                                         httpsEnabled: true, httpsRedirect: false, httpsPort: 8443,
                                                         certPath: "/tmp/x.crt", keyPath: "/tmp/x.key")
        check("HTTPS bez redirectu: HTTP i HTTPS server bloky",
              httpsNoRedirect.contains("listen 127.0.0.1:8081;") && httpsNoRedirect.contains("listen 127.0.0.1:8443 ssl;") &&
              !httpsNoRedirect.contains("return 301"))

        // registr z předchozích fází (bez https polí) se načte s výchozími hodnotami
        let legacyProjectJSON = """
        {"id":"stary","path":"/tmp/stary","docroot":".","framework":"generic","phpVersion":"8.3",
         "host":"stary.localnest","database":{"instance":"default-11.4","name":"localdev_stary","user":"localdev_stary"}}
        """
        let legacyProject = try? JSONDecoder().decode(Project.self, from: Data(legacyProjectJSON.utf8))
        check("legacy registr projektu: https výchozí vypnuto",
              legacyProject?.httpsEnabled == false && legacyProject?.httpsRedirect == true)

        // spravovaný blok /etc/hosts: zachová cizí řádky, nahradí starý blok, idempotentní
        let existing = "127.0.0.1 localhost\n::1 localhost\n192.168.1.5 router\n"
        let block = HostsBlock.block(for: ["b.localnest", "a.localnest", "a.localnest"])
        check("hosts blok seřazený a bez duplicit",
              block?.contains("127.0.0.1 a.localnest\n127.0.0.1 b.localnest") == true)
        let withBlock = HostsBlock.replacing(in: existing, block: block)
        check("hosts: cizí řádky zachovány",
              withBlock.contains("192.168.1.5 router") && withBlock.contains(HostsBlock.beginMarker))
        let replaced = HostsBlock.replacing(in: withBlock, block: HostsBlock.block(for: ["c.localnest"]))
        check("hosts: starý blok nahrazen, nový přítomen",
              !replaced.contains("a.localnest") && replaced.contains("c.localnest"))
        let removed = HostsBlock.replacing(in: withBlock, block: nil)
        check("hosts: odebrání bloku zachová ostatní",
              !removed.contains("LocalNest") && removed.contains("192.168.1.5 router"))
    } catch {
        check("Fáze 4 (inventář/pravidla/https/hosts)", false, "\(error)")
    }

    print("== Fáze 5: doctor (podpůrné funkce + oprava .php-version) ==")
    do {
        let modules = DoctorSupport.parsePhpModules("""
        [PHP Modules]
        Core
        curl
        intl
        [Zend Modules]
        Zend OPcache
        """)
        check("doctor: parsování php -m", modules == ["core", "curl", "intl"], "\(modules)")
        check("doctor: živý proces poznán", DoctorSupport.isProcessAlive(pid: Int(getpid())))
        check("doctor: mrtvý proces poznán", !DoctorSupport.isProcessAlive(pid: 999_999))

        if let manifest = decodedManifest {
            let doctorBase = (tmpBase as NSString).appendingPathComponent("doctor-engine")
            let doctorPaths = AppPaths(base: doctorBase)
            let doctorEngine = LocalNestEngine(paths: doctorPaths, manifest: manifest)
            let projDir = (doctorBase as NSString).appendingPathComponent("bezphpverze")
            try FileManager.default.createDirectory(atPath: projDir, withIntermediateDirectories: true)
            try "<?php".write(toFile: (projDir as NSString).appendingPathComponent("index.php"), atomically: true, encoding: .utf8)
            let proj = Project(id: "bezphpverze", path: projDir, docroot: ".", framework: .generic,
                               phpVersion: .v83, host: "bezphpverze.localnest",
                               database: DatabaseAssignment(instance: "default-11.4", name: "localnest_bezphpverze", user: "localnest_bezphpverze"))
            try RegistryStore(paths: doctorPaths).saveProjects([proj])
            let report = try doctorEngine.doctorReport()
            let versionCheck = report.checks.first { $0.id == "php-version-files" }
            check("doctor: chybějící .php-version je varování",
                  versionCheck?.status == "warning" && versionCheck?.detail.contains("bezphpverze") == true,
                  versionCheck?.detail ?? "chybí")
            check("doctor: součty sedí", report.okCount + report.warningCount + report.errorCount == report.checks.count)
            let fixed = try doctorEngine.repairPhpVersionFiles()
            let written = (try? String(contentsOfFile: (projDir as NSString).appendingPathComponent(".php-version"), encoding: .utf8)) ?? ""
            check("doctor oprava: .php-version zapsán podle registru",
                  fixed >= 1 && written.trimmingCharacters(in: .whitespacesAndNewlines) == "8.3")
            let afterRepair = try doctorEngine.doctorReport()
            check("doctor po opravě: .php-version OK",
                  afterRepair.checks.first { $0.id == "php-version-files" }?.status == "ok")
            // odinstalace runtime dat na dočasném enginu: smaže runtimes/, registr nechá
            let fakeRuntime = (doctorPaths.runtimes as NSString).appendingPathComponent("php/fake.bin")
            try FileManager.default.createDirectory(atPath: (fakeRuntime as NSString).deletingLastPathComponent,
                                                     withIntermediateDirectories: true)
            try "x".write(toFile: fakeRuntime, atomically: true, encoding: .utf8)
            try doctorEngine.uninstallRuntimeData()
            let stillThere = FileManager.default.fileExists(atPath: doctorPaths.runtimes)
            let registryIds = RegistryStore(paths: doctorPaths).loadProjects().map { $0.id }
            check("odinstalace runtime: adresář runtimes smazán, registr zachován",
                  !stillThere && registryIds.contains("bezphpverze"),
                  "runtimes existuje=\(stillThere)")
        } else {
            check("doctor engine test (chybí manifest)", false)
        }
    } catch {
        check("doctor", false, "\(error)")
    }

    print("== výsledek: \(checks - failures)/\(checks) prošlo, \(failures) selhalo ==")
    return failures == 0 ? 0 : 1
}
