import Foundation

/// The text a Services menu item receives, read the way BibDesk's services do:
/// plain text matches titles; `author=knuth & year=1984` (or `:` instead of `=`)
/// matches each field, and a publication must match every condition. The keys
/// `key`, `citekey`, `cite key` and `cite-key` mean the cite key, `type` /
/// `bibtex type` / `pub type` the entry type, and `all fields` / `any` any field.
public struct ServiceQuery: Sendable, Equatable {
    public enum Target: Sendable, Equatable {
        case citeKey, type, anyField
        case field(String)
    }

    public struct Condition: Sendable, Equatable {
        public var target: Target
        public var value: String
    }

    public var conditions: [Condition]

    public init(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains(where: { $0 == ":" || $0 == "=" }) else {
            conditions = t.isEmpty ? [] : [Condition(target: .field("title"), value: t)]
            return
        }
        var out: [Condition] = []
        for part in t.split(separator: "&") {
            guard let sep = part.firstIndex(where: { $0 == ":" || $0 == "=" }) else { continue }
            let key = part[..<sep].trimmingCharacters(in: .whitespaces).lowercased()
            let value = part[part.index(after: sep)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !value.isEmpty else { continue }
            switch key {
            case "key", "citekey", "cite key", "cite-key": out.append(Condition(target: .citeKey, value: value))
            case "type", "bibtex type", "pub type": out.append(Condition(target: .type, value: value))
            case "all fields", "any", "any field": out.append(Condition(target: .anyField, value: value))
            default: out.append(Condition(target: .field(key), value: value))
            }
        }
        conditions = out
    }

    /// A cite-key lookup (BibDesk's Complete Cite Key / Show Reference With Cite Key).
    public static func citeKey(_ text: String) -> ServiceQuery {
        var q = ServiceQuery("")
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        q.conditions = t.isEmpty ? [] : [Condition(target: .citeKey, value: t)]
        return q
    }

    public var isEmpty: Bool { conditions.isEmpty }

    /// Case- and accent-insensitive substring matching on the Unicode text of each field.
    public func matches(_ e: BibEntry, macros: MacroResolver = .standard) -> Bool {
        guard !conditions.isEmpty else { return false }
        return conditions.allSatisfy { c in
            let needle = BibQuery.normalize(c.value)
            func has(_ s: String?) -> Bool { s.map { BibQuery.normalize($0).contains(needle) } ?? false }
            switch c.target {
            case .citeKey: return has(e.citeKey)
            case .type: return has(e.type)
            case .anyField: return has(e.citeKey) || e.fields.contains { has($0.value.expanded(with: macros)) }
            case .field(let f):
                if f == "author" || f == "authors" { return has(e.string("author", macros: macros)) || has(e.string("editor", macros: macros)) }
                return has(e.string(f, macros: macros))
            }
        }
    }

    /// Matching publications, exact cite-key matches first, then in library order.
    public func publications(in entries: [BibEntry], macros: MacroResolver = .standard) -> [BibEntry] {
        let found = entries.filter { matches($0, macros: macros) }
        guard conditions.count == 1, conditions[0].target == .citeKey else { return found }
        let key = conditions[0].value.lowercased()
        return found.filter { $0.citeKey.lowercased() == key } + found.filter { $0.citeKey.lowercased() != key }
    }
}
