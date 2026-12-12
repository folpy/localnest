import Foundation

// Základní datové typy jádra. Všechny nastavitelné hodnoty jsou uzavřené množiny
// (enumy), aby je GUI mohlo nabízet jen výběrem ze seznamů (zadání §10.7).

/// Podporovaná verze PHP (zadání §6/4, support matrix v DECISIONS.md Fáze 0).
public enum PhpVersion: String, Codable, CaseIterable, Comparable {
    case v56 = "5.6"
    case v70 = "7.0"
    case v71 = "7.1"
    case v72 = "7.2"
    case v73 = "7.3"
    case v74 = "7.4"
    case v80 = "8.0"
    case v81 = "8.1"
    case v82 = "8.2"
    case v83 = "8.3"
    case v84 = "8.4"
    case v85 = "8.5"
    case v86 = "8.6"

    public var label: String { rawValue }

    /// Staré EOL verze nesou v UI štítek „jen lokálně“ (zadání §14).
    public var isLegacy: Bool {
        switch self {
        case .v56, .v70, .v71, .v72, .v73, .v74, .v80, .v81: return true
        default: return false
        }
    }

    public static func < (lhs: PhpVersion, rhs: PhpVersion) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

/// Framework projektu — detekuje aplikace, volí uživatel v GUI pickerem (§10.2, §10.7).
public enum FrameworkType: String, Codable, CaseIterable {
    case prestashop, wordpress, laravel, generic, unknown

    public var label: String {
        switch self {
        case .prestashop: return "PrestaShop"
        case .wordpress: return "WordPress"
        case .laravel: return "Laravel"
        case .generic: return "Obecný"
        case .unknown: return "Neznámý"
        }
    }
}

/// Režim poolu PHP-FPM pro danou verzi (segmentovaná volba v GUI, §10.5).
public enum FpmMode: String, Codable, CaseIterable {
    case ondemand, dynamic, statik = "static"

    public var label: String {
        switch self {
        case .ondemand: return "Na požádání"
        case .dynamic: return "Dynamický"
        case .statik: return "Statický"
        }
    }
}

/// Předvolba paměťového limitu PHP — v GUI dropdown, nikdy psané číslo (§10.7).
public enum MemoryPreset: String, Codable, CaseIterable {
    case m256 = "256M", m512 = "512M", g1 = "1G"
    public var label: String { rawValue }
}

/// Předvolba limitu nahrávání (upload/post) — dropdown v GUI (§10.7).
public enum UploadPreset: String, Codable, CaseIterable {
    case m64 = "64M", m256 = "256M", g1 = "1G"
    public var label: String { rawValue }
}

/// Předvolba časového limitu běhu skriptu — dropdown v GUI (§10.7).
public enum TimePreset: String, Codable, CaseIterable {
    case s60 = "60", s300 = "300", s900 = "900"
    public var label: String { "\(rawValue) s" }
    public var seconds: Int { Int(rawValue) ?? 300 }
}

/// Databázové přiřazení projektu. Heslo se v projektu nikdy neukládá (§8).
public struct DatabaseAssignment: Codable, Equatable {
    public var instance: String
    public var name: String
    public var user: String

    public init(instance: String, name: String, user: String) {
        self.instance = instance; self.name = name; self.user = user
    }
}

/// Registrace jednoho projektu v centrálním registru aplikace (§8).
public struct Project: Codable, Equatable, Identifiable {
    public var id: String            // slug z názvu složky
    public var path: String          // absolutní cesta ke složce projektu
    public var docroot: String       // "." nebo "public" relativně ke složce
    public var framework: FrameworkType
    public var phpVersion: PhpVersion
    public var host: String          // např. "bezvatriko.localnest"
    public var database: DatabaseAssignment
    public var httpsEnabled: Bool
    public var httpsRedirect: Bool

    public init(id: String, path: String, docroot: String, framework: FrameworkType,
                phpVersion: PhpVersion, host: String, database: DatabaseAssignment,
                httpsEnabled: Bool = false, httpsRedirect: Bool = true) {
        self.id = id; self.path = path; self.docroot = docroot
        self.framework = framework; self.phpVersion = phpVersion
        self.host = host; self.database = database
        self.httpsEnabled = httpsEnabled; self.httpsRedirect = httpsRedirect
    }

    /// Toleruje registr z předchozích fází (bez polí httpsEnabled/httpsRedirect).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        path = try c.decode(String.self, forKey: .path)
        docroot = try c.decode(String.self, forKey: .docroot)
        framework = try c.decode(FrameworkType.self, forKey: .framework)
        phpVersion = try c.decode(PhpVersion.self, forKey: .phpVersion)
        host = try c.decode(String.self, forKey: .host)
        database = try c.decode(DatabaseAssignment.self, forKey: .database)
        httpsEnabled = try c.decodeIfPresent(Bool.self, forKey: .httpsEnabled) ?? false
        httpsRedirect = try c.decodeIfPresent(Bool.self, forKey: .httpsRedirect) ?? true
    }

    public var docrootPath: String {
        docroot == "." ? path : (path as NSString).appendingPathComponent(docroot)
    }
}

public enum Slug {
    /// Normalizace názvu složky na slug [a-z0-9-] (§8) — bez diakritiky, malá písmena.
    public static func make(_ name: String) -> String {
        var s = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "cs_CZ"))
        s = s.lowercased()
        var out = ""
        var lastWasDash = true // zároveň ořezává úvodní pomlčky
        for ch in s {
            if (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") {
                out.append(ch); lastWasDash = false
            } else if !lastWasDash {
                out.append("-"); lastWasDash = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "projekt" : out
    }

    /// Jedinečný slug: při kolizi přidá příponu -2, -3, … (nikdy tiše nepřepisuje, §8).
    public static func unique(_ base: String, taken: Set<String>) -> String {
        if !taken.contains(base) { return base }
        var i = 2
        while taken.contains("\(base)-\(i)") { i += 1 }
        return "\(base)-\(i)"
    }
}
