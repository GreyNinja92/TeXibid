import Foundation

// MARK: - Crossref

extension BibLibrary {
    /// The parent named by an entry's `crossref` field.
    public func crossrefParent(of entry: BibEntry) -> BibEntry? {
        guard let key = entry.string("crossref", macros: .none)?.trimmingCharacters(in: .whitespaces), !key.isEmpty else { return nil }
        return self.entry(citeKey: key)
    }

    /// An entry with every empty field filled from its crossref parent, as BibTeX
    /// and BibDesk do. Citation fields are never inherited.
    public func resolvingCrossref(_ entry: BibEntry, settings: FieldSettings = .standard) -> (entry: BibEntry, inherited: Set<String>) {
        guard let parent = crossrefParent(of: entry) else { return (entry, []) }
        var e = entry
        var inherited = Set<String>()
        for f in parent.fields where !BibSpecialFields.isManaged(f.name) && f.key != "crossref" {
            if settings.kind(of: f.name) == .citation { continue }
            if e.value(f.name)?.isEmpty ?? true {
                e.fields.append(f)
                inherited.insert(f.key)
            }
        }
        return (e, inherited)
    }

    /// Children of an entry (entries whose crossref names it).
    public func crossrefChildren(of entry: BibEntry) -> [BibEntry] {
        entries.filter { $0.string("crossref", macros: .none)?.caseInsensitiveCompare(entry.citeKey) == .orderedSame }
    }

    /// BibTeX requires crossref parents to come after all entries that cite them.
    /// Moves every parent entry after its last child, keeping everything else in place.
    public mutating func sortForCrossrefs() {
        var parentKeys = Set<String>()
        for e in entries { if let k = e.string("crossref", macros: .none) { parentKeys.insert(k.lowercased()) } }
        guard !parentKeys.isEmpty else { return }
        var kept: [BibBlock] = []
        var parents: [BibBlock] = []
        for b in blocks {
            if case .entry(let e) = b, parentKeys.contains(e.citeKey.lowercased()) { parents.append(b) } else { kept.append(b) }
        }
        // Insert parents after the last entry block.
        let lastEntry = kept.lastIndex { if case .entry(let e) = $0 { return !e.isDocumentInfo } else { return false } } ?? (kept.count - 1)
        var out = kept
        out.insert(contentsOf: parents, at: lastEntry + 1)
        if out != blocks { setBlocks(out) }
    }

    /// True if a parent appears before one of its children (BibTeX would miss the crossref).
    public var needsCrossrefSort: Bool {
        var seen = Set<String>()
        for e in entries {
            if let k = e.string("crossref", macros: .none)?.lowercased(), seen.contains(k) { return true }
            seen.insert(e.citeKey.lowercased())
        }
        return false
    }
}

// MARK: - Macros

extension BibLibrary {
    /// Adds or replaces a `@string` definition. A nil value removes it.
    public mutating func setMacro(_ name: String, value: BibValue?) {
        var b = blocks
        if let i = b.firstIndex(where: { if case .string(let m, _) = $0 { return m.name.lowercased() == name.lowercased() } else { return false } }) {
            if let value { b[i] = .string(BibStringMacro(name: name, value: value), raw: nil) } else { b.remove(at: i) }
        } else if let value {
            // New macros go after the last existing @string, or at the top.
            let insertAt = (b.lastIndex { if case .string = $0 { return true } else { return false } }).map { $0 + 1 }
                ?? (b.firstIndex { if case .text = $0 { return false } else { return true } } ?? b.count)
            b.insert(.string(BibStringMacro(name: name, value: value), raw: nil), at: insertAt)
        }
        setBlocks(b)
    }

    /// Renames a macro and every reference to it.
    public mutating func renameMacro(_ old: String, to new: String) {
        guard old.lowercased() != new.lowercased() || old != new else { return }
        let o = old.lowercased()
        var b = blocks
        for i in b.indices {
            switch b[i] {
            case .string(var m, _):
                if m.name.lowercased() == o { m.name = new }
                m.value = m.value.renamingMacro(o, to: new)
                b[i] = .string(m, raw: nil)
            case .entry(var e):
                let before = e.fields
                for j in e.fields.indices { e.fields[j].value = e.fields[j].value.renamingMacro(o, to: new) }
                if e.fields != before { b[i] = .entry(e) }
            default: break
            }
        }
        setBlocks(b)
    }

