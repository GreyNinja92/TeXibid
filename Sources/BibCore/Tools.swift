import Foundation
import Synchronization
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Unicode → TeX (BibDesk's CharacterConversion.plist)

public enum TeXConverter {
    struct Table: Sendable {
        var romanToTeX: [Character: String] = [:]
        var accentToTeX: [Unicode.Scalar: String] = [:]
        var oneWay: [Character: String] = [:]
    }

    static let table: Table = {
        var t = Table()
        guard let url = Bundle.module.url(forResource: "CharacterConversion", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: [String: String]] else { return t }
        for (k, v) in root["Roman to TeX"] ?? [:] { if let c = k.first, k.count == 1 { t.romanToTeX[c] = v } }
        for (k, v) in root["One-Way Conversions"] ?? [:] { if let c = k.first, k.count == 1 { t.oneWay[c] = v } }
        for (k, v) in root["Roman to TeX Accents"] ?? [:] { if let s = k.unicodeScalars.first { t.accentToTeX[s] = v } }
        return t
    }()

    /// The user's own conversions (BibDesk's character-conversion editor):
    /// character → TeX. They take precedence over the built-in table, both ways.
    public static var custom: [Character: String] {
        get { customStorage.withLock { $0 } }
        set { customStorage.withLock { $0 = newValue } }
    }
    private static let customStorage = Mutex<[Character: String]>([:])

    /// The built-in TeX for a character, if any (for showing defaults in an editor).
    public static func builtInTeX(for ch: Character) -> String? {
        if let t = table.romanToTeX[ch] ?? table.oneWay[ch] { return t }
        let s = String(ch)
        let c = toTeX(s, custom: [:])
        return c == s ? nil : c
    }

    /// Converts non-ASCII characters to TeX, e.g. "Gödel" → "G{\"o}del", as BibDesk
    /// does when "Convert to TeX" is chosen or the file encoding can't hold a character.
    public static func toTeX(_ s: String) -> String { toTeX(s, custom: custom) }

    static func toTeX(_ s: String, custom: [Character: String]) -> String {
        guard s.unicodeScalars.contains(where: { !$0.isASCII }) else { return s }
        var out = ""
        for ch in s {
            if ch.isASCII { out.append(ch); continue }
            if let t = custom[ch] ?? table.romanToTeX[ch] ?? table.oneWay[ch] { out += t; continue }
            // Decompose: base letter + combining accents.
            let scalars = Array(String(ch).decomposedStringWithCanonicalMapping.unicodeScalars)
            if scalars.count >= 2, scalars[0].isASCII, let accent = table.accentToTeX[scalars[1]] {
                var base = String(scalars[0])
                if base == "i" { base = "\\i" } else if base == "j" { base = "\\j" }
                let cmdIsLetter = accent.first?.isLetter ?? false
                out += cmdIsLetter ? "{\\\(accent){\(base)}}" : "{\\\(accent)\(base)}"
            } else {
                out.append(ch)
            }
        }
        return out
    }
}

// MARK: - Find & Replace (BibDesk "Database Find and Replace")

public struct FindReplace: Sendable {
    /// How `find` matches a field value (BibDesk's Contains / Starts With / Ends With / Whole Field / Regular Expression).
    public enum Mode: Sendable, CaseIterable { case substring, startsWith, endsWith, wholeField, regex }
    /// What happens to matching values (BibDesk's find panel actions).
    public enum Action: Sendable, CaseIterable { case replace, prepend, append, overwriteOrAdd }

    public var find: String
    public var replace: String
    public var field: String          // a field name, or "Any Field"
    public var mode: Mode = .substring
    public var action: Action = .replace
    public var caseSensitive = false
    /// Also apply to fields whose value is a macro reference or concatenation.
    public var includeComplex = false

    public init(find: String, replace: String, field: String, mode: Mode = .substring, action: Action = .replace, caseSensitive: Bool = false) {
        self.find = find; self.replace = replace; self.field = field; self.mode = mode; self.action = action; self.caseSensitive = caseSensitive
    }

    var compareOptions: String.CompareOptions { caseSensitive ? [] : [.caseInsensitive] }

    /// True if `find` matches the value. An empty `find` matches everything (except for regex).
    public func matches(_ value: String) -> Bool {
        if find.isEmpty { return mode != .regex }
        switch mode {
        case .substring: return value.range(of: find, options: compareOptions) != nil
        case .startsWith: return value.range(of: find, options: compareOptions.union(.anchored)) != nil
        case .endsWith: return value.range(of: find, options: compareOptions.union([.anchored, .backwards])) != nil
        case .wholeField: return caseSensitive ? value == find : value.caseInsensitiveCompare(find) == .orderedSame
        case .regex:
            guard let re = try? NSRegularExpression(pattern: find, options: caseSensitive ? [] : [.caseInsensitive]) else { return false }
            return re.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
        }
    }

    /// Returns the new value for a field, or nil if nothing matched.
    public func apply(to value: String) -> String? {
        guard matches(value) else { return nil }
        switch action {
        case .prepend: return replace + value
        case .append: return value + replace
        case .overwriteOrAdd: return replace
        case .replace: break
        }
        switch mode {
        case .wholeField: return replace
        case .substring:
            return find.isEmpty ? replace : value.replacingOccurrences(of: find, with: replace, options: compareOptions)
        case .startsWith:
            guard let r = value.range(of: find, options: compareOptions.union(.anchored)) else { return replace + value }
            return value.replacingCharacters(in: r, with: replace)
        case .endsWith:
            guard let r = value.range(of: find, options: compareOptions.union([.anchored, .backwards])) else { return value + replace }
            return value.replacingCharacters(in: r, with: replace)
        case .regex:
            guard let re = try? NSRegularExpression(pattern: find, options: caseSensitive ? [] : [.caseInsensitive]) else { return nil }
            return re.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: replace)
        }
    }

    /// Applies to one entry; returns the number of fields changed.
    @discardableResult
    public func apply(to e: inout BibEntry) -> Int {
        var changed = 0
        if field == SmartCondition.citeKeyKey {
            if let n = apply(to: e.citeKey), !n.isEmpty { e.citeKey = n; return 1 }
            return 0
        }
        for i in e.fields.indices {
            let f = e.fields[i]
            guard field == SmartCondition.anyField ? !BibSpecialFields.isManaged(f.name) : f.key == field.lowercased() else { continue }
            if f.value.isComplex && !includeComplex { continue }
            let v = f.value.isComplex ? f.value.bibTeXExpression : f.value.expanded(with: .none)
            if let n = apply(to: v) {
                e.fields[i].value = f.value.isComplex ? ((try? BibParser.parseValueExpression(n)) ?? BibValue(n)) : BibValue(n)
                changed += 1
            }
        }
        // "Overwrite or Add Field" (or whole-field with nothing to find) also adds missing fields.
        if changed == 0, action == .overwriteOrAdd || (mode == .wholeField && find.isEmpty),
           find.isEmpty, field != SmartCondition.anyField, !e.hasField(field) {
            e.set(field, string: replace); changed = 1
        }
        return changed
    }
}

