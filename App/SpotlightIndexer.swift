import Foundation
import CoreSpotlight
import UniformTypeIdentifiers
import BibCore

/// Indexes publications in Spotlight with Core Spotlight. This replaces BibDesk's
/// metadata-cache files (.bdskcache) and Spotlight importer plugin: each
/// publication becomes a searchable item that opens its library.
enum SpotlightIndexer {
    static let separator = "#"

    static func identifier(fileURL: URL, citeKey: String) -> String { fileURL.path + separator + citeKey }

    static func parse(identifier: String) -> (path: String, citeKey: String)? {
        guard let r = identifier.range(of: separator, options: .backwards) else { return nil }
        return (String(identifier[..<r.lowerBound]), String(identifier[r.upperBound...]))
    }

    /// Replaces the library's items in the index (runs off the main thread).
    static func index(_ library: BibLibrary, fileURL: URL) async {
        let domain = fileURL.path
        let macros = library.macroResolver
        let items: [CSSearchableItem] = library.entries.map { e in
            let a = CSSearchableItemAttributeSet(contentType: .text)
            a.title = e.title(macros: macros).isEmpty ? e.citeKey : e.title(macros: macros)
            let people = e.people(macros: macros)
            a.authorNames = people.map(\.displayName)
            a.contentDescription = [people.map(\.displayName).joined(separator: ", "), e.venue(macros: macros), e.year(macros: macros)]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            if let abs = e.string("abstract", macros: macros) { a.textContent = TeX.toUnicode(abs) }
            a.keywords = e.keywords + [e.citeKey]
            a.identifier = e.citeKey
            a.contentURL = fileURL
            a.displayName = a.title
            if let y = Int(e.year(macros: macros).prefix(4)) {
                a.contentCreationDate = DateComponents(calendar: .init(identifier: .gregorian), year: y, month: 1, day: 1).date
            }
            if let added = e.dateAdded { a.addedDate = added }
            if let doi = e.string("doi", macros: .none) { a.identifier = doi }
            return CSSearchableItem(uniqueIdentifier: identifier(fileURL: fileURL, citeKey: e.citeKey), domainIdentifier: domain, attributeSet: a)
        }
        let index = CSSearchableIndex.default()
        do {
            try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
            if !items.isEmpty { try await index.indexSearchableItems(items) }
        } catch {
            // Spotlight indexing is best-effort; failures shouldn't disturb editing.
        }
    }
}
