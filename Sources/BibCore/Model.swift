import Foundation

// MARK: - Values

/// One piece of a BibTeX field value. Values can be concatenations with `#`,
/// e.g. `jan # " 1"` is `[.macro("jan"), .literal(" 1")]`.
public enum BibValuePart: Hashable, Sendable {
    /// Text that was delimited by braces or quotes (stored without the delimiters).
    case literal(String)
    /// A bare number, e.g. `year = 1984`.
    case number(String)
    /// A reference to a `@string` macro (or a predefined month macro).
    case macro(String)
}

public struct BibValue: Hashable, Sendable {
    public var parts: [BibValuePart]

    public init(parts: [BibValuePart]) { self.parts = parts }
    public init(_ literal: String) { self.parts = [.literal(literal)] }

    public static let empty = BibValue("")

    /// True when the value is anything other than a single literal or number.
    public var isComplex: Bool {
        switch parts.count {
        case 0: return false
        case 1: if case .macro = parts[0] { return true } else { return false }
        default: return true
        }
    }

    public var isEmpty: Bool {
        parts.allSatisfy {
            switch $0 {
            case .literal(let s), .number(let s): return s.isEmpty
            case .macro: return false
            }
        }
    }

    /// The raw TeX text with macros expanded.
    public func expanded(with macros: MacroResolver = .standard) -> String {
        parts.map { part -> String in
            switch part {
            case .literal(let s), .number(let s): return s
            case .macro(let name): return macros.resolve(name) ?? name
            }
        }.joined()
    }

    /// The text a user edits. Simple values edit as their content; complex values
    /// edit in BibTeX expression syntax (`jan # " 1"`).
    public var editingText: String {
        isComplex ? bibTeXExpression : expanded(with: .none)
    }

    /// Builds a value from editor text. If the original value was complex, the text
    /// is parsed as a BibTeX expression; otherwise it is a literal.
    public static func fromEditingText(_ text: String, asExpression: Bool) -> BibValue {
        if asExpression, let parsed = try? BibParser.parseValueExpression(text) {
            return parsed
        }
        return BibValue(text)
    }

    /// The value as it is written in a .bib file, e.g. `{Knuth}` or `jan # {~1}`.
    public var bibTeXExpression: String {
        if parts.isEmpty { return "{}" }
        return parts.map { part -> String in
            switch part {
            case .literal(let s): return "{\(s)}"
            case .number(let s): return s
            case .macro(let m): return m
            }
        }.joined(separator: " # ")
    }
}

/// Resolves `@string` macros, falling back to the predefined month names.
public struct MacroResolver: Sendable {
    public var definitions: [String: String]
    public var includeMonths: Bool

    public init(definitions: [String: String] = [:], includeMonths: Bool = true) {
        self.definitions = definitions
        self.includeMonths = includeMonths
    }

    public static let standard = MacroResolver()
    public static let none = MacroResolver(includeMonths: false)

    public static let months: [String: String] = [
        "jan": "January", "feb": "February", "mar": "March", "apr": "April",
        "may": "May", "jun": "June", "jul": "July", "aug": "August",
        "sep": "September", "oct": "October", "nov": "November", "dec": "December",
    ]

    public func resolve(_ name: String) -> String? {
        let key = name.lowercased()
        if let v = definitions[key] { return v }
        return includeMonths ? Self.months[key] : nil
    }
}

// MARK: - Fields & entries

public struct BibField: Hashable, Sendable {
    /// The field name as written in the file (case is preserved for round-trips).
    public var name: String
    public var value: BibValue

    public init(name: String, value: BibValue) {
        self.name = name
        self.value = value
    }

    public var key: String { name.lowercased() }
}

