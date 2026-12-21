import AppIntents
import Foundation
import UniformTypeIdentifiers
import BibCore

// App Intents replace BibDesk's AppleScript dictionary and script hooks: they
// show up in Shortcuts, Spotlight and Siri, and work without opening a window.

/// Adds a reference by DOI or arXiv id to a .bib file.
struct AddReferenceIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Reference to Bibliography"
    static let description = IntentDescription("Looks up a DOI or arXiv id and adds it to a BibTeX library. Returns the new cite key.")

    @Parameter(title: "DOI or arXiv ID") var identifier: String
    @Parameter(title: "Library", supportedContentTypes: [UTType(importedAs: "org.tug.tex.bibtex")]) var library: IntentFile

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$identifier) to \(\.$library)") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let id = ReferenceIdentifier.detectAll(in: identifier).first else {
            throw IntentError.message("“\(identifier)” isn’t a DOI or arXiv id.")
        }
        let url = try IntentLibrary.url(library)
        let loaded = try IntentLibrary.loadWithEncoding(url)
        var lib = loaded.library
        var entry = try await ReferenceFetcher().fetch(id)
        if Preferences.defaults.bool(forKey: Preferences.trackDates) {
            entry.set(BibSpecialFields.dateAdded, string: BibSpecialFields.dateString(Date()))
        }
        entry.citeKey = Preferences.citeKeyGenerator.generate(for: entry, existingKeys: lib.citeKeys, macros: lib.macroResolver)
        lib.add([entry])
        try IntentLibrary.save(lib, to: url, encoding: loaded.encoding)
        return .result(value: entry.citeKey, dialog: "Added \(entry.title()) as \(entry.citeKey).")
    }
}

/// Searches a library and returns formatted references.
struct SearchLibraryIntent: AppIntent {
    static let title: LocalizedStringResource = "Search Bibliography"
    static let description = IntentDescription("Finds publications in a BibTeX library. Supports author:, year:, title: and other field filters.")

    @Parameter(title: "Search") var query: String
    @Parameter(title: "Library", supportedContentTypes: [UTType(importedAs: "org.tug.tex.bibtex")]) var library: IntentFile
    @Parameter(title: "Result", default: .citation) var output: SearchOutput

    static var parameterSummary: some ParameterSummary { Summary("Search \(\.$library) for \(\.$query) as \(\.$output)") }

    func perform() async throws -> some IntentResult & ReturnsValue<[String]> {
        let lib = try IntentLibrary.load(try IntentLibrary.url(library))
        let q = BibQuery(query)
        let macros = lib.macroResolver
        let hits = lib.entries.filter { SearchableEntry($0, macros: macros).matches(q) }
        let values: [String]
        switch output {
        case .citation: values = hits.map { Preferences.citation(for: [$0.citeKey]) }
        case .reference: values = hits.map { $0.formattedReference(macros: macros) }
        case .bibtex: values = hits.map { BibWriter.write($0) }
        case .citeKey: values = hits.map(\.citeKey)
        }
        return .result(value: values)
    }
}

enum SearchOutput: String, AppEnum {
    case citation, reference, bibtex, citeKey
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Result"
    static let caseDisplayRepresentations: [SearchOutput: DisplayRepresentation] = [
        .citation: "\\cite command", .reference: "Formatted reference", .bibtex: "BibTeX", .citeKey: "Cite key",
    ]
}

/// Returns BibTeX for cite keys (e.g. to paste into a paper's .bib).
struct GetBibTeXIntent: AppIntent {
    static let title: LocalizedStringResource = "Get BibTeX"
    static let description = IntentDescription("Returns BibTeX for cite keys, with any @string macros and crossref parents they need.")

    @Parameter(title: "Cite Keys", description: "Comma-separated") var keys: String
    @Parameter(title: "Library", supportedContentTypes: [UTType(importedAs: "org.tug.tex.bibtex")]) var library: IntentFile

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let lib = try IntentLibrary.load(try IntentLibrary.url(library))
        let wanted = keys.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let entries = wanted.compactMap { lib.entry(citeKey: $0) }
        guard !entries.isEmpty else { throw IntentError.message("None of those cite keys are in the library.") }
        return .result(value: ReferenceExporter.bibTeX(entries, from: lib))
    }
}

struct BibStudioShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddReferenceIntent(), phrases: ["Add a reference to my bibliography with \(.applicationName)"],
                    shortTitle: "Add Reference", systemImageName: "plus.circle")
        AppShortcut(intent: SearchLibraryIntent(), phrases: ["Search my bibliography in \(.applicationName)"],
                    shortTitle: "Search Bibliography", systemImageName: "magnifyingglass")
        AppShortcut(intent: GetBibTeXIntent(), phrases: ["Get BibTeX from \(.applicationName)"],
                    shortTitle: "Get BibTeX", systemImageName: "doc.text")
    }
}

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case message(String)
    var localizedStringResource: LocalizedStringResource {
        switch self { case .message(let m): return LocalizedStringResource(stringLiteral: m) }
    }
}

/// File access for intents: reads and writes the library losslessly.
enum IntentLibrary {
    static func url(_ file: IntentFile) throws -> URL {
        guard let u = file.fileURL else { throw IntentError.message("Choose a .bib file on disk.") }
        return u
    }

    static func load(_ url: URL) throws -> BibLibrary { try loadWithEncoding(url).library }

    /// The library and the encoding its file is in, so saving keeps that encoding.
    static func loadWithEncoding(_ url: URL) throws -> (library: BibLibrary, encoding: String.Encoding) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let d = TextEncodings.decode(try Data(contentsOf: url), fallback: Preferences.openFallbackEncoding)
        return (BibParser.parse(d.text).library, d.encoding)
    }

    static func save(_ lib: BibLibrary, to url: URL, encoding: String.Encoding = .utf8) throws {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        // Coordinated write, so an open document window notices and reloads.
        var err: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &err) { u in
            do { try TextEncodings.encode(BibWriter.write(lib, options: Preferences.writerOptions), as: encoding).write(to: u, options: .atomic) } catch { writeError = error }
        }
        if let e = err ?? writeError { throw e }
    }
}
