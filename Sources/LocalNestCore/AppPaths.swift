import Foundation

/// Cesty v Application Support (§5 zadání). Runtime binárky nikdy nejsou v repozitáři.
public struct AppPaths {
    public let base: String

    public init(base: String? = nil) {
        if let base {
            self.base = base
        } else if let env = ProcessInfo.processInfo.environment["LOCALNEST_HOME"], !env.isEmpty {
            self.base = env
        } else if let env = ProcessInfo.processInfo.environment["LOCALDEV_HOME"], !env.isEmpty {
            // zpětná kompatibility: staré otevřené terminály/agentí prostředí
            self.base = env
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let standardBase = (home as NSString).appendingPathComponent("Library/Application Support/LocalNest")
            // Uživatelské umístění dat z GUI nastavení (volba jen složkou, §10.7).
            // Klíč v UserDefaults čte i ViewModel — musí zůstat stejný.
            if let custom = UserDefaults.standard.string(forKey: "LocalNestDataLocation"),
               !custom.isEmpty, custom != standardBase {
                self.base = custom
                if FileManager.default.fileExists(atPath: standardBase) {
                    Self.moveDataDirectory(from: standardBase, to: custom, reason: "změna umístění dat v nastavení")
                } else {
                    Self.migrateLegacyDataIfNeeded(newBase: custom)
                }
            } else {
                self.base = standardBase
                Self.migrateLegacyDataIfNeeded(newBase: standardBase)
            }
        }
    }

    /// Jednorázová řízená migrace dat z éry LocalDev (PREJMENOVANI §2):
    /// existuje-li stará datová složka a nová ještě ne, přesune se atomicky
    /// (stejný disk, bez kopírování a bez ztráty runtime/DB/registru).
    /// Když nová složka už existuje, nic se neděje (stará zůstává nedotčená).
    static func migrateLegacyDataIfNeeded(newBase: String) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let oldBase = (home as NSString).appendingPathComponent("Library/Application Support/LocalDev")
        moveDataDirectory(from: oldBase, to: newBase, reason: "migrace LocalDev → LocalNest")
    }

    static func moveDataDirectory(from oldBase: String, to newBase: String, reason: String) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: oldBase), !fm.fileExists(atPath: newBase) else { return }
        do {
            try fm.createDirectory(atPath: (newBase as NSString).deletingLastPathComponent,
                                   withIntermediateDirectories: true)
            try fm.moveItem(atPath: oldBase, toPath: newBase)
            let stamp = ISO8601DateFormatter().string(from: Date())
            let message = "[\(stamp)] \(reason): přesunuto \(oldBase) → \(newBase)\n"
            let logPath = (newBase as NSString).appendingPathComponent("migration.log")
            if let existing = try? String(contentsOfFile: logPath, encoding: .utf8) {
                try? (existing + message).write(toFile: logPath, atomically: true, encoding: .utf8)
            } else {
                try? message.write(toFile: logPath, atomically: true, encoding: .utf8)
            }
            FileHandle.standardError.write(Data(message.utf8))
        } catch {
            FileHandle.standardError.write(Data(
                "LocalNest: přesun dat se nepodařilo provést (\(error)). Stará data zůstala na místě \(oldBase).\n".utf8))
        }
    }

    public static var live: AppPaths { AppPaths() }

    public var runtimes: String { join("runtimes") }
    public var depsLib: String { join("runtimes/.deps-lib") }   // dočasné úložiště stažených knihoven závislostí
    public var downloadTmp: String { join("runtimes/.download-tmp") }
    public var run: String { join("run") }
    public var logs: String { join("logs") }
    public var mariadbData: String { join("mariadb-data/default-11.4") }
    public var certs: String { join("certs") }
    public var shimsDir: String { join("bin") }          // php/composer shimy pro PATH agentů (§10.3)
    public var toolsDir: String { join("runtimes/tools") }
    public var composerPhar: String { (toolsDir as NSString).appendingPathComponent("composer.phar") }
    public var projectsFile: String { join("projects.json") }
    public var secretsFile: String { join("secrets.json") }
    public var settingsFile: String { join("settings.json") }

    public func nginxBinary(manifest: ManifestFile) throws -> String {
        try runtimeBinary(kind: "nginx", manifest: manifest)
    }
    public func phpBinary(version: PhpVersion, manifest: ManifestFile) throws -> String {
        try runtimeBinary(kind: "php", phpVersion: version, manifest: manifest)
    }
    public func phpFpmBinary(version: PhpVersion, manifest: ManifestFile) throws -> String {
        let dir = try runtimeDir(kind: "php", phpVersion: version, manifest: manifest)
        return (dir as NSString).appendingPathComponent("sbin/php-fpm")
    }
    public func mariadbBinary(name: String, manifest: ManifestFile) throws -> String {
        let dir = try runtimeDir(kind: "mariadb", manifest: manifest)
        return (dir as NSString).appendingPathComponent("bin/\(name)")
    }

    /// Strom nainstalovaného runtime: runtimes/<kind>/<verze>/<plná verze>/…
    public func runtimeDir(kind: String, phpVersion: PhpVersion? = nil, manifest: ManifestFile) throws -> String {
        let bottle = try manifest.bottle(kind: kind, phpVersion: phpVersion)
        let root = join("runtimes/\(kind)/\(bottle.versionKey)")
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: root), items.count == 1 else {
            throw LocalNestError.runtimeNotInstalled("\(kind) \(bottle.version) není nainstalovaný (spusťte start)")
        }
        return (root as NSString).appendingPathComponent(items[0])
    }

    public func runtimeBinary(kind: String, phpVersion: PhpVersion? = nil, manifest: ManifestFile) throws -> String {
        let dir = try runtimeDir(kind: kind, phpVersion: phpVersion, manifest: manifest)
        let binDir = (dir as NSString).appendingPathComponent("bin")
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: binDir) else {
            throw LocalNestError.runtimeNotInstalled("\(kind): chybí složka bin")
        }
        // hlavní binárka se jmenuje jako druh (nginx/php/mariadbd leží v libexec u mariadb) — řeší volající podle kind
        let preferred = kind == "mariadb" ? "mariadbd" : kind
        if items.contains(preferred) {
            return (binDir as NSString).appendingPathComponent(preferred)
        }
        throw LocalNestError.runtimeNotInstalled("\(kind): binárka \(preferred) nenalezena")
    }

    public func ensureDirectories() throws {
        for dir in [base, runtimes, depsLib, downloadTmp, run, logs, certs,
                    join("mariadb-data"), join("run/sites"), join("run/client_body"),
                    join("run/proxy"), join("run/fastcgi"), join("run/uwsgi"), join("run/scgi")] {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
    }

    func join(_ sub: String) -> String { (base as NSString).appendingPathComponent(sub) }
}

public enum LocalNestError: Error, CustomStringConvertible {
    case runtimeNotInstalled(String)
    case manifestNotFound
    case checksumMismatch(String)
    case commandFailed(String)
    case portUnavailable(String)
    case serviceFailed(String)

    public var description: String {
        switch self {
        case .runtimeNotInstalled(let s), .checksumMismatch(let s), .commandFailed(let s),
             .portUnavailable(let s), .serviceFailed(let s):
            return s
        case .manifestNotFound:
            return "Chybí manifest runtime lahví (Scripts/manifest.json)"
        }
    }
}