public struct BibEntry: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var type: String { didSet { if type != oldValue { rawSource = nil } } }
    public var citeKey: String { didSet { if citeKey != oldValue { rawSource = nil } } }
    public var fields: [BibField] { didSet { if fields != oldValue { rawSource = nil } } }

    /// The exact text this entry was parsed from. Unmodified entries are written
    /// back verbatim so saving never produces spurious diffs.
    public internal(set) var rawSource: String?

    public init(id: UUID = UUID(), type: String, citeKey: String, fields: [BibField] = [], rawSource: String? = nil) {
        self.id = id
        self.type = type
        self.citeKey = citeKey
        self.fields = fields
        self.rawSource = rawSource
    }

    public var normalizedType: String { type.lowercased() }

    /// BibDesk stores document info as `@bibdesk_info{document_info, ...}`.
    public var isDocumentInfo: Bool { type.lowercased() == "bibdesk_info" }

    public func field(_ name: String) -> BibField? {
        let k = name.lowercased()
        return fields.first { $0.key == k }
    }

    public func value(_ name: String) -> BibValue? { field(name)?.value }

    /// Raw (TeX) string for a field, with macros expanded.
    public func string(_ name: String, macros: MacroResolver = .standard) -> String? {
        guard let v = value(name), !v.isEmpty else { return nil }
        return v.expanded(with: macros)
    }

    /// Sets a field, preserving its position and original name casing.
    /// Passing nil or an empty value removes the field.
    public mutating func set(_ name: String, _ value: BibValue?) {
        let k = name.lowercased()
        if let idx = fields.firstIndex(where: { $0.key == k }) {
            if let value, !value.isEmpty { fields[idx].value = value } else { fields.remove(at: idx) }
        } else if let value, !value.isEmpty {
            fields.append(BibField(name: matchingFieldNameStyle(name), value: value))
        }
    }

    /// New fields follow the casing the entry already uses (`title` vs `Title`).
    func matchingFieldNameStyle(_ name: String) -> String {
        let letters = fields.compactMap { $0.name.first(where: \.isLetter) }
        guard !letters.isEmpty else { return name }
        let upper = letters.filter(\.isUppercase).count
        if upper == 0 { return name.lowercased() }
        if upper == letters.count {
            if fields.allSatisfy({ $0.name == $0.name.uppercased() }) { return name.uppercased() }
            return BibWriter.formatName(name, .capitalized)
        }
        return name
    }

    public mutating func set(_ name: String, string: String?) {
        set(name, string.map(BibValue.init))
    }

    public subscript(name: String) -> String? {
        get { string(name) }
        set { set(name, string: newValue) }
    }

    public func hasField(_ name: String) -> Bool { field(name) != nil }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(type)
        hasher.combine(citeKey)
        hasher.combine(fields)
    }

    public static func == (a: BibEntry, b: BibEntry) -> Bool {
        a.id == b.id && a.type == b.type && a.citeKey == b.citeKey && a.fields == b.fields
    }
}

// MARK: - Library

public struct BibStringMacro: Hashable, Sendable {
    public var name: String
    public var value: BibValue
    public init(name: String, value: BibValue) { self.name = name; self.value = value }
}

/// A top-level item in a .bib file, kept in file order so saves are lossless.
public enum BibBlock: Hashable, Sendable {
    case entry(BibEntry)
    case string(BibStringMacro, raw: String?)
    case preamble(BibValue, raw: String?)
    /// `@comment{...}`; `body` is the text between the delimiters.
    case comment(body: String, raw: String?)
    /// Free text between entries (BibTeX ignores it, but we keep it).
    case text(String)
}

public struct BibLibrary: Hashable, Sendable {
    /// Top-level items in file order. Structural changes go through `setAll`,
    /// which rebuilds the lookup tables; in-place entry edits keep them.
    public private(set) var blocks: [BibBlock]
    private var entryIndex: [UUID: Int] = [:]
    /// Lowercased cite key → block index of the first entry with that key.
    private var keyIndex: [String: Int] = [:]

    public init(blocks: [BibBlock] = []) {
        self.blocks = blocks
        rebuildIndex()
    }

    private mutating func setAll(_ newBlocks: [BibBlock]) {
        blocks = newBlocks
        rebuildIndex()
    }

    private mutating func rebuildIndex() {
        var idx: [UUID: Int] = [:]
        var keys: [String: Int] = [:]
        idx.reserveCapacity(blocks.count)
        keys.reserveCapacity(blocks.count)
        for (i, b) in blocks.enumerated() {
            if case .entry(let e) = b, !e.isDocumentInfo {
                idx[e.id] = i
                let k = e.citeKey.lowercased()
                if keys[k] == nil { keys[k] = i }
            }
        }
        entryIndex = idx
        keyIndex = keys
    }

    public static func == (a: BibLibrary, b: BibLibrary) -> Bool { a.blocks == b.blocks }
    public func hash(into hasher: inout Hasher) { hasher.combine(blocks) }

    // MARK: Entries

    public var entries: [BibEntry] {
        var out: [BibEntry] = []
        out.reserveCapacity(entryIndex.count)
        for b in blocks { if case .entry(let e) = b, !e.isDocumentInfo { out.append(e) } }
        return out
    }

    /// Replaces the whole block list (used by bulk operations such as crossref sorting).
    public mutating func setBlocks(_ newBlocks: [BibBlock]) { setAll(newBlocks) }

