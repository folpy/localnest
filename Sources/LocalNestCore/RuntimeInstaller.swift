import Foundation
import CryptoKit

/// Instalátor runtime lahví (§7 DECISIONS): stáhne lahev z GHCR, ověří SHA256
/// proti manifestu, rozbalí a přebalí Homebrew závislosti na soukromé `@rpath`
/// knihovny vedle binárek, podepíše ad-hoc a ověří smoke testem (`-v`).
/// Globální Homebrew uživatele není podmínkou běhu ani stahování.
public final class RuntimeInstaller {
    public let paths: AppPaths
    public let manifest: ManifestFile
    private var tokenCache: [String: String] = [:]

    public init(paths: AppPaths, manifest: ManifestFile) {
        self.paths = paths; self.manifest = manifest
    }

    public typealias Progress = (String) -> Void

    /// Nainstaluje hlavní stromy (nginx, mariadb, PHP verze) včetně závislostí.
    /// Idempotentní: existující a funkční strom přeskočí.
    public func ensureInstalled(phpVersions: [PhpVersion], progress: @escaping Progress) throws {
        try paths.ensureDirectories()
        let osMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion

        // rychlá cesta: když všechny požadované stromy existují a projdou smoke
        // testem, závislosti se vůbec nestahují (jinak by každý start stahoval ~350 MB)
        var missing: [(kind: String, version: PhpVersion?)] = []
        for kind in ["nginx", "mariadb"] where !mainTreeOK(kind: kind, phpVersion: nil) {
            missing.append((kind, nil))
        }
        for version in phpVersions where !mainTreeOK(kind: "php", phpVersion: version) {
            missing.append(("php", version))
        }
        guard !missing.isEmpty else {
            progress("Runtime je nainstalovaný")
            return
        }

        // 1) stáhnout jen závislosti chybějících stromů (uzavření z manifestu)
        var depIds = Set<String>()
        for item in missing {
            let entry = try manifest.bottle(kind: item.kind, phpVersion: item.version)
            depIds.formUnion(entry.deps ?? [])
        }
        let depLibs = try downloadDependencyLibraries(osMajor: osMajor, onlyIds: depIds, progress: progress)

        // 2) jen chybějící hlavní stromy (PHP 5.6 jde přes vlastní build s mcrypt)
        for item in missing {
            if item.kind == "php", item.version == .v56 {
                try ensureCustomPhp56(depLibs: depLibs, progress: progress)
            } else {
                try ensureMainTree(kind: item.kind, phpVersion: item.version,
                                   osMajor: osMajor, depLibs: depLibs, progress: progress)
            }
        }

        // pool knihoven po úspěšné instalaci uklidit — stromy mají vlastní kopie
        // a při příští potřebě se závislosti stáhnou znovu podle manifestu
        if let items = try? FileManager.default.contentsOfDirectory(atPath: paths.depsLib) {
            for name in items {
                try? FileManager.default.removeItem(atPath: (paths.depsLib as NSString).appendingPathComponent(name))
            }
        }
    }

