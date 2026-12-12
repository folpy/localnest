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
    public func ensureInstalled(phpVersions: [PhpVersion], progress: Progress) throws {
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

        // 1) stáhnout všechny lahve závislostí a rozbalit jejich knihovny do poolu
        let depLibs = try downloadDependencyLibraries(osMajor: osMajor, progress: progress)

        // 2) jen chybějící hlavní stromy
        for item in missing {
            try ensureMainTree(kind: item.kind, phpVersion: item.version,
                               osMajor: osMajor, depLibs: depLibs, progress: progress)
        }

        // pool knihoven po úspěšné instalaci uklidit — stromy mají vlastní kopie
        // a při příští potřebě se závislosti stáhnou znovu podle manifestu
        if let items = try? FileManager.default.contentsOfDirectory(atPath: paths.depsLib) {
            for name in items {
                try? FileManager.default.removeItem(atPath: (paths.depsLib as NSString).appendingPathComponent(name))
            }
        }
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
        let result = Shell.run("/usr/bin/curl", ["-fsSL", "--max-time", "30", url])
        guard result.ok,
              let data = result.stdout.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = json["token"] as? String else {
            throw LocalDevError.commandFailed("Nepodařilo se získat token pro stažení z GHCR")
        }
        tokenCache[scope] = token
        return token
    }

    private func downloadBottle(_ entry: ManifestFile.BottleEntry, tag: String, progress: Progress) throws -> String {
        guard let bottleTag = entry.bottles[tag] else {
            throw LocalDevError.commandFailed("\(entry.id): pro toto macOS není lahev (tag \(tag))")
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
            throw LocalDevError.commandFailed("Stažení \(entry.id) selhalo: \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        // kontrola SHA256 proti manifestu (před jakýmkoli rozbalením)
        let data = try Data(contentsOf: URL(fileURLWithPath: dest))
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == bottleTag.sha256 else {
            try? FileManager.default.removeItem(atPath: dest)
            throw LocalDevError.checksumMismatch("\(entry.id): SHA256 nesouhlasí s manifestem")
        }
        return dest
    }

    /// Rozbalí lahev do cíle a vrátí cestu ke kořenu `<formula>/<verze>`.
    private func extractBottle(tarPath: String, into destDir: String) throws -> String {
        try FileManager.default.createDirectory(atPath: destDir, withIntermediateDirectories: true)
        let result = Shell.run("/usr/bin/tar", ["-xzf", tarPath, "-C", destDir])
        guard result.ok else {
            throw LocalDevError.commandFailed("Rozbalení lahve selhalo: \(result.stderr)")
        }
        let items = try FileManager.default.contentsOfDirectory(atPath: destDir)
        guard items.count == 1 else {
            throw LocalDevError.commandFailed("Neočekávaná struktura lahve \(tarPath)")
        }
        // lahev má strukturu <formula>/<verze>/… — sestoupit až do verze
        var root = (destDir as NSString).appendingPathComponent(items[0])
        if let inner = try? FileManager.default.contentsOfDirectory(atPath: root), inner.count == 1 {
            root = (root as NSString).appendingPathComponent(inner[0])
        }
        guard (try? FileManager.default.contentsOfDirectory(atPath: root)) != nil else {
            throw LocalDevError.commandFailed("Neočekávaná struktura lahve \(tarPath)")
        }
        return root
    }

    // MARK: - závislosti

    /// Stáhne lahve závislostí, zkopíruje jejich `lib/*.dylib` (skutečné soubory)
    /// do poolu `runtimes/.deps-lib` a vrátí seznam názvů knihoven.
    private func downloadDependencyLibraries(osMajor: Int, progress: Progress) throws -> Set<String> {
        let tag = ManifestFile.bottleTag(forOSMajor: osMajor)
        let fm = FileManager.default
        var libs: Set<String> = []
        for entry in manifest.dependencies {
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
                                depLibs: Set<String>, progress: Progress) throws {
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

        // strom přesunout atomicky na místo (staging -> runtime), pak přebalení na místě
        try FileManager.default.createDirectory(atPath: targetRoot, withIntermediateDirectories: true)
        let stagedVersionDir = (targetRoot as NSString).appendingPathComponent(entry.version)
        try FileManager.default.copyItem(atPath: extracted, toPath: stagedVersionDir)
        try? FileManager.default.removeItem(atPath: stagingRoot)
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
            throw LocalDevError.commandFailed(
                "\(entry.id) \(entry.version) po instalaci neprošel smoke testem (binárka nejde spustit)")
        }
        progress("Hotovo: \(entry.id) \(entry.version)")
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
                if (isBrewDependency(dep) || loaderLocal) && available.contains(base) {
                    Shell.run("/usr/bin/install_name_tool", ["-change", dep, "@rpath/" + base, file])
                    changed = true
                }
            }
            if (file as NSString).pathExtension == "dylib" {
                let id = dylibID(file)
                if isBrewDependency(id) {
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
            "LocalDev prune: \(versionDir) seeds=\(seeds.count) libs=\(libFiles.count) needed=\(needed.count)\n".utf8))
        // Pojistka: při podezřele prázdném uzavření nic nemaže (lepší větší strom než nefunkční).
        guard needed.count >= 3 || libFiles.count <= 3 else {
            FileHandle.standardError.write(Data("LocalDev prune: uzavření podezřele malé, prořezávání přeskočeno\n".utf8))
            return
        }
        for lib in libFiles where !needed.contains((lib as NSString).lastPathComponent) {
            try? fm.removeItem(atPath: lib)
        }
    }
}