    public var preambleValue: BibValue? {
        for b in blocks { if case .preamble(let v, _) = b { return v } }
        return nil
    }

    public mutating func setPreamble(_ text: String?) {
        var b = blocks
        let idx = b.firstIndex { if case .preamble = $0 { return true } else { return false } }
        switch (idx, text?.isEmpty == false ? text : nil) {
        case (let i?, let t?): b[i] = .preamble(BibValue(t), raw: nil)
        case (let i?, nil): b.remove(at: i)
        case (nil, let t?): b.insert(.preamble(BibValue(t), raw: nil), at: 0)
        case (nil, nil): return
        }
        setBlocks(b)
    }
}

extension BibValue {
    func renamingMacro(_ lowercasedOld: String, to new: String) -> BibValue {
        BibValue(parts: parts.map { p in
            if case .macro(let m) = p, m.lowercased() == lowercasedOld { return .macro(new) }
            return p
        })
    }

    /// Names of the macros this value refers to.
    public var macroNames: [String] {
        parts.compactMap { if case .macro(let m) = $0 { return m } else { return nil } }
    }
}

// MARK: - Document info

extension BibLibrary {
    /// BibDesk's per-document key/value info (`@bibdesk_info{document_info, ...}`).
    public var documentInfo: [BibField] {
        for b in blocks { if case .entry(let e) = b, e.isDocumentInfo { return e.fields } }
        return []
    }

    public mutating func setDocumentInfo(_ fields: [BibField]) {
        var b = blocks
        let idx = b.firstIndex { if case .entry(let e) = $0 { return e.isDocumentInfo } else { return false } }
        let nonEmpty = fields.filter { !$0.value.isEmpty }
        if nonEmpty.isEmpty {
            if let idx { b.remove(at: idx) }
        } else {
            let e = BibEntry(type: "bibdesk_info", citeKey: "document_info", fields: nonEmpty.map { BibField(name: $0.name.lowercased(), value: $0.value) })
            if let idx { b[idx] = .entry(e) } else { b.insert(.entry(e), at: 0) }
        }
        setBlocks(b)
    }

    public func documentInfo(_ key: String) -> String? {
        documentInfo.first { $0.key == key.lowercased() }?.value.expanded(with: .none)
    }
}

// MARK: - Selection helpers

extension BibLibrary {
    /// Entries missing one or more required fields for their type (BibDesk "Select Incomplete").
    public func incompleteEntries(settings: FieldSettings = .standard) -> [BibEntry] {
        entries.filter { e in
            guard let t = BibEntryType.named(e.type) else { return false }
            let resolved = resolvingCrossref(e, settings: settings).entry
            return t.required.contains { resolved.value($0)?.isEmpty ?? true }
        }
    }

    /// Entries with exactly the same type, key fields and values (BibDesk "Select Duplicates").
    public func exactDuplicates() -> [[UUID]] {
        var groups: [String: [UUID]] = [:]
        for e in entries {
            let sig = e.normalizedType + "\u{1}" + e.fields.filter { !BibSpecialFields.isManaged($0.name) }
                .map { $0.key + "=" + $0.value.expanded(with: .none) }.sorted().joined(separator: "\u{1}")
            groups[sig, default: []].append(e.id)
        }
        return groups.values.filter { $0.count > 1 }.map { $0 }
    }
}

/// Reads cite keys from a LaTeX .aux file (`\citation{a,b}` and biblatex `\abx@aux@cite`).
public enum AuxFile {
    public static func citedKeys(in text: String) -> [String] {
        var keys: [String] = []
        var seen = Set<String>()
        let patterns = [#"\\citation\{([^}]*)\}"#, #"\\abx@aux@cite\{[^}]*\}\{([^}]*)\}"#, #"\\abx@aux@cite\{([^}]*)\}(?!\{)"#]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(m.range(at: 1), in: text) else { continue }
                for k in text[r].split(separator: ",") {
                    let key = k.trimmingCharacters(in: .whitespaces)
                    if !key.isEmpty, key != "*", seen.insert(key).inserted { keys.append(key) }
                }
            }
        }
        return keys
    }
}