    public static func sha256Hex(file: String) throws -> String {
        let data = try Data(contentsOf: URL(fileURLWithPath: file))
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Stáhne pomocné nástroje z manifestu (Composer phar) do runtimes/tools/.
    public func ensureTools(progress: @escaping Progress) throws {
        guard let tool = manifest.tools?.first(where: { $0.id == "composer" }) else { return }
        let fm = FileManager.default
        if fm.fileExists(atPath: paths.composerPhar) {
            if (try? Self.sha256Hex(file: paths.composerPhar)) == tool.sha256 { return }
            try? fm.removeItem(atPath: paths.composerPhar)
        }
        try fm.createDirectory(atPath: paths.toolsDir, withIntermediateDirectories: true)
        progress("Stahuji Composer \(tool.version)…")
        let tmp = paths.composerPhar + ".tmp"
        let r = Shell.run("/usr/bin/curl", ["-fsSL", "--http1.1", "--retry", "3", "--max-time", "300",
                                            "-o", tmp, tool.url])
        guard r.ok else {
            throw LocalNestError.commandFailed("Stažení Composeru selhalo: \(r.stderr)")
        }
        guard (try? Self.sha256Hex(file: tmp)) == tool.sha256 else {
            try? fm.removeItem(atPath: tmp)
            throw LocalNestError.checksumMismatch("composer.phar: SHA256 nesouhlasí s manifestem")
        }
        try fm.moveItem(atPath: tmp, toPath: paths.composerPhar)
    }

    private func mainTreeOK(kind: String, phpVersion: PhpVersion?) -> Bool {
        guard let entry = try? manifest.bottle(kind: kind, phpVersion: phpVersion) else { return false }
        let versionDir = (paths.runtimes as NSString)
            .appendingPathComponent("\(kind)/\(entry.versionKey)/\(entry.version)")
        return FileManager.default.fileExists(atPath: versionDir)
            && smokeTest(kind: kind, phpVersion: phpVersion, versionDir: versionDir)
    }

    // MARK: - stahování

    private func ghcrToken(scope: String) throws -> String {
        if let cached = tokenCache[scope] { return cached }
        let url = "https://ghcr.io/token?service=ghcr.io&scope=" +
            scope.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        // GHCR token endpoint při častém volání občas odmítne (DENIED) — opakujeme s pauzou
        for attempt in 1...4 {
            let result = Shell.run("/usr/bin/curl", [
                "-fsSL", "--max-time", "30", "--retry", "3", "--retry-all-errors", "--retry-delay", "2", url,
            ])
            if result.ok,
               let data = result.stdout.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let token = json["token"] as? String {
                tokenCache[scope] = token
                return token
            }
            if attempt < 4 { Thread.sleep(forTimeInterval: 3) }
        }
        throw LocalNestError.commandFailed("Nepodařilo se získat token pro stažení z GHCR (zkuste to prosím znovu za chvíli)")
    }

    private func downloadBottle(_ entry: ManifestFile.BottleEntry, tag: String, progress: @escaping Progress) throws -> String {
        guard let bottleTag = entry.bottles[tag] else {
            throw LocalNestError.commandFailed("\(entry.id): pro toto macOS není lahev (tag \(tag))")
        }
        let token = try ghcrToken(scope: bottleTag.tokenScope)
        let dest = (paths.downloadTmp as NSString)
            .appendingPathComponent("\(entry.id)-\(entry.version).tar.gz")
        progress("Stahuji \(entry.id) \(entry.version)…")
        let result = Shell.run("/usr/bin/curl", [
            "-fsSL", "--http1.1", "--retry", "3", "--retry-delay", "2", "--max-time", "600",
            "-H", "Authorization: Bearer \(token)",
            "-o", dest, bottleTag.url,
        ])
        guard result.ok else {
            throw LocalNestError.commandFailed("Stažení \(entry.id) selhalo: \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        // kontrola SHA256 proti manifestu (před jakýmkoli rozbalením)
        let digest = try Self.sha256Hex(file: dest)
        guard digest == bottleTag.sha256 else {
            try? FileManager.default.removeItem(atPath: dest)
            throw LocalNestError.checksumMismatch("\(entry.id): SHA256 nesouhlasí s manifestem")
        }
        return dest
    }

    /// Rozbalí lahev do cíle a vrátí cestu ke kořenu `<formula>/<verze>`.
    private func extractBottle(tarPath: String, into destDir: String) throws -> String {
        try FileManager.default.createDirectory(atPath: destDir, withIntermediateDirectories: true)
        let result = Shell.run("/usr/bin/tar", ["-xzf", tarPath, "-C", destDir])
        guard result.ok else {
            throw LocalNestError.commandFailed("Rozbalení lahve selhalo: \(result.stderr)")
        }
        let items = try FileManager.default.contentsOfDirectory(atPath: destDir)
        guard items.count == 1 else {
            throw LocalNestError.commandFailed("Neočekávaná struktura lahve \(tarPath)")
        }
        // lahev má strukturu <formula>/<verze>/… — sestoupit až do verze
        var root = (destDir as NSString).appendingPathComponent(items[0])
        if let inner = try? FileManager.default.contentsOfDirectory(atPath: root), inner.count == 1 {
            root = (root as NSString).appendingPathComponent(inner[0])
        }
        guard (try? FileManager.default.contentsOfDirectory(atPath: root)) != nil else {
            throw LocalNestError.commandFailed("Neočekávaná struktura lahve \(tarPath)")
        }
        return root
    }

    // MARK: - závislosti

    /// Stáhne lahve závislostí, zkopíruje jejich `lib/*.dylib` (skutečné soubory)
    /// do poolu `runtimes/.deps-lib` a vrátí seznam názvů knihoven.
    private func downloadDependencyLibraries(osMajor: Int, onlyIds: Set<String>, progress: @escaping Progress) throws -> Set<String> {
        let tag = ManifestFile.bottleTag(forOSMajor: osMajor)
        let fm = FileManager.default
        var libs: Set<String> = []
        for entry in manifest.dependencies where onlyIds.isEmpty || onlyIds.contains(entry.id) {
            guard entry.bottles[tag] != nil else { continue }
            progress("Závislost \(entry.id) \(entry.version)…")
            let tarPath = try downloadBottle(entry, tag: tag, progress: progress)
            let extractDir = (paths.downloadTmp as NSString)
                .appendingPathComponent("\(entry.id)-\(entry.version)")
            let root = try extractBottle(tarPath: tarPath, into: extractDir)
            harvestLibraries(from: root, into: paths.depsLib, collected: &libs)
            try? fm.removeItem(atPath: tarPath)
            try? fm.removeItem(atPath: extractDir)
        }
        return libs
    }

    private func harvestLibraries(from root: String, into libDir: String, collected: inout Set<String>) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: (root as NSString).appendingPathComponent("lib")) else { return }
        for name in items where name.contains(".dylib") {
            let src = ((root as NSString).appendingPathComponent("lib") as NSString).appendingPathComponent(name)
            let dst = (libDir as NSString).appendingPathComponent(name)
            Self.copyRealFile(src: src, dst: dst)
            collected.insert(name)
        }
    }

    /// Kopie podle obsahu (následuje symlinky jako Python copy2 ve spikech Fáze 0).
    static func copyRealFile(src: String, dst: String) {
        let fm = FileManager.default
        var current = src
        var seen = Set<String>()
        while let dest = try? fm.destinationOfSymbolicLink(atPath: current) {
            if seen.contains(current) { break }
            seen.insert(current)
            current = dest.hasPrefix("/") ? dest : ((current as NSString).deletingLastPathComponent as NSString)
                .appendingPathComponent(dest)
        }
        try? fm.removeItem(atPath: dst)
        try? fm.copyItem(atPath: current, toPath: dst)
        try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dst)
    }

