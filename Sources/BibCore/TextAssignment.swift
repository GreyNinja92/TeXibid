import Foundation

/// Turns text selected in "New Publication from Text" into a clean field value:
/// a selection is rarely exactly what the field needs ("pp. 97–111.", "Vol. 27",
/// "A. Vaswani, N. Shazeer, and N. Parmar").
public enum TextAssignment {

    /// The value to store when `selection` is assigned to `field`. People fields
    /// (author, editor) are appended to `existing` as further names.
    public static func value(_ selection: String, for field: String, existing: String? = nil, isPerson: Bool = false) -> String? {
        var s = collapse(selection)
        guard !s.isEmpty else { return nil }
        let f = field.lowercased()
        if isPerson || f == "author" || f == "editor" {
            let names = personNames(s)
            guard !names.isEmpty else { return nil }
            let joined = names.joined(separator: " and ")
            if let existing, !existing.trimmingCharacters(in: .whitespaces).isEmpty { return existing + " and " + joined }
            return joined
        }
        switch f {
        case "year":
            return firstMatch(#"\b(1[5-9]\d\d|20\d\d|21\d\d)\b"#, in: s) ?? s
        case "pages":
            s = s.replacingOccurrences(of: #"^(pp?\.?|pages?)\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            s = trimPunctuation(s)
            return s.replacingOccurrences(of: #"\s*[-–—]+\s*"#, with: "--", options: .regularExpression)
        case "volume":
            s = s.replacingOccurrences(of: #"^(vol(ume)?\.?)\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            return trimPunctuation(s)
        case "number":
            s = s.replacingOccurrences(of: #"^(no\.?|num(ber)?\.?|issue)\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            s = s.trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            return trimPunctuation(s)
        case "doi":
            return BibQuery.normalizedDOI(s).isEmpty ? nil
                : s.replacingOccurrences(of: #"^(doi:\s*|https?://(dx\.)?doi\.org/)"#, with: "", options: [.regularExpression, .caseInsensitive])
        case "url":
            return s.replacingOccurrences(of: " ", with: "")
        case "keywords":
            let words = s.components(separatedBy: CharacterSet(charactersIn: ",;")).map { trimPunctuation($0) }.filter { !$0.isEmpty }
            let joined = words.joined(separator: ", ")
            if let existing, !existing.isEmpty { return existing + ", " + joined }
            return joined
        case "abstract", "note", "annote":
            return s
        default:
            // Titles, journals, publishers…: no quotes or trailing punctuation.
            s = trimPunctuation(s).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'‘’«»"))
            return trimPunctuation(s)
        }
    }

    /// Splits a selected list of people into BibTeX names: "A and B", "A; B",
    /// "A, B, and C" (full names separated by commas) or a single "Last, First".
    public static func personNames(_ text: String) -> [String] {
        var s = collapse(text).replacingOccurrences(of: " & ", with: " and ")
        s = trimPunctuation(s)
        var parts: [String]
        if s.contains(";") {
            parts = s.components(separatedBy: ";")
        } else {
            let pieces = s.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            // Commas separate names only when every piece is a whole name ("Ada Lovelace, Alan Turing");
            // "Knuth, Donald E." is one name written last-first.
            let commaList = pieces.count > 1 && pieces.allSatisfy { p in
                let q = p.replacingOccurrences(of: #"^and\s+"#, with: "", options: .regularExpression)
                return q.split(separator: " ").count >= 2 || q.isEmpty
            }
            parts = commaList ? pieces : [s]
        }
        return parts.flatMap { $0.components(separatedBy: " and ") }
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^and\s+"#, with: "", options: .regularExpression) }
            .map(trimPunctuation)
            .filter { !$0.isEmpty }
    }

    static func collapse(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Drops trailing punctuation a selection tends to pick up, keeping initials ("Knuth, D. E.").
    static func trimPunctuation(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        while let last = t.last, ",;:".contains(last) || (last == "." && !t.hasSuffix(" .") && !endsWithInitial(t)) {
            t.removeLast()
            t = t.trimmingCharacters(in: .whitespaces)
        }
        return t
    }

    /// "Donald E." ends with an initial; "Programming." doesn't.
    static func endsWithInitial(_ t: String) -> Bool {
        guard t.hasSuffix("."), let lastWord = t.dropLast().split(separator: " ").last else { return false }
        return lastWord.count == 1 && lastWord.first?.isUppercase == true
    }

    static func firstMatch(_ pattern: String, in s: String) -> String? {
        s.range(of: pattern, options: .regularExpression).map { String(s[$0]) }
    }
}