    public var entryCount: Int { entryIndex.count }

    public func entry(id: UUID) -> BibEntry? {
        guard let i = entryIndex[id], case .entry(let e) = blocks[i] else { return nil }
        return e
    }

    /// Looks up an entry by cite key (case-insensitively, as BibTeX does). O(1).
    public func entry(citeKey: String) -> BibEntry? {
        guard let i = keyIndex[citeKey.lowercased()], case .entry(let e) = blocks[i] else { return nil }
        return e
    }

    public var citeKeys: Set<String> {
        var keys = Set<String>(minimumCapacity: entryIndex.count)
        for b in blocks { if case .entry(let e) = b, !e.isDocumentInfo { keys.insert(e.citeKey) } }
        return keys
    }

    /// Mutates an entry in place. Does nothing if the id is unknown.
    public mutating func updateEntry(id: UUID, _ body: (inout BibEntry) -> Void) {
        guard let i = entryIndex[id], case .entry(var e) = blocks[i] else { return }
        body(&e)
        store(e, at: i)
    }

    public mutating func replaceEntry(_ entry: BibEntry) {
        guard let i = entryIndex[entry.id] else { return }
        store(entry, at: i)
    }

    /// In-place store: positions don't change, so only a cite-key change touches the key table.
    private mutating func store(_ e: BibEntry, at i: Int) {
        guard case .entry(let old) = blocks[i] else { return }
        if old == e, old.rawSource == e.rawSource { return }
        blocks[i] = .entry(e)
        if old.citeKey != e.citeKey {
            let oldKey = old.citeKey.lowercased(), newKey = e.citeKey.lowercased()
            if keyIndex[oldKey] == i {
                // Another entry may share the old key; only then is a scan needed.
                keyIndex[oldKey] = nil
                for (j, b) in blocks.enumerated() where j != i {
                    if case .entry(let o) = b, !o.isDocumentInfo, o.citeKey.lowercased() == oldKey { keyIndex[oldKey] = j; break }
                }
            }
            if let existing = keyIndex[newKey] { if i < existing { keyIndex[newKey] = i } } else { keyIndex[newKey] = i }
        }
    }

    /// Adds entries before any trailing BibDesk group comments.
    public mutating func add(_ newEntries: [BibEntry]) {
        guard !newEntries.isEmpty else { return }
        var insertAt = blocks.count
        while insertAt > 0, isTrailingGroupBlock(blocks[insertAt - 1]) { insertAt -= 1 }
        var copy = blocks
        copy.insert(contentsOf: newEntries.map(BibBlock.entry), at: insertAt)
        setAll(copy)
    }

    private func isTrailingGroupBlock(_ b: BibBlock) -> Bool {
        switch b {
        case .comment(let body, _): return body.hasPrefix("BibDesk ") || body.hasPrefix("BibStudio ")
        case .text(let t): return t.allSatisfy(\.isWhitespace)
        default: return false
        }
    }

    public mutating func removeEntries(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        setAll(blocks.filter { if case .entry(let e) = $0 { return !ids.contains(e.id) } else { return true } })
    }

    // MARK: Macros & preamble

    public var stringMacros: [BibStringMacro] {
        blocks.compactMap { if case .string(let m, _) = $0 { return m } else { return nil } }
    }

    /// A resolver for this library's `@string` definitions over the global macros
    /// (later definitions may use earlier ones).
    public var macroResolver: MacroResolver { macroResolver(base: .global) }

    public var preamble: String? {
        let parts = blocks.compactMap { b -> String? in
            if case .preamble(let v, _) = b { return v.expanded(with: .none) } else { return nil }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    // MARK: Comments

    public func comment(withPrefix prefix: String) -> String? {
        for b in blocks {
            if case .comment(let body, _) = b, body.hasPrefix(prefix) { return body }
        }
        return nil
    }

    /// Replaces (or inserts/removes) the `@comment` whose body starts with `prefix`.
    public mutating func setComment(withPrefix prefix: String, body: String?) {
        var copy = blocks
        if let i = copy.firstIndex(where: { if case .comment(let b, _) = $0 { return b.hasPrefix(prefix) } else { return false } }) {
            if let body { copy[i] = .comment(body: body, raw: nil) } else {
                copy.remove(at: i)
                if i > 0, i - 1 < copy.count, case .text(let t) = copy[i - 1], t.allSatisfy(\.isWhitespace) { copy.remove(at: i - 1) }
            }
        } else if let body {
            copy.append(.text("\n\n"))
            copy.append(.comment(body: body, raw: nil))
        }
        setAll(copy)
    }
}
