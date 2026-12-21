import Foundation

/// A parsed search query: space-separated terms are ANDed; `field:term` limits a
/// term to one field; `"quoted phrases"` stay together; a leading `-` negates.
public struct BibQuery: Sendable, Equatable {
    public struct Term: Sendable, Equatable {
        public var field: String?
        public var text: String
        public var negated: Bool
    }

    public var terms: [Term]

    /// Aliases for field scopes.
    static let fieldAliases: [String: String] = [
        "a": "author", "au": "author", "t": "title", "ti": "title", "y": "year",
        "k": "keywords", "kw": "keywords", "key": "citekey", "j": "journal", "type": "type",
    ]

    public init(_ query: String) {
        var terms: [Term] = []
        var tokens: [String] = []
        var cur = ""
        var inQuote = false
        for c in query {
            if c == "\"" { inQuote.toggle(); continue }
            if c.isWhitespace && !inQuote { if !cur.isEmpty { tokens.append(cur); cur = "" } } else { cur.append(c) }
        }
        if !cur.isEmpty { tokens.append(cur) }
        for var tok in tokens {
            var negated = false
            if tok.hasPrefix("-"), tok.count > 1 { negated = true; tok.removeFirst() }
            var field: String? = nil
            if let colon = tok.firstIndex(of: ":"), colon != tok.startIndex, tok.index(after: colon) != tok.endIndex {
                let f = tok[..<colon].lowercased()
                if f.allSatisfy({ $0.isLetter || $0 == "-" }) {
                    field = Self.fieldAliases[f] ?? f
                    tok = String(tok[tok.index(after: colon)...])
                }
            }
            terms.append(Term(field: field, text: BibQuery.normalize(tok), negated: negated))
        }
        self.terms = terms
    }

    public var isEmpty: Bool { terms.isEmpty }

    /// Lowercased, diacritic-insensitive form used on both sides of a match.
    public static func normalize(_ s: String) -> String {
        foldUnicode(TeX.toUnicode(s))
    }

    /// Lowercased DOI without resolver prefixes (no regex: this runs for every entry).
    public static func normalizedDOI(_ s: String) -> String {
        var d = s.trimmingCharacters(in: .whitespaces).lowercased()
        for p in ["https://doi.org/", "http://doi.org/", "https://dx.doi.org/", "http://dx.doi.org/", "doi:"] where d.hasPrefix(p) {
            d.removeFirst(p.count); break
        }
        return d
    }

    /// Letters and digits of a folded Unicode title, for duplicate matching.
    public static func titleKey(_ unicodeTitle: String) -> String {
        var v = String.UnicodeScalarView()
        for u in foldUnicode(unicodeTitle).unicodeScalars where u.properties.isAlphabetic || u.properties.numericType != nil { v.append(u) }
        return String(v)
    }

