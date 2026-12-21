import AppKit
import BibCore

/// Built-in templates (BibDesk's own) plus user templates from
/// ~/Library/Application Support/BibStudio/Templates and BibDesk's folder.
enum TemplateLibrary {
    enum BuiltIn { case html, rss, text, rtf, cite }

    static func resource(_ name: String) -> String {
        let parts = name.split(separator: ".")
        guard let url = Bundle.main.url(forResource: String(parts[0]), withExtension: String(parts[1])),
              let s = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return s
    }

    static func render(_ kind: BuiltIn, entries: [BibEntry], library: BibLibrary, fileURL: URL?) -> String {
        switch kind {
        case .html:
            let doc = TemplateDocument(entries: entries, library: library, fileURL: fileURL,
                                       itemTemplate: resource("htmlItemExportTemplate.html"), escaping: .html)
            // Inline the stylesheet so the exported file stands alone.
            let css = resource("htmlExportStyleSheet.css")
            let page = resource("htmlExportTemplate.html")
                .replacingOccurrences(of: #"<link rel="stylesheet" href="htmlExportStyleSheet.css" />"#, with: "<style>\n\(css)\n</style>")
            return BibTemplate(page, escaping: .html).render(.document(doc))
        case .rss:
            let doc = TemplateDocument(entries: entries, library: library, fileURL: fileURL, escaping: .html)
            return BibTemplate(resource("rssExportTemplate.rss"), escaping: .html).render(.document(doc))
        case .text:
            let doc = TemplateDocument(entries: entries, library: library, fileURL: fileURL)
            return BibTemplate(resource("textServiceTemplate.txt")).render(.document(doc))
        case .rtf:
            let doc = TemplateDocument(entries: entries, library: library, fileURL: fileURL, escaping: .rtf)
            return BibTemplate(resource("rtfExportTemplate.rtf"), escaping: .rtf).render(.document(doc))
        case .cite:
            let doc = TemplateDocument(entries: entries, library: library, fileURL: fileURL)
            return BibTemplate(resource("citeServiceTemplate.txt")).render(.document(doc))
        }
    }

    static func render(custom url: URL, entries: [BibEntry], library: BibLibrary, fileURL: URL?) -> String {
        let source = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let escaping: BibTemplate.Escaping
        switch url.pathExtension.lowercased() {
        case "html", "htm", "xml", "rss", "atom": escaping = .html
        case "rtf": escaping = .rtf
        default: escaping = .none
        }
        // BibDesk item templates: "<name> item.<ext>" next to the main template.
        let itemURL = url.deletingLastPathComponent().appendingPathComponent(url.deletingPathExtension().lastPathComponent + " item." + url.pathExtension)
        let item = try? String(contentsOf: itemURL, encoding: .utf8)
        let doc = TemplateDocument(entries: entries, library: library, fileURL: fileURL, itemTemplate: item, escaping: escaping)
        return BibTemplate(source, escaping: escaping).render(.document(doc))
    }

    static var userTemplateFolders: [URL] {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return [support.appendingPathComponent("BibStudio/Templates"), support.appendingPathComponent("BibDesk/Templates")]
    }

    /// Templates BibDesk installs in its own folder; BibStudio bundles the useful ones as
    /// built-in formats, so these copies aren't listed again.
    static let bibDeskStockTemplates: Set<String> = [
        "citeServiceTemplate", "docExportTemplate", "htmlExportStyleSheet", "htmlExportTemplate", "htmlItemExportTemplate",
        "rssExportTemplate", "rtfExportTemplate", "rtfPreviewTemplate", "rtfServiceTemplate", "rtfdExportTemplate", "textServiceTemplate",
    ]
    static let supportedExtensions: Set<String> = ["html", "htm", "xml", "rss", "atom", "rtf", "txt", "tex", "bib", "ris", "csv", "md", "json"]

    /// User templates that can be used on their own: not BibDesk's stock copies, not
    /// stylesheets or binary formats, and not item / per-type companions
    /// ("<template> item.ext", "<template> book.ext").
    static var customTemplates: [URL] {
        let files = userTemplateFolders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
        }
        let bases = Set(files.map { $0.deletingPathExtension().lastPathComponent })
        return files.filter { url in
            let base = url.deletingPathExtension().lastPathComponent
            guard !url.lastPathComponent.hasPrefix("."), supportedExtensions.contains(url.pathExtension.lowercased()) else { return false }
            if bibDeskStockTemplates.contains(base) { return false }
            if let space = base.firstIndex(of: " "), bases.contains(String(base[..<space])) || bibDeskStockTemplates.contains(String(base[..<space])) { return false }
            if base.lowercased().contains("item") { return false }
            return true
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Where new templates go.
    static var templateFolder: URL { userTemplateFolders[0] }

    /// Every file in the template folders, item and per-type companions included.
    static var allTemplateFiles: [URL] {
        userTemplateFolders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { !$0.lastPathComponent.hasPrefix(".") && supportedExtensions.union(["css"]).contains($0.pathExtension.lowercased()) }
        }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// Starting points for new templates (BibDesk's own, with the stylesheet inlined).
    enum Starter: String, CaseIterable, Identifiable {
        case html = "HTML (BibDesk default)", text = "Plain text", rtf = "Rich text (RTF)", markdown = "Markdown list"
        var id: String { rawValue }
        var ext: String { switch self { case .html: "html"; case .text: "txt"; case .rtf: "rtf"; case .markdown: "md" } }
        /// Main template and optional item template.
        var sources: (main: String, item: String?) {
            switch self {
            case .html:
                let css = TemplateLibrary.resource("htmlExportStyleSheet.css")
                let page = TemplateLibrary.resource("htmlExportTemplate.html")
                    .replacingOccurrences(of: #"<link rel="stylesheet" href="htmlExportStyleSheet.css" />"#, with: "<style>\n\(css)\n</style>")
                return (page, TemplateLibrary.resource("htmlItemExportTemplate.html"))
            case .text: return (TemplateLibrary.resource("textServiceTemplate.txt"), nil)
            case .rtf: return (TemplateLibrary.resource("rtfExportTemplate.rtf"), nil)
            case .markdown:
                return ("<$publications>- **<$fields.Title.stringByRemovingTeX/>** — <$authors.name.@componentsJoinedByCommaAndAnd/> (<$fields.Year/>)<$fields.Journal?>, *<$fields.Journal.stringByRemovingTeX/>*</$fields.Journal?>. `<$citeKey/>`\n</$publications>", nil)
            }
        }
    }

    /// Creates a template from a starter; returns the main file.
    static func create(_ starter: Starter, name: String) throws -> URL {
        try FileManager.default.createDirectory(at: templateFolder, withIntermediateDirectories: true)
        var base = name.isEmpty ? "My Template" : name
        var n = 2
        while FileManager.default.fileExists(atPath: templateFolder.appendingPathComponent("\(base).\(starter.ext)").path) {
            base = "\(name.isEmpty ? "My Template" : name) \(n)"; n += 1
        }
        let main = templateFolder.appendingPathComponent("\(base).\(starter.ext)")
        try starter.sources.main.write(to: main, atomically: true, encoding: .utf8)
        if let item = starter.sources.item {
            try item.write(to: templateFolder.appendingPathComponent("\(base) item.\(starter.ext)"), atomically: true, encoding: .utf8)
        }
        return main
    }

    /// A template's output for display: HTML and RTF rendered, anything else as text.
    static func displayable(_ output: String, ext: String) -> AttributedString {
        let e = ext.lowercased()
        if ["html", "htm", "xml", "rss", "atom"].contains(e), let data = output.data(using: .utf8),
           let ns = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil),
           var a = try? AttributedString(ns, including: \.appKit) {
            if e != "html" && e != "htm" { return AttributedString(output) }
            a.foregroundColor = nil
            return a
        }
        if e == "rtf", let data = output.data(using: .utf8),
           let ns = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil),
           let a = try? AttributedString(ns, including: \.appKit) {
            return a
        }
        return AttributedString(output)
    }

    /// Formatted references only (no page title), one paragraph each, from the
    /// HTML item template: what the rich-text bibliography service returns.
    static func richReferences(_ entries: [BibEntry], library: BibLibrary, fileURL: URL?) -> NSAttributedString? {
        let doc = TemplateDocument(entries: entries, library: library, fileURL: fileURL, escaping: .html)
        let item = BibTemplate(resource("htmlItemExportTemplate.html"), escaping: .html)
        let body = entries.enumerated().map { i, e in "<div style=\"margin-bottom: 8px\">" + item.render(.publication(e, index: i + 1, doc: doc)) + "</div>" }.joined()
        let html = "<html><body style=\"font-family: -apple-system, Helvetica; font-size: 13px\">\(body)</body></html>"
        guard let data = html.data(using: .utf8) else { return nil }
        return try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
    }

    /// Formatted preview of one entry as an attributed string (rendered from the HTML template).
    static func preview(_ entry: BibEntry, library: BibLibrary, fileURL: URL?) -> AttributedString {
        let doc = TemplateDocument(entries: [entry], library: library, fileURL: fileURL, escaping: .html)
        let html = "<div style=\"font-family: -apple-system; font-size: 13px\">" + BibTemplate(resource("htmlItemExportTemplate.html"), escaping: .html).render(.publication(entry, index: 1, doc: doc)) + "</div>"
        guard let data = html.data(using: .utf8),
              let ns = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil),
              var a = try? AttributedString(ns, including: \.appKit) else { return AttributedString(entry.formattedReference(macros: library.macroResolver)) }
        a.foregroundColor = nil
        return a
    }
}

enum Pasteboard {
    @MainActor static func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    /// Copies HTML as rich text (with a plain-text fallback).
    @MainActor static func copyHTML(_ html: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let data = html.data(using: .utf8),
           let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil) {
            pb.writeObjects([attr])
            pb.setString(html, forType: .html)
        } else {
            pb.setString(html, forType: .string)
        }
    }

    @MainActor static func copyPDF(_ url: URL) {
        guard let data = try? Data(contentsOf: url) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(data, forType: .pdf)
    }
}