extension BibLibrary {
    /// Runs find & replace over the given entries (or all). Returns (entries changed, fields changed).
    @discardableResult
    public mutating func findAndReplace(_ fr: FindReplace, in ids: Set<UUID>? = nil) -> (entries: Int, fields: Int) {
        var entriesChanged = 0, fieldsChanged = 0
        for e in entries where ids?.contains(e.id) ?? true {
            var copy = e
            let n = fr.apply(to: &copy)
            if n > 0 {
                let oldKey = e.citeKey
                replaceEntry(copy)
                if copy.citeKey != oldKey { renameCiteKeyInGroups(from: oldKey, to: copy.citeKey) }
                entriesChanged += 1; fieldsChanged += n
            }
        }
        return (entriesChanged, fieldsChanged)
    }

    /// Renames a field across entries (BibDesk "Change Field Name").
    public mutating func renameField(_ old: String, to new: String, in ids: Set<UUID>? = nil) {
        for e in entries where ids?.contains(e.id) ?? true {
            guard let i = e.fields.firstIndex(where: { $0.key == old.lowercased() }) else { continue }
            var copy = e
            if let existing = copy.fields.firstIndex(where: { $0.key == new.lowercased() }), existing != i { continue }
            copy.fields[i].name = new
            replaceEntry(copy)
        }
    }