    /// Folds text that is already Unicode (no TeX). ASCII skips the (slow) Foundation folding.
    public static func foldUnicode(_ u: String) -> String {
        if u.utf8.allSatisfy({ $0 < 0x80 }) { return u.lowercased() }
        return u.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

/// Precomputed, normalised text of an entry for fast repeated searching.
public struct SearchableEntry: Sendable {
    public var all: String
    public var byField: [String: String]

    public init(_ entry: BibEntry, macros: MacroResolver = .standard) {
        var unicode: [String: String] = [:]
        for f in entry.fields where !BibSpecialFields.isManaged(f.name) {
            unicode[f.key] = TeX.toUnicode(f.value.expanded(with: macros))
        }
        self.init(citeKey: entry.citeKey, type: entry.normalizedType, unicodeFields: unicode)
    }

    /// Builds from field values already converted to Unicode (avoids converting twice).
    public init(citeKey: String, type: String, unicodeFields: [String: String]) {
        var byField: [String: String] = [:]
        byField.reserveCapacity(unicodeFields.count + 2)
        for (k, v) in unicodeFields where !BibSpecialFields.isManaged(k) { byField[k] = BibQuery.foldUnicode(v) }
        byField["citekey"] = BibQuery.foldUnicode(citeKey)
        byField["type"] = type
        self.byField = byField
        self.all = byField.values.joined(separator: " \u{1F} ")
    }

    public func matches(_ query: BibQuery) -> Bool {
        for term in query.terms {
            let haystack: String
            if let f = term.field {
                haystack = byField[f] ?? ""
            } else {
                haystack = all
            }
            let hit: Bool
            if term.text.isEmpty { hit = true }
            else if term.text.contains(where: { $0 == "*" || $0 == "?" }) { hit = Self.globContains(haystack, term.text) }
            else { hit = Self.fastContains(haystack, term.text) }
            if hit == term.negated { return false }
        }
        return true
    }

    /// Wildcard match anywhere in the haystack: `*` is any run of characters, `?` one character
    /// (BibDesk's "wildcard expression" search).
    static func globContains(_ hay: String, _ pattern: String) -> Bool {
        // Full match of "*pattern*" with the classic linear backtracking algorithm.
        let p = Array(("*" + pattern + "*").unicodeScalars), h = Array(hay.unicodeScalars)
        var hi = 0, pi = 0, star = -1, mark = 0
        while hi < h.count {
            if pi < p.count, p[pi] == "?" || p[pi] == h[hi] { hi += 1; pi += 1 }
            else if pi < p.count, p[pi] == "*" { star = pi; mark = hi; pi += 1 }
            else if star >= 0 { pi = star + 1; mark += 1; hi = mark }
            else { return false }
        }
        while pi < p.count, p[pi] == "*" { pi += 1 }
        return pi == p.count
    }

    /// Byte-level substring search. Both sides are folded the same way, so
    /// comparing UTF-8 bytes is exact and much faster than String.contains.
    static func fastContains(_ hay: String, _ needle: String) -> Bool {
        var h = hay, n = needle
        return h.withUTF8 { hb in
            n.withUTF8 { nb in
                guard nb.count <= hb.count else { return false }
                guard let first = nb.first else { return true }
                let last = hb.count - nb.count
                var i = 0
                while i <= last {
                    if hb[i] == first {
                        var j = 1
                        while j < nb.count && hb[i + j] == nb[j] { j += 1 }
                        if j == nb.count { return true }
                    }
                    i += 1
                }
                return false
            }
        }
    }
}

public enum DuplicateFinder {
    /// Groups entries that look like the same work: same DOI, or same normalised
    /// title and year. Returns groups of two or more entry ids.
    public static func findDuplicates(in entries: [BibEntry], macros: MacroResolver = .standard) -> [[UUID]] {
        var byKey: [String: [UUID]] = [:]
        for e in entries {
            var keys: [String] = []
            if let doi = e.string("doi", macros: macros).map(BibQuery.normalizedDOI), !doi.isEmpty { keys.append("doi:" + doi) }
            let title = BibQuery.titleKey(e.title(macros: macros))
            if title.count > 8 { keys.append("t:\(title):\(e.year(macros: macros))") }
            for k in keys { byKey[k, default: []].append(e.id) }
        }
        // Merge overlapping groups (an entry may match by DOI and by title) with union-find.
        let order = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.id, $0) })
        var parent = Array(entries.indices)
        func find(_ x: Int) -> Int {
            var r = x
            while parent[r] != r { parent[r] = parent[parent[r]]; r = parent[r] }
            return r
        }
        for ids in byKey.values where ids.count > 1 {
            let root = find(order[ids[0]]!)
            for id in ids.dropFirst() { let r = find(order[id]!); if r != root { parent[r] = root } }
        }
        var groups: [Int: [UUID]] = [:]
        for (i, e) in entries.enumerated() { groups[find(i), default: []].append(e.id) }
        return groups.values.filter { $0.count > 1 }.sorted { order[$0[0]]! < order[$1[0]]! }
    }
}