    // MARK: - hlavní stromy

    private func ensureMainTree(kind: String, phpVersion: PhpVersion?, osMajor: Int,
                                depLibs: Set<String>, progress: @escaping Progress) throws {
        let tag = ManifestFile.bottleTag(forOSMajor: osMajor)
        let entry = try manifest.bottle(kind: kind, phpVersion: phpVersion)
        let targetRoot = (paths.runtimes as NSString)
            .appendingPathComponent("\(kind)/\(entry.versionKey)")
        let versionDir = (targetRoot as NSString).appendingPathComponent(entry.version)
        if FileManager.default.fileExists(atPath: versionDir) {
            if smokeTest(kind: kind, phpVersion: phpVersion, versionDir: versionDir) {
                progress("\(entry.id) \(entry.version) už je nainstalovaný")
                return
            }
            progress("\(entry.id) \(entry.version) je poškozený, instaluji znovu…")
            try? FileManager.default.removeItem(atPath: targetRoot)
        }
        progress("Instaluji \(entry.id) \(entry.version)…")
        let tarPath = try downloadBottle(entry, tag: tag, progress: progress)
        let stagingRoot = (paths.downloadTmp as NSString).appendingPathComponent("main-\(entry.id)")
        let extracted = try extractBottle(tarPath: tarPath, into: stagingRoot)
        try? FileManager.default.removeItem(atPath: tarPath)
        try installTree(kind: kind, phpVersion: phpVersion, sourceRoot: extracted,
                        depLibs: depLibs, progress: progress)
        try? FileManager.default.removeItem(atPath: stagingRoot)
    }