    /// All field names used in the library, most common first.
    public var allFieldNames: [String] {
        var counts: [String: (name: String, n: Int)] = [:]
        for e in entries { for f in e.fields { counts[f.key, default: (f.name, 0)].n += 1 } }
        return counts.values.sorted { $0.n > $1.n }.map(\.name)
    }
}

// MARK: - AutoFile

public struct AutoFiler: Sendable {
    public var papersFolder: URL
    public var format: String
    public var lowercase: Bool

    /// BibDesk's AutoFile presets.
    public static let presets = ["%l%n0%e", "%a1/%Y%u0%e", "%a1/%T5%n0%e"]

    public init(papersFolder: URL, format: String = "%a1/%Y%u0%e", lowercase: Bool = false) {
        self.papersFolder = papersFolder
        self.format = format
        self.lowercase = lowercase
    }

    /// Where a file should live for this entry. Existing files other than
    /// `file` itself count as collisions for the unique specifier.
    public func destination(for file: URL, entry: BibEntry, documentURL: URL?, library: BibLibrary? = nil) -> URL {
        let ctx = FormatParser.Context(
            macros: library?.macroResolver ?? .standard,
            originalFile: file,
            documentURL: documentURL,
            documentInfo: Dictionary((library?.documentInfo ?? []).map { ($0.key, $0.value.expanded(with: .none)) }, uniquingKeysWith: { a, _ in a })
        )
        var f = format
        // Always keep the extension when the format forgets it.
        if !f.contains("%e") && !f.contains("%E") && !f.contains("%L") { f += "%e" }
        let rel = FormatParser(format: f, purpose: .localFile, lowercase: lowercase).evaluate(for: entry, context: ctx) { candidate in
            let url = papersFolder.appendingPathComponent(candidate)
            return url.standardizedFileURL != file.standardizedFileURL && FileManager.default.fileExists(atPath: url.path)
        }
        return papersFolder.appendingPathComponent(rel)
    }

    /// Moves `file` to `destination`, creating folders. Returns the final URL.
    public static func move(_ file: URL, to destination: URL) throws -> URL {
        if file.standardizedFileURL == destination.standardizedFileURL { return file }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file, to: destination)
        return destination
    }
}

// MARK: - Skim notes

/// Reads notes that Skim stores on PDFs in extended attributes.
public enum SkimNotes {
    public static func textNotes(at url: URL) -> String? {
        if let data = xattr(url, "net_sourceforge_skim-app_text_notes"), let s = String(data: data, encoding: .utf8), !s.isEmpty {
            return s
        }
        if let data = xattr(url, "net_sourceforge_skim-app_rtf_notes"),
           let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
            return attr.string.isEmpty ? nil : attr.string
        }
        return nil
    }

    public static func hasNotes(at url: URL) -> Bool {
        xattrSize(url, "net_sourceforge_skim-app_notes") > 0 || xattrSize(url, "net_sourceforge_skim-app_text_notes") > 0
    }

    static func xattrSize(_ url: URL, _ name: String) -> Int {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return -1 }
            return getxattr(path, name, nil, 0, 0, 0)
        }
    }

    static func xattr(_ url: URL, _ name: String) -> Data? {
        url.withUnsafeFileSystemRepresentation { path -> Data? in
            guard let path else { return nil }
            let size = getxattr(path, name, nil, 0, 0, 0)
            guard size > 0 else { return nil }
            var data = Data(count: size)
            let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, 0) }
            return read > 0 ? data.prefix(read) : nil
        }
    }
}

