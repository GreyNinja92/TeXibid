import Foundation

/// A person name split the way BibTeX does: First von Last, Jr.
public struct BibName: Hashable, Sendable {
    public var first: String
    public var von: String
    public var last: String
    public var jr: String
    /// True for the special name `others` (rendered as "et al.").
    public var isOthers: Bool

    public init(first: String = "", von: String = "", last: String, jr: String = "", isOthers: Bool = false) {
        self.first = first; self.von = von; self.last = last; self.jr = jr; self.isOthers = isOthers
    }

    /// "von Last" in Unicode.
    public var lastName: String {
        TeX.toUnicode([von, last].filter { !$0.isEmpty }.joined(separator: " "))
    }

    /// Last name without the von part, for cite keys (BibDesk's `%a`).
    public var plainLastName: String { TeX.toUnicode(last) }

    public var firstName: String { TeX.toUnicode(first) }

    /// Initials of the first name, e.g. "Donald Ervin" → "D. E.", "Jean-Paul" → "J.-P.".
    public var initials: String {
        firstName.split(separator: " ").map { word -> String in
            word.split(separator: "-").compactMap { $0.first.map { "\($0)." } }.joined(separator: "-")
        }.joined(separator: " ")
    }

    /// "Knuth, D. E."
    public var abbreviated: String {
        if isOthers { return "et al." }
        var s = lastName
        if !jr.isEmpty { s += ", " + TeX.toUnicode(jr) }
        if !first.isEmpty { s += ", " + initials }
        return s
    }

    /// "Donald E. Knuth"
    public var displayName: String {
        if isOthers { return "et al." }
        var s = [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ")
        if !jr.isEmpty { s += ", " + TeX.toUnicode(jr) }
        return s
    }

    /// "Knuth, Donald E."
    public var sortName: String {
        if isOthers { return "et al." }
        var s = lastName
        if !jr.isEmpty { s += ", " + TeX.toUnicode(jr) }
        if !first.isEmpty { s += ", " + firstName }
        return s
    }
}

public enum BibNameParser {

    /// Splits an author/editor field on top-level " and ".
    public static func parseList(_ field: String) -> [BibName] {
        splitAnd(field).compactMap(parseName)
    }

    static func splitAnd(_ s: String) -> [String] {
        let chars = Array(s)
        var result: [String] = []
        var depth = 0
        var start = 0
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "{" { depth += 1 } else if c == "}" { depth -= 1 }
            else if depth == 0, c.isWhitespace, i + 4 < chars.count,
                    chars[i + 1].lowercased() == "a", chars[i + 2].lowercased() == "n", chars[i + 3].lowercased() == "d",
                    chars[i + 4].isWhitespace {
                result.append(String(chars[start..<i]))
                i += 5
                start = i
                continue
            }
            i += 1
        }
        result.append(String(chars[start...]))
        return result.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Splits on top-level separators (whitespace/`~`, or commas).
    static func splitTopLevel(_ s: String, on isSep: (Character) -> Bool) -> [String] {
        var parts: [String] = []
        var cur = ""
        var depth = 0
        for c in s {
            if c == "{" { depth += 1 } else if c == "}" { depth -= 1 }
            if depth == 0 && isSep(c) { parts.append(cur); cur = "" } else { cur.append(c) }
        }
        parts.append(cur)
        return parts
    }

    static func words(_ s: String) -> [String] {
        splitTopLevel(s) { $0.isWhitespace || $0 == "~" }.filter { !$0.isEmpty }
    }

    /// BibTeX's rule: a word is "von" if its first letter at brace depth 0 is
    /// lowercase. A leading `{\cmd ...}` special character counts by its letter.
    static func isLowercaseWord(_ w: String) -> Bool {
        var depth = 0
        var chars = Array(w)[...]
        while let c = chars.first {
            if c == "{" {
                // Special character {\x...}: decide by the first letter after the command.
                if depth == 0, chars.dropFirst().first == "\\" {
                    let inner = chars.dropFirst(2)
                    let letter = inner.drop(while: { !$0.isLetter }).first
                    // Skip command name for accents like {\"o} vs {\ss}
                    let cmd = String(inner.prefix(while: { $0.isLetter }))
                    if cmd.count > 0, let next = inner.dropFirst(cmd.count).first(where: { $0.isLetter }), TeX.accents[cmd] != nil {
                        return next.isLowercase
                    }
                    if let l = letter { return l.isLowercase }
                    return false
                }
                depth += 1
            } else if c == "}" {
                depth -= 1
            } else if c.isLetter {
                if depth == 0 { return c.isLowercase }
            }
            chars = chars.dropFirst()
        }
        return false
    }

    public static func parseName(_ raw: String) -> BibName? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if s.lowercased() == "others" { return BibName(last: "others", isOthers: true) }

        let commaParts = splitTopLevel(s) { $0 == "," }.map { $0.trimmingCharacters(in: .whitespaces) }
        switch commaParts.count {
        case 1:
            // First von Last
            let w = words(commaParts[0])
            guard !w.isEmpty else { return nil }
            if w.count == 1 { return BibName(last: w[0]) }
            // von starts at the first lowercase word (not the last word)
            let body = w.dropLast()
            if let vonStart = body.firstIndex(where: isLowercaseWord) {
                // von ends at the last lowercase word before the final word
                let vonEnd = body.lastIndex(where: isLowercaseWord)!
                let first = w[..<vonStart].joined(separator: " ")
                let von = w[vonStart...vonEnd].joined(separator: " ")
                let last = w[(vonEnd + 1)...].joined(separator: " ")
                return BibName(first: first, von: von, last: last)
            }
            return BibName(first: w.dropLast().joined(separator: " "), last: w.last!)
        default:
            // von Last, [Jr,] First
            let vonLast = words(commaParts[0])
            let first = commaParts.last!
            let jr = commaParts.count >= 3 ? commaParts[1] : ""
            guard !vonLast.isEmpty else { return BibName(first: first, last: "", jr: jr) }
            var vonEnd: Int? = nil
            for (idx, word) in vonLast.dropLast().enumerated() where isLowercaseWord(word) { vonEnd = idx }
            if let vonEnd {
                return BibName(first: first,
                               von: vonLast[...vonEnd].joined(separator: " "),
                               last: vonLast[(vonEnd + 1)...].joined(separator: " "),
                               jr: jr)
            }
            return BibName(first: first, last: vonLast.joined(separator: " "), jr: jr)
        }
    }
}

extension BibEntry {
    public func names(_ field: String, macros: MacroResolver = .standard) -> [BibName] {
        guard let s = string(field, macros: macros) else { return [] }
        return BibNameParser.parseList(s)
    }

    /// Authors, falling back to editors.
    public func people(macros: MacroResolver = .standard) -> [BibName] {
        let a = names("author", macros: macros)
        return a.isEmpty ? names("editor", macros: macros) : a
    }
}