    /// Nainstaluje strom ze zdrojového adresáře (lahev po rozbalení, nebo výstup
    /// vlastního buildu PHP 5.6): zkopíruje do runtime, přebalí závislosti na @rpath,
    /// prořeže nepoužité knihovny a ověří smoke testem.
    func installTree(kind: String, phpVersion: PhpVersion?, sourceRoot: String,
                     depLibs: Set<String>, progress: @escaping Progress) throws {
        let entry = try manifest.bottle(kind: kind, phpVersion: phpVersion)
        let targetRoot = (paths.runtimes as NSString)
            .appendingPathComponent("\(kind)/\(entry.versionKey)")
        try FileManager.default.createDirectory(atPath: targetRoot, withIntermediateDirectories: true)
        let stagedVersionDir = (targetRoot as NSString).appendingPathComponent(entry.version)
        if FileManager.default.fileExists(atPath: stagedVersionDir) {
            try FileManager.default.removeItem(atPath: stagedVersionDir)
        }
        try FileManager.default.copyItem(atPath: sourceRoot, toPath: stagedVersionDir)
        makeWritable(stagedVersionDir)

        // nakopírovat knihovny závislostí hned vedle binárek stromu
        let treeLib = (stagedVersionDir as NSString).appendingPathComponent("lib")
        try FileManager.default.createDirectory(atPath: treeLib, withIntermediateDirectories: true)
        var available = depLibs
        if let poolItems = try? FileManager.default.contentsOfDirectory(atPath: paths.depsLib) {
            for name in poolItems where name.contains(".dylib") {
                let src = (paths.depsLib as NSString).appendingPathComponent(name)
                let dst = (treeLib as NSString).appendingPathComponent(name)
                Self.copyRealFile(src: src, dst: dst)
                available.insert(name)
            }
        }
        rewriteTree(versionDir: stagedVersionDir, availableLibBasenames: available)
        pruneUnusedLibraries(versionDir: stagedVersionDir)
        makeWritable(stagedVersionDir)

        guard smokeTest(kind: kind, phpVersion: phpVersion, versionDir: stagedVersionDir) else {
            // strom záměrně ponecháváme pro diagnostiku; příští pokus ho před reinstalací smaže
            throw LocalNestError.commandFailed(
                "\(entry.id) \(entry.version) po instalaci neprošel smoke testem (binárka nejde spustit)")
        }
        progress("Hotovo: \(entry.id) \(entry.version)")
    }

    // MARK: - vlastní build PHP 5.6 s mcrypt

