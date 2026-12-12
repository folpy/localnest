import Foundation

/// Doporučení PHP verze projektu (§9 Fáze 2 bod 5). Detekce je vždy jen NABÍDKA —
/// uživatel/agent ji vidí s důvodem a volí ve selectu/CLI, aplikace ji sama nenastaví.
public enum VersionAdvisor {

    public struct Suggestion: Equatable {
        public var version: PhpVersion?
        public var reason: String
    }

    public static func suggest(path: String) -> Suggestion {
        // 1) PrestaShop s konkrétní verzí v src/Core/Version.php (nejpřesnější zdroj)
        if let ps = prestashopVersion(path: path) {
            return ps
        }
        // 2) composer.json require.php
        if let fromComposer = suggestFromComposer(path: path) {
            return fromComposer
        }
        // 3) starý PrestaShop bez Version.php (jen hlavičky/generace)
        if isPrestashop(path: path) {
            return Suggestion(version: .v56, reason: "PrestaShop 1.6 (detekováno ze struktury) → PHP 5.6")
        }
        // 4) WordPress podle verze jádra
        if let wp = wordpressVersion(path: path) {
            return wp
        }
        return Suggestion(version: nil, reason: "Verzi nelze odvodit — vyberte ze seznamu")
    }

    // MARK: - PrestaShop

    static func isPrestashop(path: String) -> Bool {
        let fm = FileManager.default
        func has(_ rel: String) -> Bool { fm.fileExists(atPath: (path as NSString).appendingPathComponent(rel)) }
        return has("config/autoload.php") || has("app/AppKernel.php") || has("src/Core/Version.php")
    }

    static func prestashopVersion(path: String) -> Suggestion? {
        let file = (path as NSString).appendingPathComponent("src/Core/Version.php")
        guard let text = try? String(contentsOfFile: file, encoding: .utf8),
              let match = text.range(of: "const VERSION = '([0-9.]+)'", options: .regularExpression) else {
            return nil
        }
        let version = String(text[match]).components(separatedBy: "'")[1]
        let parts = version.split(separator: ".").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        let major = parts[0], minor = parts[1]
        let (php, note): (PhpVersion, String) = switch (major, minor) {
        case (1, _) where minor <= 6: (.v56, "PrestaShop 1.6")
        case (1, _): (.v74, "PrestaShop 1.7")
        case (8, 0...1): (.v74, "PrestaShop 8.\(minor)")
        case (8, _): (.v82, "PrestaShop 8.\(minor)")
        default: (.v83, "PrestaShop \(version)")
        }
        return Suggestion(version: php, reason: "\(note) (\(version)) → PHP \(php.rawValue)")
    }

    // MARK: - WordPress

    static func wordpressVersion(path: String) -> Suggestion? {
        let file = (path as NSString).appendingPathComponent("wp-includes/version.php")
        guard let text = try? String(contentsOfFile: file, encoding: .utf8),
              let match = text.range(of: "\\$wp_version = '([0-9.]+)'", options: .regularExpression) else {
            return nil
        }
        let version = String(text[match]).components(separatedBy: "'")[1]
        let parts = version.split(separator: ".").compactMap { Int($0) }
        guard let major = parts.first else { return nil }
        let php: PhpVersion = major < 6 ? .v74 : .v83
        return Suggestion(version: php, reason: "WordPress \(version) → PHP \(php.rawValue) (odhad, ověřte)")
    }

    // MARK: - composer.json

    static func suggestFromComposer(path: String) -> Suggestion? {
        let file = (path as NSString).appendingPathComponent("composer.json")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let require = json["require"] as? [String: Any],
              let constraint = require["php"] as? String,
              let version = versionFromConstraint(constraint) else {
            return nil
        }
        return Suggestion(version: version, reason: "composer.json požaduje php \(constraint) → PHP \(version.rawValue)")
    }

    /// Vyhodnotí composer constraint (^, ~, >=, >, <=, <, =, .* , ||) a vrátí
    /// nejvyšší podporovanou verzi, která mu vyhovuje. Nerozpoznatelné → nil.
    public static func versionFromConstraint(_ constraint: String) -> PhpVersion? {
        let normalized = constraint.trimmingCharacters(in: .whitespaces)
        guard !normalized.isEmpty else { return nil }
        // || = alternativy; stačí, když vyhoví kterákoli větev
        let branches = normalized.components(separatedBy: "||")
        for branch in branches {
            let terms = branch.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let candidates = PhpVersion.allCases.filter { version in
                terms.allSatisfy { termSatisfied(term: $0, version: version) }
            }
            if let best = candidates.max() { return best }
        }
        return nil
    }

    private static func termSatisfied(term rawTerm: String, version: PhpVersion) -> Bool {
        var term = rawTerm.trimmingCharacters(in: .whitespaces)
        if term.isEmpty { return true }
        // mezery uvnitř termu = AND (composer dovoluje ">=7.2 <8.0")
        let subterms = term.split(separator: " ").map(String.init)
        if subterms.count > 1 { return subterms.allSatisfy { termSatisfied(term: $0, version: version) } }

        func versionTuple(_ v: String) -> (Int, Int, Int)? {
            let clean = v.trimmingCharacters(in: CharacterSet(charactersIn: "^~=<> "))
            let parts = clean.split(separator: ".").map { Int($0) }
            guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
            let nums = parts.compactMap { $0 }
            return (nums[0], nums.count > 1 ? nums[1] : 0, nums.count > 2 ? nums[2] : 0)
        }
        guard let current = versionTuple(version.rawValue) else { return false }

        if term.hasPrefix("^") {
            guard let base = versionTuple(String(term.dropFirst())) else { return false }
            let upper = (base.0 + 1, 0, 0) // ^8.3 → <9.0.0; ^0.x → <0.(x+1).0 zjednodušene <1.0.0 stačí pro naše verze
            return current >= base && current < upper
        }
        if term.hasPrefix("~") {
            guard let base = versionTuple(String(term.dropFirst())) else { return false }
            return current >= base && current < (base.0, base.1 + 1, 0)
        }
        if term.hasSuffix(".*") || term.hasSuffix(".x") {
            let prefix = String(term.dropLast(2))
            let wanted = prefix.split(separator: ".").compactMap { Int($0) }
            let mine = [current.0, current.1, current.2]
            return zip(wanted, mine).allSatisfy { $0.0 == $0.1 }
        }
        for op in [">=", "<=", "!=", ">", "<", "="] where term.hasPrefix(op) {
            guard let base = versionTuple(String(term.dropFirst(op.count))) else { return false }
            switch op {
            case ">=": return current >= base
            case "<=": return current <= base
            case "!=": return current != base
            case ">": return current > base
            case "<": return current < base
            default: return current == base
            }
        }
        // holé "8.3" = přesně tato minor řada
        guard let base = versionTuple(term) else { return false }
        let partsCount = term.split(separator: ".").count
        return partsCount >= 2 ? (current.0 == base.0 && current.1 == base.1) : current == base
    }
}

extension VersionAdvisor.Suggestion: Codable {}
