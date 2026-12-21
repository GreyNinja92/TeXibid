import Foundation

public struct BibWriterOptions: Sendable {
    public enum FieldNameCase: String, Sendable, CaseIterable {
        case preserve, lowercase, capitalized
    }

    /// Field name casing used for entries that are re-serialized.
    public var fieldNameCase: FieldNameCase = .preserve
    /// Indentation for fields of re-serialized entries.
    public var indent: String = "  "
    /// Align `=` signs within an entry.
    public var alignEquals: Bool = true
    /// Write unchanged entries exactly as they were read.
    public var preserveUnmodified: Bool = true
    /// BibDesk "Save Annote and Abstract at End of Item": long free-text fields go last.
    public var longFieldsLast: Bool = false
    /// Fields moved to the end when `longFieldsLast` is on (lowercased).
    public var longFields: [String] = ["annote", "abstract"]
    /// BibDesk "Save normalized names": person fields written as `von Last, Jr, First`.
    public var normalizeNames: Bool = false
    /// Person fields (lowercased) for `normalizeNames`.
    public var personFields: Set<String> = ["author", "editor"]
    /// BibDesk "Write template file when saving": text written at the top of the file,
    /// replacing an earlier `%`-comment header.
    public var header: String? = nil

    /// Options that change how entries are written, so every entry is re-serialized.
    var rewritesEntries: Bool { longFieldsLast || normalizeNames }

    public init() {}
}

public enum BibWriter {

    public static func write(_ library: BibLibrary, options: BibWriterOptions = .init()) -> String {
        var out = ""
        // Raw-ness of the previous block, or nil if it was free text.
        var previousHadRaw: Bool? = nil
        var blocks = library.blocks
        if let header = options.header {
            // Replace the old header: leading text made only of %-comment lines and blank lines.
            if case .text(let t)? = blocks.first, Self.isCommentHeader(t) { blocks.removeFirst() }
            var h = header
            if !h.isEmpty && !h.hasSuffix("\n") { h += "\n" }
            out += h
            if !h.isEmpty, let first = blocks.first, !(first.isText) { out += "\n" }
        }
        for block in blocks {
            if case .text(let t) = block {
                out += t
                previousHadRaw = nil
                continue
            }
            let hasRaw = options.preserveUnmodified && block.rawText != nil
            // Blocks that were adjacent in the original file stay adjacent; new or
            // edited blocks get a blank line between them.
            if let prev = previousHadRaw, !(prev && hasRaw) { out += "\n\n" }
            out += write(block, options: options)
            previousHadRaw = hasRaw
        }
        if !out.isEmpty && !out.hasSuffix("\n") { out += "\n" }
        return out
    }

    public static func write(_ block: BibBlock, options: BibWriterOptions = .init()) -> String {
        switch block {
        case .entry(let e):
            return write(e, options: options)
        case .string(let m, let raw):
            if options.preserveUnmodified, let raw { return raw }
            return "@string{\(m.name) = \(m.value.bibTeXExpression)}"
        case .preamble(let v, let raw):
            if options.preserveUnmodified, let raw { return raw }
            return "@preamble{\(v.bibTeXExpression)}"
        case .comment(let body, let raw):
            if options.preserveUnmodified, let raw { return raw }
            return "@comment{\(body)}"
        case .text(let t):
            return t
        }
    }

    public static func write(_ entry: BibEntry, options: BibWriterOptions = .init()) -> String {
        if options.preserveUnmodified, !options.rewritesEntries, let raw = entry.rawSource { return raw }
        var fields = entry.fields
        if options.normalizeNames {
            for i in fields.indices where options.personFields.contains(fields[i].key) {
                if let n = normalizedNames(fields[i].value) { fields[i].value = n }
            }
        }
        if options.longFieldsLast {
            let long = fields.filter { options.longFields.contains($0.key) }
                .sorted { (options.longFields.firstIndex(of: $0.key) ?? 0) < (options.longFields.firstIndex(of: $1.key) ?? 0) }
            fields = fields.filter { !options.longFields.contains($0.key) } + long
        }
        // An entry these options leave unchanged is still written as it was read.
        if options.preserveUnmodified, let raw = entry.rawSource, fields == entry.fields { return raw }
        let names = fields.map { formatName($0.name, options.fieldNameCase) }
        let width = options.alignEquals ? (names.map(\.count).max() ?? 0) : 0
        var s = "@\(entry.type){\(entry.citeKey)"
        for (field, name) in zip(fields, names) {
            let padded = options.alignEquals ? name.padding(toLength: width, withPad: " ", startingAt: 0) : name
            s += ",\n\(options.indent)\(padded) = \(field.value.bibTeXExpression)"
        }
        s += fields.isEmpty ? ",\n}" : "\n}"
        return s
    }

    /// `Donald E. Knuth and others` → `Knuth, Donald E. and others` (BibTeX's
    /// `von Last, Jr, First`). Values using macros are left alone.
    static func normalizedNames(_ value: BibValue) -> BibValue? {
        guard value.parts.count == 1, case .literal(let text) = value.parts[0] else { return nil }
        let names = BibNameParser.splitAnd(text).compactMap(BibNameParser.parseName)
        guard !names.isEmpty else { return nil }
        let out = names.map { n -> String in
            if n.isOthers { return "others" }
            var s = [n.von, n.last].filter { !$0.isEmpty }.joined(separator: " ")
            if !n.jr.isEmpty { s += ", \(n.jr)" }
            if !n.first.isEmpty { s += ", \(n.first)" }
            return s
        }.joined(separator: " and ")
        return out == text ? nil : BibValue(out)
    }

    /// Whether text is only `%` comment lines and blank lines (a saved header).
    static func isCommentHeader(_ t: String) -> Bool {
        let lines = t.split(separator: "\n", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
        return !lines.isEmpty && lines.allSatisfy { $0.isEmpty || $0.hasPrefix("%") }
    }

    /// BibDesk's header: the user's template text, then who saved the file and when.
    public static func header(template: String, user: String, date: Date, encodingName: String = "Unicode (UTF-8)") -> String {
        // Every line is a comment, so the next save recognises (and replaces) the header.
        var h = template.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces).isEmpty || $0.hasPrefix("%") ? String($0) : "% " + $0 }
            .joined(separator: "\n")
        while h.hasSuffix("\n") { h.removeLast() }
        if !h.isEmpty { h += "\n" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        h += "\n%% Created for \(user.replacingOccurrences(of: "@", with: "")) at \(f.string(from: date)) \n\n"
        h += "\n%% Saved with string encoding \(encodingName) \n"
        return h
    }

    public static func formatName(_ name: String, _ style: BibWriterOptions.FieldNameCase) -> String {
        switch style {
        case .preserve: return name
        case .lowercase: return name.lowercased()
        case .capitalized:
            // BibDesk style: Title, Date-Added, Bdsk-File-1
            return name.split(separator: "-", omittingEmptySubsequences: false)
                .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
                .joined(separator: "-")
        }
    }
}

extension BibBlock {
    var isText: Bool { if case .text = self { return true } else { return false } }

    /// The original source text of the block, if it is unmodified since parsing.
    public var rawText: String? {
        switch self {
        case .entry(let e): return e.rawSource
        case .string(_, let raw), .preamble(_, let raw), .comment(_, let raw): return raw
        case .text(let t): return t
        }
    }
}
