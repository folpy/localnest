import Foundation

/// Výsledek skenu jedné složky (před registrací do centrálního registru).
public struct DiscoveredProject: Equatable {
    public var path: String
    public var folderName: String
    public var framework: FrameworkType
    public var docroot: String
}

/// Objevování projektů v kořenových složkách (§10.2): hloubka 1, projekt = složka
/// s alespoň jedním markerem. Složky bez markeru (zálohy, archivy) nejsou weby.
public enum ProjectDiscovery {

    public static func isWebFolder(_ path: String) -> Bool {
        let fm = FileManager.default
        let markers = ["index.php", "wp-config.php", "composer.json", "config/autoload.php", "artisan"]
        return markers.contains { fm.fileExists(atPath: (path as NSString).appendingPathComponent($0)) }
    }

    /// Detekce frameworku v pořadí PS → WordPress → Laravel → generic (§10.2).
    public static func detectFramework(path: String) -> FrameworkType {
        let fm = FileManager.default
        func has(_ rel: String) -> Bool {
            fm.fileExists(atPath: (path as NSString).appendingPathComponent(rel))
        }
        if has("config/autoload.php") || has("controllers") || has("app/AppKernel.php") {
            return .prestashop
        }
        if has("wp-config.php") || has("wp-includes") {
            return .wordpress
        }
        if has("artisan") && has("public/index.php") {
            return .laravel
        }
        return .generic
    }

    /// Docroot: `public/` jen když obsahuje index.php (Laravel), jinak kořen (§10.2).
    public static func detectDocroot(path: String) -> String {
        let pub = (path as NSString).appendingPathComponent("public/index.php")
        return FileManager.default.fileExists(atPath: pub) ? "public" : "."
    }

    /// Sken kořenů: přímé děti každého kořene. Vrací jen webové složky;
    /// počet ne-webových složek vrací zvlášť pro přehled v logu (nikdy se neregistrují jako weby).
    public static func scan(roots: [String]) -> (projects: [DiscoveredProject], nonWebCount: Int) {
        let fm = FileManager.default
        var projects: [DiscoveredProject] = []
        var nonWeb = 0
        for root in roots {
            guard let names = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for name in names.sorted() {
                let full = ((root as NSString).appendingPathComponent(name) as NSString).standardizingPath
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue else { continue }
                if isWebFolder(full) {
                    projects.append(DiscoveredProject(
                        path: full, folderName: name,
                        framework: detectFramework(path: full),
                        docroot: detectDocroot(path: full)))
                } else {
                    nonWeb += 1
                }
            }
        }
        return (projects, nonWeb)
    }
}
