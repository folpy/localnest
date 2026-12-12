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
    check("phase1 pouze 8.3", PhpVersion.phase1Installed == [.v83])

    print("== discovery (§10.2) ==")
    let fixtures = (repoRoot() as NSString).appendingPathComponent("Fixtures")
    let scan = ProjectDiscovery.scan(roots: [fixtures])
    let byFolder = Dictionary(uniqueKeysWithValues: scan.projects.map { ($0.folderName, $0) })
    check("discovery najde 4 fixture weby", scan.projects.count == 4, "nalezeno: \(scan.projects.map { $0.folderName })")
    check("discovery ne-web vyloučen", byFolder["non-web"] == nil && scan.nonWebCount == 1)
    check("hello-php generic + kořen", byFolder["hello-php"]?.framework == .generic && byFolder["hello-php"]?.docroot == ".")
    check("laravel-min laravel + public", byFolder["laravel-min"]?.framework == .laravel && byFolder["laravel-min"]?.docroot == "public")
    check("wp-min wordpress", byFolder["wp-min"]?.framework == .wordpress)
    check("ps-min prestashop", byFolder["ps-min"]?.framework == .prestashop)

    print("== generování konfigurací (golden files) ==")
    let goldenBase = "/tmp/localdev-golden"
    let paths = AppPaths(base: goldenBase)
    let hello = Project(id: "hello-php", path: "/tmp/localdev-golden/Fixtures/hello-php",
                        docroot: ".", framework: .generic, phpVersion: .v83,
                        host: "hello-php.localdev",
                        database: DatabaseAssignment(instance: "default-11.4", name: "localdev_hello_php", user: "localdev_hello_php"))
    let socket = ConfigGenerator.fpmSocket(paths: paths, version: .v83)
    let site = ConfigGenerator.siteConfig(project: hello, httpPort: 8080, fpmSocket: socket, paths: paths, isDefault: true)
    let fpm = ConfigGenerator.fpmConfig(paths: paths, version: .v83, mode: .dynamic)
    func golden(_ name: String) -> String {
        let path = ((repoRoot() as NSString).appendingPathComponent("Tests/golden") as NSString).appendingPathComponent(name)
        return (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }
    check("golden site conf", trimmed(site) == trimmed(golden("hello-php.conf")), "\n--- generováno ---\n\(site)\n--- golden ---\n\(golden("hello-php.conf"))")
    check("golden fpm conf", trimmed(fpm) == trimmed(golden("php83-fpm.conf")), "\n--- generováno ---\n\(fpm)\n--- golden ---\n\(golden("php83-fpm.conf"))")
    check("fpm socket cesta", socket == "/tmp/localdev-golden/run/php83.sock")

    print("== zápis konfigurací na disk ==")
    let tmpBase = (NSTemporaryDirectory() as NSString).appendingPathComponent("localdev-tests-\(UUID().uuidString)")
    let tmpPaths = AppPaths(base: tmpBase)
    do {
        try ConfigGenerator.writeAll(paths: tmpPaths, projects: [hello], httpPort: 18080,
                                     mariadbPort: 13306, fpmMode: .dynamic, phpVersions: [.v83],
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
    if let data = try? Data(contentsOf: URL(fileURLWithPath: manifestPath)),
       let manifest = try? JSONDecoder().decode(ManifestFile.self, from: data) {
        check("manifest obsahuje php 8.3", (try? manifest.bottle(kind: "php", phpVersion: .v83)) != nil)
        check("manifest obsahuje nginx a mariadb",
              (try? manifest.bottle(kind: "nginx")) != nil && (try? manifest.bottle(kind: "mariadb")) != nil)
        let php83 = manifest.bottles.first { $0.id == "php@8.3" }
        check("manifest php@8.3 má golden_gate lahev", php83?.bottles["arm64_golden_gate"] != nil)
        check("manifest má desítky závislostí", manifest.dependencies.count >= 30, "count=\(manifest.dependencies.count)")
    } else {
        check("manifest čitelný", false, manifestPath)
    }

    print("== výsledek: \(checks - failures)/\(checks) prošlo, \(failures) selhalo ==")
    return failures == 0 ? 0 : 1
}
