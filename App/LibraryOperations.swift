import Foundation
import AppKit
import PDFKit
import BibCore

/// Edits that keep BibDesk's bookkeeping in step: Date-Added/Modified,
/// unique cite keys, and group memberships when keys change.
extension BibLibrary {

    /// Adds entries, generating keys where needed. Returns the ids added.
    @discardableResult
    mutating func addPublications(_ newEntries: [BibEntry], forceGenerateKeys: Bool = false) -> [UUID] {
        let generator = Preferences.citeKeyGenerator
        let trackDates = Preferences.defaults.bool(forKey: Preferences.trackDates)
        let links = Preferences.defaults.bool(forKey: Preferences.bibDeskLinks)
        let settings = Preferences.fields
        let generate = forceGenerateKeys || Preferences.defaults.bool(forKey: Preferences.generateKeysOnImport)
        var keys = citeKeys
        var prepared: [BibEntry] = []
        for var e in newEntries {
            if links { e.addBibDeskLinkFields(settings: settings) }
            if trackDates && !e.hasField(BibSpecialFields.dateAdded) {
                e.set(BibSpecialFields.dateAdded, string: BibSpecialFields.dateString(Date()))
            }
            if generate || CiteKeyGenerator.isPlaceholder(e.citeKey) || keys.contains(e.citeKey) {
                let fresh = generator.generate(for: e, existingKeys: keys, macros: macroResolver)
                if generate || CiteKeyGenerator.isPlaceholder(e.citeKey) {
                    e.citeKey = fresh
                } else {
                    // Imported key collides: keep it recognisable but unique.
                    var n = 2
                    var candidate = e.citeKey
                    while keys.contains(candidate) { candidate = "\(e.citeKey)-\(n)"; n += 1 }
                    e.citeKey = candidate
                }
            }
            keys.insert(e.citeKey)
            prepared.append(e)
        }
        add(prepared)
        return prepared.map(\.id)
    }

    /// Applies an edit to one entry, stamping Date-Modified and fixing groups if the key changed.
    mutating func editPublication(_ id: UUID, _ body: (inout BibEntry) -> Void) {
        guard let before = entry(id: id) else { return }
        var after = before
        body(&after)
        guard after != before else { return }
        // Keep BibDesk from having to convert Url/Doi fields when it opens the file.
        if Preferences.defaults.bool(forKey: Preferences.bibDeskLinks) { after.addBibDeskLinkFields(settings: Preferences.fields) }
        // BibDesk's "autogenerate the cite key when enough fields are supplied".
        if Preferences.defaults.bool(forKey: Preferences.autoGenerateKeys),
           let key = Preferences.citeKeyGenerator.autoKey(before: before, after: after, existingKeys: citeKeys, macros: macroResolver) {
            after.citeKey = key
        }
        if Preferences.defaults.bool(forKey: Preferences.trackDates) {
            after.set(BibSpecialFields.dateModified, string: BibSpecialFields.dateString(Date()))
        }
        replaceEntry(after)
        if before.citeKey != after.citeKey {
            renameCiteKeyInGroups(from: before.citeKey, to: after.citeKey)
        }
    }

    mutating func generateCiteKeys(for ids: [UUID]) {
        let generator = Preferences.citeKeyGenerator
        let macros = macroResolver
        var keys = citeKeys
        for id in ids {
            guard let e = entry(id: id) else { continue }
            let key = generator.generate(for: e, existingKeys: keys, macros: macros)
            keys.remove(e.citeKey)
            keys.insert(key)
            editPublication(id) { $0.citeKey = key }
        }
    }

    mutating func addToGroup(_ name: String, keys: [String]) {
        var groups = staticGroups
        guard let i = groups.firstIndex(where: { $0.name == name }) else { return }
        for k in keys where !groups[i].keys.contains(k) { groups[i].keys.append(k) }
        staticGroups = groups
    }

    mutating func removeFromGroup(_ name: String, keys: Set<String>) {
        var groups = staticGroups
        guard let i = groups.firstIndex(where: { $0.name == name }) else { return }
        groups[i].keys.removeAll { keys.contains($0) }
        staticGroups = groups
    }

    func bibTeX(for ids: [UUID]) -> String {
        ids.compactMap { entry(id: $0) }.map { BibWriter.write($0, options: Preferences.writerOptions) }.joined(separator: "\n\n") + "\n"
    }
}

enum PDFMetadata {
    /// Looks for a DOI / arXiv id in the PDF's metadata and first pages.
    static func identifiers(in url: URL) -> [ReferenceIdentifier] {
        guard let doc = PDFDocument(url: url) else { return [] }
        var text = ""
        if let attrs = doc.documentAttributes {
            for v in attrs.values { if let s = v as? String { text += s + "\n" } }
        }
        for i in 0..<min(2, doc.pageCount) {
            text += doc.page(at: i)?.string ?? ""
            text += "\n"
        }
        return ReferenceIdentifier.detectAll(in: text)
    }

    /// A minimal entry from the PDF's own Title/Author metadata.
    static func fallbackEntry(for url: URL) -> BibEntry {
        var e = BibEntry(type: "misc", citeKey: "")
        let attrs = PDFDocument(url: url)?.documentAttributes ?? [:]
        let title = (attrs[PDFDocumentAttribute.titleAttribute] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? url.deletingPathExtension().lastPathComponent
        e.set("title", string: title)
        if let author = attrs[PDFDocumentAttribute.authorAttribute] as? String, !author.isEmpty {
            e.set("author", string: author.replacingOccurrences(of: ";", with: " and ").replacingOccurrences(of: ", ", with: " and "))
        }
        if let date = attrs[PDFDocumentAttribute.creationDateAttribute] as? Date {
            e.set("year", string: String(Calendar.current.component(.year, from: date)))
        }
        return e
    }
}