// MARK: - Merge

extension BibEntry {
    /// Merges another entry into this one: fills empty fields and appends files,
    /// URLs and keywords (BibDesk "Paste and Merge" / duplicate merging).
    public mutating func merge(from other: BibEntry) {
        var fileN = fields.filter { $0.key.hasPrefix("bdsk-file-") }.count
        var urlN = fields.filter { $0.key.hasPrefix("bdsk-url-") }.count
        let existingFiles = Set(fields.filter { $0.key.hasPrefix("bdsk-file-") }.compactMap { LinkedFileCodec.decodeBibDesk($0.value.expanded(with: .none)).relativePath })
        for f in other.fields {
            if f.key.hasPrefix("bdsk-file-") {
                let rel = LinkedFileCodec.decodeBibDesk(f.value.expanded(with: .none)).relativePath
                if let rel, existingFiles.contains(rel) { continue }
                fileN += 1; set("Bdsk-File-\(fileN)", f.value)
            } else if f.key.hasPrefix("bdsk-url-") {
                if fields.contains(where: { $0.key.hasPrefix("bdsk-url-") && $0.value == f.value }) { continue }
                urlN += 1; set("Bdsk-Url-\(urlN)", f.value)
            } else if f.key == "keywords" {
                let merged = Array(Set(keywords + other.keywords)).sorted()
                set("keywords", string: merged.joined(separator: ", "))
            } else if f.key == "date-added" {
                if let mine = dateAdded, let theirs = other.dateAdded, theirs < mine { set(f.name, f.value) }
            } else if value(f.name)?.isEmpty ?? true {
                set(f.name, f.value)
            }
        }
    }
}

/// One field a find-and-replace would change, for previewing before applying.
public struct FieldChange: Identifiable, Hashable, Sendable {
    public var entryID: UUID
    public var citeKey: String
    /// The field's name as stored, or `SmartCondition.citeKeyKey` for the cite key.
    public var field: String
    public var old: String
    public var new: String
    public var newValue: BibValue
    public var id: String { "\(entryID.uuidString)|\(field.lowercased())" }
    public var isAddition: Bool { old.isEmpty }
}

extension FindReplace {
    /// Every field this would change in `entries`, in library order.
    public func changes(in entries: [BibEntry]) -> [FieldChange] {
        var result: [FieldChange] = []
        for e in entries {
            var copy = e
            guard apply(to: &copy) > 0 else { continue }
            if copy.citeKey != e.citeKey {
                result.append(FieldChange(entryID: e.id, citeKey: e.citeKey, field: SmartCondition.citeKeyKey,
                                          old: e.citeKey, new: copy.citeKey, newValue: BibValue(copy.citeKey)))
            }
            for f in copy.fields {
                let before = e.fields.first { $0.key == f.key }?.value
                guard before != f.value else { continue }
                func text(_ v: BibValue?) -> String { v.map { $0.isComplex ? $0.bibTeXExpression : $0.expanded(with: .none) } ?? "" }
                result.append(FieldChange(entryID: e.id, citeKey: e.citeKey, field: f.name,
                                          old: text(before), new: text(f.value), newValue: f.value))
            }
        }
        return result
    }
}

extension BibLibrary {
    /// Applies changes from `FindReplace.changes(in:)`. Returns (entries changed, fields changed).
    @discardableResult
    public mutating func apply(_ changes: [FieldChange]) -> (entries: Int, fields: Int) {
        var entriesChanged = 0
        for (id, list) in Dictionary(grouping: changes, by: \.entryID) {
            guard var e = entry(id: id) else { continue }
            let oldKey = e.citeKey
            for c in list {
                if c.field == SmartCondition.citeKeyKey { e.citeKey = c.new } else { e.set(c.field, c.newValue) }
            }
            replaceEntry(e)
            if e.citeKey != oldKey { renameCiteKeyInGroups(from: oldKey, to: e.citeKey) }
            entriesChanged += 1
        }
        return (entriesChanged, changes.count)
    }
}
