import Foundation
import QuickLookUI
import UniformTypeIdentifiers
import BibCore

/// Quick Look preview for .bib files (replaces BibDesk's QuickLook-BibDesk plugin):
/// a readable table of the publications in the file.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let data = try Data(contentsOf: request.fileURL)
        let result = BibParser.parse(TextEncodings.decode(data).text)
        let html = Self.html(result.library, fileName: request.fileURL.lastPathComponent, issues: result.issues.count)
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 900, height: 1000)) { _ in Data(html.utf8) }
    }

    static func html(_ lib: BibLibrary, fileName: String, issues: Int) -> String {
        let m = lib.macroResolver
        func x(_ s: String) -> String { ReferenceExporter.xmlEscape(s) }
        var rows = ""
        for e in lib.entries.prefix(2000) {
            rows += "<tr><td class=k>\(x(e.citeKey))</td><td><b>\(x(e.title(macros: m)))</b><br><span class=a>\(x(e.people(macros: m).map(\.abbreviated).joined(separator: "; ")))</span>"
            let venue = [e.venue(macros: m), e.year(macros: m)].filter { !$0.isEmpty }.joined(separator: ", ")
            if !venue.isEmpty { rows += "<br><i>\(x(venue))</i>" }
            rows += "</td><td class=t>\(x(BibEntryType.label(for: e.type)))</td></tr>\n"
        }
        let more = lib.entryCount > 2000 ? "<p>…and \(lib.entryCount - 2000) more.</p>" : ""
        let warn = issues > 0 ? " · \(issues) parse issue\(issues == 1 ? "" : "s")" : ""
        return """
        <!doctype html><html><head><meta charset="utf-8"><style>
        :root { color-scheme: light dark; }
        body { font: 13px -apple-system, sans-serif; margin: 20px; }
        h1 { font-size: 17px; margin: 0 0 4px; } .sub { color: #888; margin-bottom: 14px; }
        table { border-collapse: collapse; width: 100%; }
        td { padding: 6px 8px; border-bottom: 1px solid rgba(128,128,128,.2); vertical-align: top; }
        .k { font: 12px ui-monospace, monospace; white-space: nowrap; color: #888; }
        .a { color: #666; } .t { color: #888; white-space: nowrap; }
        </style></head><body>
        <h1>\(x(fileName))</h1><div class=sub>\(lib.entryCount) publication\(lib.entryCount == 1 ? "" : "s")\(warn)</div>
        <table>\(rows)</table>\(more)</body></html>
        """
    }
}