    /// Najde build skript pro PHP 5.6 s mcrypt (repo Scripts/, bundle Resources, vedle binárky).
    public func findBuildScript() -> String? {
        var candidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["LOCALNEST_PHP56_SCRIPT"], !env.isEmpty {
            candidates.append(env)
        } else if let env = ProcessInfo.processInfo.environment["LOCALDEV_PHP56_SCRIPT"], !env.isEmpty {
            candidates.append(env)
        }
        let rawExeDir = (ProcessInfo.processInfo.arguments.first.map {
            ($0 as NSString).deletingLastPathComponent
        }) ?? "."
        let exeDir = rawExeDir.hasPrefix("/") ? rawExeDir :
            ((FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(rawExeDir) as NSString).standardizingPath
        candidates.append((exeDir as NSString).appendingPathComponent("build-php56-mcrypt.sh"))
        candidates.append((exeDir as NSString).appendingPathComponent("../Resources/build-php56-mcrypt.sh"))
        candidates.append((exeDir as NSString).appendingPathComponent("../MacOS/../Resources/build-php56-mcrypt.sh"))
        if let bundlePath = Bundle.main.path(forResource: "build-php56-mcrypt", ofType: "sh") {
            candidates.append(bundlePath)
        }
        var dir = exeDir
        for _ in 0..<5 {
            candidates.append((dir as NSString).appendingPathComponent("Scripts/build-php56-mcrypt.sh"))
            dir = (dir as NSString).deletingLastPathComponent
            if dir.isEmpty || dir == "/" { break }
        }
        return candidates.map { ($0 as NSString).standardizingPath }
            .first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Běh s výstupem do dočasného log souboru (žádné pipe — ty s dlouhým buildem
    /// a jeho vnoučaty spolehlivě nedetekují konec). Po dokončení předá log po řádcích.
    private func runStreaming(executable: String, args: [String],
                              environment: [String: String], onLine: @escaping (String) -> Void) throws {
        let logPath = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("LocalNestPhp56Build-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: logPath, contents: nil)
        defer { try? FileManager.default.removeItem(atPath: logPath) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.environment = environment
        if let handle = FileHandle(forWritingAtPath: logPath) {
            process.standardOutput = handle
            process.standardError = handle
        }
        try process.run()
        process.waitUntilExit()
        try? FileHandle(forReadingAtPath: logPath)?.close()
        let logText = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
        for line in logText.split(separator: "\n", omittingEmptySubsequences: false) {
            onLine(String(line))
        }
        guard process.terminationStatus == 0 else {
            let tail = logText.components(separatedBy: "\n").suffix(5).joined(separator: "\n")
            throw LocalNestError.commandFailed(
                "Build PHP 5.6 selhal (exit \(process.terminationStatus)). Poslední řádky logu:\n\(tail)")
        }
    }

    /// PHP 5.6 z vlastního buildu s mcrypt (Scripts/build-php56-mcrypt.sh).
    /// Když skript není dostupný, spadne na standardní lahev (bez mcrypt).
    public func ensureCustomPhp56(depLibs: Set<String>? = nil, progress: @escaping Progress) throws {
        if let dir = try? paths.runtimeDir(kind: "php", phpVersion: .v56, manifest: manifest),
           smokeTest(kind: "php", phpVersion: .v56, versionDir: dir) {
            progress("PHP 5.6 (vlastní build s mcrypt) už je nainstalované")
            return
        }
        guard let script = findBuildScript() else {
            progress("Build skript pro PHP 5.6 s mcrypt nenalezen — instaluji standardní lahev")
            let osMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
            let libs: Set<String>
            if let depLibs {
                libs = depLibs
            } else {
                libs = try downloadDependencyLibraries(
                    osMajor: osMajor,
                    onlyIds: Set((try manifest.bottle(kind: "php", phpVersion: .v56)).deps ?? []),
                    progress: progress)
            }
            try ensureMainTree(kind: "php", phpVersion: .v56, osMajor: osMajor, depLibs: libs, progress: progress)
            return
        }
        let libs: Set<String>
        if let depLibs {
            libs = depLibs
        } else {
            let osMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
            libs = try downloadDependencyLibraries(
                osMajor: osMajor,
                onlyIds: Set((try manifest.bottle(kind: "php", phpVersion: .v56)).deps ?? []),
                progress: progress)
        }
        // build musí mířit do cesty BEZ mezery (Application Support ji má) —
        // PHP build systém s mezerami v prefixu padá; strom pak přesune installTree
        let outDir = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("LocalNestPhp56Out-\(UUID().uuidString)")
        try? FileManager.default.removeItem(atPath: outDir)
        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        progress("Kompiluji PHP 5.6 s mcrypt (build skript, může trvat několik minut)…")
        var env = ProcessInfo.processInfo.environment
        if let manifestPath = ManifestFile.locatePath() {
            env["LOCALNEST_MANIFEST"] = manifestPath
        }
        try runStreaming(executable: "/bin/bash", args: [script, outDir], environment: env) { chunk in
            for line in chunk.split(separator: "\n", omittingEmptySubsequences: false) {
                progress(String(line))
            }
        }
        progress("Instaluji zkompilované PHP 5.6…")
        try installTree(kind: "php", phpVersion: .v56, sourceRoot: outDir, depLibs: libs, progress: progress)
        try? FileManager.default.removeItem(atPath: outDir)
    }

    private func makeWritable(_ dir: String) {
        Shell.run("/bin/chmod", ["-R", "u+w", dir])
    }

    private func smokeTest(kind: String, phpVersion: PhpVersion?, versionDir: String) -> Bool {
        let probe: String
        switch kind {
        case "php": probe = (versionDir as NSString).appendingPathComponent("bin/php")
        case "mariadb": probe = (versionDir as NSString).appendingPathComponent("bin/mariadbd")
        default: probe = (versionDir as NSString).appendingPathComponent("bin/nginx")
        }
        guard FileManager.default.fileExists(atPath: probe) else { return false }
        let flag = kind == "mariadb" ? "--version" : "-v"
        guard Shell.run(probe, [flag]).ok else { return false }
        if kind == "php" {
            // silnější smoke: OPcache/intl se musí načíst (jinak je strom nepoužitelný,
            // i když holé `php -v` projde)
            let extRoot = (versionDir as NSString).appendingPathComponent("lib/php")
            if let subs = try? FileManager.default.contentsOfDirectory(atPath: extRoot) {
                for sub in subs {
                    let dir = (extRoot as NSString).appendingPathComponent(sub)
                    let opcache = (dir as NSString).appendingPathComponent("opcache.so")
                    if FileManager.default.fileExists(atPath: opcache) {
                        let r = Shell.run(probe, ["-d", "zend_extension=\(opcache)", "-r", "echo 1;"])
                        if !r.ok || !r.stdout.contains("1") { return false }
                    }
                }
            }
            // PHP 5.6 musí mít mcrypt (vlastní build) — lahev ho nemá a bezvatriko by padlo;
            // hlídáme i pdo_mysql (chyběl v první verzi buildu kvůli chybějícímu configure flagu)
            if phpVersion == .v56 {
                let modules = Shell.run(probe, ["-m"]).stdout
                let names = modules.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                if !names.contains("mcrypt") || !names.contains("pdo_mysql") { return false }
            }
        }
        return true
    }

    // MARK: - přepis cest (`@rpath`) — automatizovaná verze spike z Fáze 0

    func rewriteTree(versionDir: String, availableLibBasenames: Set<String>) {
        let fm = FileManager.default
        var files: [String] = []
        if let enumerator = fm.enumerator(atPath: versionDir) {
            for case let item as String in enumerator {
                let full = (versionDir as NSString).appendingPathComponent(item)
                if isMachO(full) { files.append(full) }
            }
        }
        // vlastní knihovny stromu patří do @rpath výčtu taky (libmariadb apod.)
        var available = availableLibBasenames
        for f in files where (f as NSString).pathExtension == "dylib" {
            available.insert((f as NSString).lastPathComponent)
        }
        let rpaths = ["@loader_path", "@loader_path/../lib", "@loader_path/../../lib",
                      "@loader_path/../../../lib", "@loader_path/../../../../lib"]
        for file in files {
            let deps = otoolDependencies(file)
            var changed = false
            for dep in deps {
                let base = (dep as NSString).lastPathComponent
                // přepisujeme brew cesty i čisté @loader_path/<base> (např. vnitřní
                // závislosti ICU knihoven), pokud knihovnu máme ve vlastním stromu
                let loaderLocal = dep.hasPrefix("@loader_path/") || dep.hasPrefix("@executable_path/")
                // vlastní build zapisuje absolutní cesty do dočasného adresáře buildu —
                // ty musí na @rpath taky (jinak dyld po smazání buildu knihovny nenajde)
                let absoluteOutsideTree = dep.hasPrefix("/") && !dep.hasPrefix("/usr/") &&
                    !dep.hasPrefix("/System/") && !dep.hasPrefix(versionDir)
                if (isBrewDependency(dep) || loaderLocal || absoluteOutsideTree) && available.contains(base) {
                    Shell.run("/usr/bin/install_name_tool", ["-change", dep, "@rpath/" + base, file])
                    changed = true
                }
            }
            if (file as NSString).pathExtension == "dylib" {
                let id = dylibID(file)
                let idOutsideTree = id.hasPrefix("/") && !id.hasPrefix("/usr/") &&
                    !id.hasPrefix("/System/") && !id.hasPrefix(versionDir)
                if isBrewDependency(id) || idOutsideTree {
                    Shell.run("/usr/bin/install_name_tool",
                              ["-id", "@rpath/" + (file as NSString).lastPathComponent, file])
                    changed = true
                }
            }
            for rp in rpaths {
                Shell.run("/usr/bin/install_name_tool", ["-add_rpath", rp, file])
            }
            // podepisujeme VŽECHNY Mach-O soubory: i přidání rpath invaliduje původní
            // podpis a nepodepsané .so (opcache) macOS při dlopen zabije (exit 137)
            _ = changed
            Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", file])
        }
    }

    private func isBrewDependency(_ dep: String) -> Bool {
        if dep.hasPrefix("/usr/") || dep.hasPrefix("/System/") || dep.hasPrefix("@") && !dep.contains("/opt/") {
            // @loader_path systému (např. @rpath už přepsané) nech být; @loader_path/.../opt/... je brew
            if dep.hasPrefix("@rpath/") { return false }
            if dep.hasPrefix("@loader_path/") && !dep.contains("/opt/") { return false }
        }
        return dep.hasPrefix("/opt/homebrew/") || dep.hasPrefix("@@HOMEBREW_") || dep.contains("/opt/")
    }

    private func otoolDependencies(_ file: String) -> [String] {
        let r = Shell.run("/usr/bin/otool", ["-L", file])
        guard r.ok else { return [] }
        return r.stdout.split(separator: "\n").dropFirst().map {
            $0.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        }.filter { !$0.isEmpty }
    }

    private func dylibID(_ file: String) -> String {
        let r = Shell.run("/usr/bin/otool", ["-D", file])
        let lines = r.stdout.split(separator: "\n")
        guard lines.count >= 2 else { return "" }
        return lines[1].trimmingCharacters(in: .whitespaces)
    }

    /// Mach-O podle magického čísla (bez volání `file` na každý soubor).
    func isMachO(_ path: String) -> Bool {
        guard let fh = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? fh.close() }
        guard let data = try? fh.read(upToCount: 4), data.count == 4 else { return false }
        let magic = data.withUnsafeBytes { $0.load(as: UInt32.self) }
        // MH_MAGIC_64 (0xfeedfacf) a FAT_MAGIC (0xcafebabe) v hostitelském pořadí bajtů
        return magic == 0xfeedfacf || magic == 0xcffaedfe || magic == 0xcafebabe || magic == 0xbebafeca
    }

    // MARK: - prořezání nepoužitých knihoven (uzavření závislostí)

    /// Nechá v `<strom>/lib` jen knihovny dosažitelné z binárek a sdílených
    /// modulů stromu (extensiony PHP, pluginy MariaDB) — zbytek smaže (§7 DECISIONS).
    func pruneUnusedLibraries(versionDir: String) {
        let fm = FileManager.default
        let treeLib = (versionDir as NSString).appendingPathComponent("lib")
        guard let libItems = try? fm.contentsOfDirectory(atPath: treeLib) else { return }
        let libFiles = libItems.filter { $0.contains(".dylib") }
            .map { (treeLib as NSString).appendingPathComponent($0) }
        let byName = Dictionary(uniqueKeysWithValues: libFiles.map { (($0 as NSString).lastPathComponent, $0) })

        // vstupní body: exe v bin/sbin + všechny .so/.dylib podstromy (kromě lib kořene)
        var seeds: [String] = []
        for sub in ["bin", "sbin"] {
            let dir = (versionDir as NSString).appendingPathComponent(sub)
            if let items = try? fm.contentsOfDirectory(atPath: dir) {
                seeds += items.map { (dir as NSString).appendingPathComponent($0) }
            }
        }
        if let enumerator = fm.enumerator(atPath: versionDir) {
            for case let item as String in enumerator {
                if item.hasSuffix(".so") {
                    seeds.append((versionDir as NSString).appendingPathComponent(item))
                }
            }
        }
        var needed: Set<String> = []
        var stack: [String] = seeds
        var visitedFiles: Set<String> = []
        while let file = stack.popLast() {
            if visitedFiles.contains(file) { continue }
            visitedFiles.insert(file)
            for dep in otoolDependencies(file) {
                // sledujeme basename bez ohledu na prefix (@rpath, @loader_path i absolutní
                // brew cesta) — ICU a další knihovny používají @loader_path na sourozence
                let base = (dep as NSString).lastPathComponent
                if !needed.contains(base), let libPath = byName[base] {
                    needed.insert(base)
                    stack.append(libPath)
                }
            }
        }
        FileHandle.standardError.write(Data(
            "LocalNest prune: \(versionDir) seeds=\(seeds.count) libs=\(libFiles.count) needed=\(needed.count)\n".utf8))
        // Pojistka: při podezřele prázdném uzavření nic nemaže (lepší větší strom než nefunkční).
        guard needed.count >= 3 || libFiles.count <= 3 else {
            FileHandle.standardError.write(Data("LocalNest prune: uzavření podezřele malé, prořezávání přeskočeno\n".utf8))
            return
        }
        for lib in libFiles where !needed.contains((lib as NSString).lastPathComponent) {
            try? fm.removeItem(atPath: lib)
        }
    }
}
