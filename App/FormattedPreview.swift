import SwiftUI
import BibCore

/// The editor's Preview tab: a formatted reference card in native type, with
/// the abstract, keywords and links (crossref-inherited values included).
struct FormattedPreview: View {
    let entry: BibEntry
    let library: BibLibrary
    let macros: MacroResolver

    var resolved: BibEntry { library.resolvingCrossref(entry).entry }

    var body: some View {
        let e = resolved
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(citationLine(e)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Text(e.citeKey).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                            Spacer()
                            Button("Copy Reference") { Pasteboard.copy(e.formattedReference(macros: macros)) }
                                .buttonStyle(.link).font(.caption)
                            Button("Copy \\cite") { Pasteboard.copy(Preferences.citation(for: [e.citeKey])) }
                                .buttonStyle(.link).font(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                }

                if let abs = e.string("abstract", macros: macros) {
                    section("Abstract") {
                        Text(TeX.toUnicode(abs)).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !e.keywords.isEmpty {
                    section("Keywords") {
                        FlowRow(items: e.keywords) { k in
                            Text(k).font(.caption).padding(.horizontal, 8).padding(.vertical, 3)
                                .background(.quaternary, in: Capsule())
                        }
                    }
                }
                if !e.linkedURLs.isEmpty {
                    section("Links") {
                        ForEach(e.linkedURLs, id: \.self) { u in
                            Link(destination: u) { Label(u.absoluteString, systemImage: "link").lineLimit(1).truncationMode(.middle) }
                        }
                    }
                }
                if let note = e.string("note", macros: macros) ?? e.string("annote", macros: macros) {
                    section("Note") { Text(TeX.toUnicode(note)).font(.callout).textSelection(.enabled) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }

    /// "Knuth, D. E. (1984). **Literate Programming.** *The Computer Journal*, 27(2), 97–111."
    func citationLine(_ e: BibEntry) -> AttributedString {
        let people = e.people(macros: macros)
        var authors: String
        switch people.count {
        case 0: authors = ""
        case 1: authors = people[0].abbreviated
        case 2: authors = "\(people[0].abbreviated) & \(people[1].abbreviated)"
        default:
            authors = people.count > 6 || people.last?.isOthers == true
                ? "\(people[0].abbreviated) et al."
                : people.dropLast().map(\.abbreviated).joined(separator: ", ") + ", & " + people.last!.abbreviated
        }
        var s = AttributedString()
        let year = e.year(macros: macros)
        if !authors.isEmpty { s += AttributedString(authors + " ") }
        if !year.isEmpty { s += AttributedString("(\(year)). ") } else if !authors.isEmpty { s += AttributedString(". ") }
        var title = AttributedString(e.title(macros: macros).isEmpty ? "Untitled" : e.title(macros: macros))
        title.font = .body.bold()
        s += title
        s += AttributedString(". ")
        let venue = e.venue(macros: macros)
        if !venue.isEmpty {
            var v = AttributedString(venue)
            v.font = .body.italic()
            s += v
            var rest = ""
            if let vol = e.string("volume", macros: macros) { rest += ", " + TeX.toUnicode(vol) }
            if let n = e.string("number", macros: macros) { rest += "(\(TeX.toUnicode(n)))" }
            if let p = e.string("pages", macros: macros) { rest += ", " + TeX.toUnicode(p) }
            s += AttributedString(rest + ".")
        }
        if let doi = e.string("doi", macros: .none) {
            var d = AttributedString(" https://doi.org/" + BibQuery.normalizedDOI(doi))
            d.foregroundColor = .accentColor
            s += d
        }
        return s
    }

    func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}

/// Wrapping row of small views (keyword chips).
struct FlowRow<Item: Hashable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    var body: some View {
        FlowLayout(spacing: 6) { ForEach(items, id: \.self) { content($0) } }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height); maxX = max(maxX, x)
        }
        return CGSize(width: min(maxX, width), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX, x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

/// The Preview tab: the built-in card, or one of your templates (Settings ▸ Templates),
/// like BibDesk's preview display templates.
struct TemplatedPreview: View {
    let entry: BibEntry
    let controller: DocumentController
    let macros: MacroResolver
    @AppStorage(Preferences.previewTemplate) private var style = "Default"

    var templates: [URL] { TemplateLibrary.customTemplates }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Style", selection: $style) {
                    Text("Reference Card").tag("Default")
                    if !templates.isEmpty { Divider() }
                    ForEach(templates, id: \.path) { Text($0.deletingPathExtension().lastPathComponent).tag($0.path) }
                }
                .fixedSize()
                Spacer()
                SettingsLink { Text("Edit Templates…") }.buttonStyle(.link).font(.caption)
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
            if style == "Default" || !FileManager.default.fileExists(atPath: style) {
                FormattedPreview(entry: entry, library: controller.lib, macros: macros)
            } else {
                let url = URL(fileURLWithPath: style)
                let out = TemplateLibrary.render(custom: url, entries: [entry], library: controller.lib, fileURL: controller.fileURL)
                ScrollView {
                    Text(TemplateLibrary.displayable(out, ext: url.pathExtension))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
            }
        }
    }
}
