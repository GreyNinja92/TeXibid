import Foundation
import FoundationModels
import BibCore

/// Turns free-text references ("Knuth, D. E. (1984). Literate programming.
/// The Computer Journal, 27(2), 97–111.") into BibTeX entries with Apple's
/// on-device language model. This modernizes BibDesk's text-import window:
/// no network, nothing leaves the Mac.
@Generable(description: "One bibliographic reference")
struct ParsedReference {
    @Guide(description: "BibTeX entry type", .anyOf(["article", "book", "inproceedings", "incollection", "inbook", "phdthesis", "mastersthesis", "techreport", "misc", "online", "proceedings", "unpublished", "manual"]))
    var type: String
    @Guide(description: "Authors, each as 'Last, First'. Empty if none.")
    var authors: [String]
    @Guide(description: "Editors, each as 'Last, First'. Empty if none.")
    var editors: [String]
    @Guide(description: "Title without surrounding quotes")
    var title: String
    @Guide(description: "Journal name for articles, else empty")
    var journal: String
    @Guide(description: "Book or proceedings title for chapters and conference papers, else empty")
    var booktitle: String
    @Guide(description: "Four-digit year, or empty")
    var year: String
    var volume: String
    var number: String
    @Guide(description: "Page range like 97-111, or empty")
    var pages: String
    var publisher: String
    @Guide(description: "City of publication, or empty")
    var address: String
    @Guide(description: "University or institution for theses and reports, else empty")
    var institution: String
    @Guide(description: "DOI without https://doi.org/, or empty")
    var doi: String
    @Guide(description: "URL if one is given, else empty")
    var url: String
}

@Generable(description: "All references found in the text")
struct ParsedReferences {
    @Guide(description: "One item per distinct reference, in order")
    var references: [ParsedReference]
}

enum SmartCitationParser {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static var unavailableReason: String {
        switch SystemLanguageModel.default.availability {
        case .available: return ""
        case .unavailable(.deviceNotEligible): return "This Mac doesn’t support Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in System Settings to parse free-text citations."
        case .unavailable(.modelNotReady): return "The on-device model is still downloading. Try again later."
        case .unavailable: return "The on-device model is unavailable."
        }
    }

    static func parse(_ text: String) async throws -> [BibEntry] {
        let session = LanguageModelSession(instructions: """
            You extract bibliographic references from text such as reference lists, \
            copied citations or web page snippets. Copy values exactly as written; \
            never invent missing information — leave a field empty instead.
            """)
        let response = try await session.respond(to: "Extract every reference from this text:\n\n\(text)", generating: ParsedReferences.self)
        return response.content.references.map(entry)
    }

    static func entry(_ r: ParsedReference) -> BibEntry {
        var e = BibEntry(type: r.type.isEmpty ? "misc" : r.type, citeKey: "")
        if !r.authors.isEmpty { e.set("author", string: r.authors.joined(separator: " and ")) }
        if !r.editors.isEmpty { e.set("editor", string: r.editors.joined(separator: " and ")) }
        let fields: [(String, String)] = [
            ("title", r.title), ("journal", r.journal), ("booktitle", r.booktitle), ("year", r.year),
            ("volume", r.volume), ("number", r.number),
            ("pages", r.pages.replacingOccurrences(of: #"(\d)\s*[-–—]+\s*(\d)"#, with: "$1--$2", options: .regularExpression)),
            ("publisher", r.publisher), ("address", r.address),
            (r.type.contains("thesis") ? "school" : "institution", r.institution),
            ("doi", r.doi), ("url", r.url),
        ]
        for (name, value) in fields {
            let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { e.set(name, string: v) }
        }
        return e
    }
}
