import Foundation

/// Manifest stažitelných lahví (§7 DECISIONS): URL, SHA256 a GHCR token scope
/// pro každý bottle tag podle verze macOS. Generuje `Scripts/generate-manifest.py`.
public struct ManifestFile: Codable {
    public var manifestVersion: Int
    public var bottles: [BottleEntry]
    public var tools: [ToolEntry]?

    /// Pomocný nástroj (např. Composer phar) stahovaný mimo GHCR lahve.
    public struct ToolEntry: Codable, Equatable {
        public var id: String
        public var version: String
        public var url: String
        public var sha256: String
    }

    public struct BottleTag: Codable, Equatable {
        public var url: String
        public var sha256: String
        public var tokenScope: String
    }

    public struct BottleEntry: Codable, Equatable {
        public var id: String       // např. "php@8.3", "mariadb@11.4", "nginx", "openssl@4"
        public var kind: String     // "php" | "mariadb" | "nginx" | "dep"
        public var version: String  // např. "8.3.37"
        public var bottles: [String: BottleTag]
        public var sizeBytes: Int?
        /// Uzavření závislostí této lahve (jen hlavní stromy; pro dep záznamy nil).
        public var deps: [String]?

        /// Klíč složky runtime stromu: u verzí z názvu formule ("8.3"), jinak plná verze.
        /// Core `php` (8.6.0) používá major.minor ("8.6"), aby seděl na PhpVersion.
        public var versionKey: String {
            if let at = id.lastIndex(of: "@") {
                return String(id[id.index(after: at)...])
            }
            if kind == "php" {
                return version.components(separatedBy: ".").prefix(2).joined(separator: ".")
            }
            return version
        }

        public var phpVersion: PhpVersion? {
            guard kind == "php" else { return nil }
            return PhpVersion(rawValue: versionKey)
        }
    }

    public func bottle(id: String) -> BottleEntry? { bottles.first { $0.id == id } }

    public func bottle(kind: String, phpVersion: PhpVersion? = nil) throws -> BottleEntry {
        let matches = bottles.filter { entry in
            entry.kind == kind && (phpVersion == nil || entry.phpVersion == phpVersion)
        }
        guard let entry = matches.first else {
            throw LocalNestError.commandFailed("V manifestu chybí lahev pro \(kind) \(phpVersion?.rawValue ?? "")")
        }
        return entry
    }

    /// Hromadné závislosti (kind=dep) potřebné pro přebalování hlavních stromů.
    public var dependencies: [BottleEntry] { bottles.filter { $0.kind == "dep" } }

    /// Bottle tag pro danou major verzi macOS (27=Golden Gate, 26=Tahoe, 15=Sequoia, 14=Sonoma).
    public static func bottleTag(forOSMajor major: Int) -> String {
        switch major {
        case 27...: return "arm64_golden_gate"
        case 26: return "arm64_tahoe"
        case 15: return "arm64_sequoia"
        default: return "arm64_sonoma"
        }
    }

    /// Cesta k souboru manifestu podle stejných pravidel jako load() (pro build skript PHP 5.6).
    public static func locatePath() -> String? {
        for candidate in searchCandidates() {
            let path = (candidate as NSString).standardizingPath
            if FileManager.default.fileExists(atPath: path) { return path }
        }
        return nil
    }

    private static func searchCandidates() -> [String] {
        var candidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["LOCALNEST_MANIFEST"], !env.isEmpty {
            candidates.append(env)
        } else if let env = ProcessInfo.processInfo.environment["LOCALDEV_MANIFEST"], !env.isEmpty {
            candidates.append(env) // zpětná kompatibility se starým prostředím agentů
        }
        let exeDir = (ProcessInfo.processInfo.arguments.first.map {
            ($0 as NSString).deletingLastPathComponent.isEmpty ? "." : ($0 as NSString).deletingLastPathComponent
        }) ?? "."
        candidates.append((exeDir as NSString).appendingPathComponent("manifest.json"))
        candidates.append((exeDir as NSString).appendingPathComponent("../Resources/manifest.json"))
        candidates.append((exeDir as NSString).appendingPathComponent("../MacOS/../Resources/manifest.json"))
        if let bundlePath = Bundle.main.path(forResource: "manifest", ofType: "json") {
            candidates.append(bundlePath)
        }
        // vývoj: z exeDir (build/) projdi nahoru a hledej Scripts/manifest.json
        var dir = (exeDir as NSString).standardizingPath
        for _ in 0..<4 {
            candidates.append((dir as NSString).appendingPathComponent("Scripts/manifest.json"))
            dir = (dir as NSString).deletingLastPathComponent
            if dir.isEmpty || dir == "/" { break }
        }
        return candidates
    }

    /// Načtení manifestu z prvního nalezeného umístění (viz locatePath).
    public static func load() throws -> ManifestFile {
        guard let path = locatePath(),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let manifest = try? JSONDecoder().decode(ManifestFile.self, from: data) else {
            throw LocalNestError.manifestNotFound
        }
        return manifest
    }
}
