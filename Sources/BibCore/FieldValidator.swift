import Foundation

/// Problems the editor shows beside a field, each with an automatic fix where
/// one is safe ("97-111" → "97--111", "https://doi.org/10.…" → "10.…").
public enum FieldValidator {

    public struct Issue: Equatable, Sendable {
        public var message: String
        /// The corrected value, when the fix is unambiguous.
        public var fix: String?
        public init(_ message: String, fix: String? = nil) { self.message = message; self.fix = fix }
    }

    /// The problem with `value` in `field`, if any. Values using macros are not checked.
    public static func issue(field: String, value: String) -> Issue? {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return nil }
        switch field.lowercased() {
        case "year":
            if v.range(of: #"^\d{4}$"#, options: .regularExpression) != nil { return nil }
            // biblatex-style ranges and approximate years are left alone.
            if v.range(of: #"^\d{4}(--?|/)\d{2,4}$"#, options: .regularExpression) != nil { return nil }
            let year = v.range(of: #"\b(1[5-9]|20|21)\d\d\b"#, options: .regularExpression).map { String(v[$0]) }
            return Issue("A year should be four digits.", fix: year)
        case "pages":
            if v.range(of: #"^\s*([A-Za-z]?\d+[A-Za-z]?)\s*[-–—]\s*([A-Za-z]?\d+[A-Za-z]?)\s*$"#, options: .regularExpression) != nil,
               !v.contains("--") || v.contains(" ") {
                let fixed = v.replacingOccurrences(of: #"\s*[-–—]+\s*"#, with: "--", options: .regularExpression)
                return fixed == v ? nil : Issue("Page ranges use a double hyphen.", fix: fixed)
            }
            if v.range(of: #"^(pp?\.|pages?)\s*"#, options: [.regularExpression, .caseInsensitive]) != nil {
                let stripped = v.replacingOccurrences(of: #"^(pp?\.|pages?)\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
                return Issue("“pp.” is added by the bibliography style.", fix: issue(field: "pages", value: stripped)?.fix ?? stripped)
            }
            return nil
        case "doi":
            let prefixes = #"^(doi:\s*|https?://(dx\.)?doi\.org/)"#
            if v.range(of: prefixes, options: [.regularExpression, .caseInsensitive]) != nil {
                return Issue("Store the DOI without its link prefix.",
                             fix: v.replacingOccurrences(of: prefixes, with: "", options: [.regularExpression, .caseInsensitive]))
            }
            if v.range(of: #"^10\.\d{4,9}/\S+$"#, options: .regularExpression) == nil { return Issue("This doesn’t look like a DOI (10.xxxx/…).") }
            return nil
        case "url":
            if v.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*:"#, options: .regularExpression) != nil { return v.contains(" ") ? Issue("URLs can’t contain spaces.", fix: v.replacingOccurrences(of: " ", with: "%20")) : nil }
            if v.range(of: #"^(www\.)?[a-z0-9-]+(\.[a-z0-9-]+)+(/\S*)?$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                return Issue("The link has no https://.", fix: "https://" + v)
            }
            return Issue("This doesn’t look like a web address.")
        case "isbn":
            let digits = v.uppercased().filter { $0.isNumber || $0 == "X" }
            if digits.count == 10 || digits.count == 13 { return isbnChecksumOK(digits) ? nil : Issue("The ISBN’s check digit is wrong.") }
            return Issue("An ISBN has 10 or 13 digits.")
        case "issn":
            let digits = v.uppercased().filter { $0.isNumber || $0 == "X" }
            guard digits.count == 8 else { return Issue("An ISSN has 8 digits, like 0010-4620.") }
            let formatted = digits.prefix(4) + "-" + digits.suffix(4)
            return v == formatted ? nil : Issue("ISSNs are written with a hyphen.", fix: String(formatted))
        case "month":
            if let n = Int(v), (1...12).contains(n) { return nil }
            let names = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
            if names.contains(v.lowercased()) { return nil }
            if let i = names.firstIndex(where: { v.lowercased().hasPrefix($0) }) { return Issue("Months are usually stored as a macro or a number.", fix: String(i + 1)) }
            return nil
        default:
            return nil
        }
    }

    static func isbnChecksumOK(_ d: String) -> Bool {
        let c = Array(d)
        if c.count == 10 {
            var sum = 0
            for (i, ch) in c.enumerated() {
                let v = ch == "X" ? 10 : Int(String(ch)) ?? -100
                if ch == "X" && i != 9 { return false }
                sum += v * (10 - i)
            }
            return sum % 11 == 0
        }
        guard !c.contains("X") else { return false }
        let sum = c.enumerated().reduce(0) { $0 + (Int(String($1.element)) ?? 0) * ($1.offset % 2 == 0 ? 1 : 3) }
        return sum % 10 == 0
    }

    /// Required fields of the entry's type that are empty. Author and editor
    /// stand in for each other, as in BibTeX's styles.
    public static func missingRequired(_ entry: BibEntry, inherited: BibEntry? = nil) -> [String] {
        guard let type = BibEntryType.named(entry.type) else { return [] }
        func has(_ f: String) -> Bool {
            !(entry.value(f)?.isEmpty ?? true) || !(inherited?.value(f)?.isEmpty ?? true)
        }
        return type.required.filter { f in
            if f == "author" || f == "editor" { return !has("author") && !has("editor") }
            return !has(f)
        }
    }
}

extension BibNameParser {
    /// The names in an author/editor field as written, split on top-level " and ".
    public static func splitNames(_ field: String) -> [String] { splitAnd(field) }
}
