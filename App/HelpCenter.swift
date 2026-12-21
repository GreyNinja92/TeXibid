import SwiftUI
import AppKit

/// BibStudio Help: topics written in Markdown (docs/help, bundled as "help"),
/// shown in a window with a topic sidebar and search.
@MainActor @Observable
final class HelpCenter {
    static let shared = HelpCenter()
    static let windowID = "help"

    struct Topic: Identifiable, Hashable {
        let id: String
        let title: String
        let icon: String
    }

    static let sections: [(title: String, topics: [Topic])] = [
        ("Getting Started", [
            Topic(id: "welcome", title: "Welcome to BibStudio", icon: "hand.wave"),
            Topic(id: "libraries", title: "Libraries and Saving", icon: "books.vertical"),
        ]),
        ("Adding References", [
            Topic(id: "adding-references", title: "Adding References", icon: "plus.circle"),
            Topic(id: "text-import", title: "New Publication from Text", icon: "text.cursor"),
            Topic(id: "web-and-search", title: "Web and Search Groups", icon: "globe"),
        ]),
        ("Editing", [
            Topic(id: "editing", title: "Editing a Publication", icon: "square.and.pencil"),
            Topic(id: "cite-keys", title: "Cite Keys", icon: "key"),
            Topic(id: "macros", title: "Macros", icon: "number"),
        ]),
        ("Organising", [
            Topic(id: "groups", title: "Groups", icon: "folder"),
            Topic(id: "searching", title: "Searching", icon: "magnifyingglass"),
            Topic(id: "find-replace", title: "Find and Replace", icon: "arrow.left.arrow.right"),
            Topic(id: "cleanup", title: "Cleaning Up a Library", icon: "sparkles"),
        ]),
        ("Files", [
            Topic(id: "files", title: "PDFs and Files", icon: "doc.richtext"),
        ]),
        ("Citing and Exporting", [
            Topic(id: "citing", title: "Citing in Your Writing", icon: "quote.opening"),
            Topic(id: "exporting", title: "Exporting and Printing", icon: "square.and.arrow.up"),
        ]),
        ("BibStudio and Your Mac", [
            Topic(id: "mac-integration", title: "BibStudio and macOS", icon: "macwindow"),
            Topic(id: "settings", title: "Settings", icon: "gearshape"),
            Topic(id: "updates", title: "Updating BibStudio", icon: "arrow.down.circle"),
        ]),
        ("Reference", [
            Topic(id: "shortcuts", title: "Keyboard Shortcuts", icon: "keyboard"),
            Topic(id: "bibdesk", title: "Coming from BibDesk", icon: "arrow.triangle.swap"),
            Topic(id: "troubleshooting", title: "Troubleshooting", icon: "wrench.and.screwdriver"),
        ]),
    ]

    static let allTopics = sections.flatMap(\.topics)

    var selection: String? = "welcome"
    var history: [String] = []
    private var cache: [String: String] = [:]

    func text(_ id: String) -> String {
        if let t = cache[id] { return t }
        let url = Bundle.main.url(forResource: id, withExtension: "md", subdirectory: "help")
        let t = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "# Not Found\n\nThis help page is missing."
        cache[id] = t
        return t
    }

    /// Topics whose title or text contain every word of `query`.
    func search(_ query: String) -> [Topic] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return Self.allTopics }
        return Self.allTopics.filter { t in
            let hay = (t.title + " " + text(t.id)).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    func show(_ id: String) {
        if let current = selection, current != id { history.append(current) }
        selection = id
    }

    func back() {
        if let last = history.popLast() { selection = last }
    }
}

/// Opens Help at a topic: Help menu items and the ? buttons in sheets.
struct HelpLink: View {
    let topic: String
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button {
            HelpCenter.shared.show(topic)
            openWindow(id: HelpCenter.windowID)
        } label: {
            Image(systemName: "questionmark")
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .controlSize(.small)
        .help("Help: \(HelpCenter.allTopics.first { $0.id == topic }?.title ?? "BibStudio Help")")
        .accessibilityLabel("Help")
    }
}

/// The Help menu.
struct HelpCommands: View {
    @Environment(\.openWindow) private var openWindow

    func open(_ id: String) {
        HelpCenter.shared.show(id)
        openWindow(id: HelpCenter.windowID)
    }

    var body: some View {
        Button("BibStudio Help") { open("welcome") }
            .keyboardShortcut("?", modifiers: .command)
        Button("Keyboard Shortcuts") { open("shortcuts") }
        Button("Coming from BibDesk") { open("bibdesk") }
        Divider()
        Button("Release Notes") {
            NSWorkspace.shared.open(URL(string: "https://github.com/GreyNinja92/BibStudio/releases")!)
        }
        Button("Report an Issue…") {
            NSWorkspace.shared.open(URL(string: "https://github.com/GreyNinja92/BibStudio/issues/new/choose")!)
        }
    }
}

/// The Help window.
struct HelpView: View {
    @Bindable private var help = HelpCenter.shared
    @State private var query = ""

    var body: some View {
        NavigationSplitView {
            let results = help.search(query)
            List(selection: Binding(get: { help.selection }, set: { if let id = $0 { help.show(id) } })) {
                if query.isEmpty {
                    ForEach(HelpCenter.sections, id: \.title) { section in
                        Section(section.title) {
                            ForEach(section.topics) { t in Label(t.title, systemImage: t.icon).tag(t.id) }
                        }
                    }
                } else {
                    Section(results.isEmpty ? "No Results" : "\(results.count) Result\(results.count == 1 ? "" : "s")") {
                        ForEach(results) { t in Label(t.title, systemImage: t.icon).tag(t.id) }
                    }
                }
            }
            .searchable(text: $query, placement: .sidebar, prompt: "Search Help")
            .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 300)
        } detail: {
            if let id = help.selection {
                ScrollView {
                    HelpPage(markdown: help.text(id), highlight: query) { url in
                        if url.scheme == "bibstudio-help", let topic = url.host() ?? url.pathComponents.last {
                            help.show(topic)
                        } else {
                            NSWorkspace.shared.open(url)
                        }
                    }
                        .frame(maxWidth: 680, alignment: .leading)
                        .padding(.horizontal, 32)
                        .padding(.vertical, 24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(id)
                .navigationTitle(HelpCenter.allTopics.first { $0.id == id }?.title ?? "BibStudio Help")
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button { help.back() } label: { Label("Back", systemImage: "chevron.left") }
                            .disabled(help.history.isEmpty)
                            .keyboardShortcut("[", modifiers: .command)
                    }
                }
            } else {
                ContentUnavailableView("BibStudio Help", systemImage: "questionmark.circle", description: Text("Choose a topic."))
            }
        }
        .frame(minWidth: 820, minHeight: 560)
    }
}

/// Renders a help page: headings, paragraphs, bullet and numbered lists, tables,
/// code blocks and > tips. Inline Markdown (bold, code, links) is kept.
struct HelpPage: View {
    let markdown: String
    var highlight = ""
    var onLink: (URL) -> Void = { NSWorkspace.shared.open($0) }

    enum Block: Hashable {
        case heading(Int, String)
        case paragraph(String)
        case bullets([String])
        case numbered([String])
        case table([[String]])
        case code(String)
        case tip(String)
    }

    var blocks: [Block] {
        var blocks: [Block] = []
        var para: [String] = []
        var list: [String] = []
        var listNumbered = false
        var table: [[String]] = []
        var code: [String]? = nil
        var tip: [String] = []

        func flush() {
            if !para.isEmpty { blocks.append(.paragraph(para.joined(separator: " "))); para = [] }
            if !list.isEmpty { blocks.append(listNumbered ? .numbered(list) : .bullets(list)); list = [] }
            if !table.isEmpty { blocks.append(.table(table)); table = [] }
            if !tip.isEmpty { blocks.append(.tip(tip.joined(separator: " "))); tip = [] }
        }

        for raw in markdown.components(separatedBy: .newlines) {
            if var c = code {
                if raw.hasPrefix("```") { blocks.append(.code(c.joined(separator: "\n"))); code = nil } else { c.append(raw); code = c }
                continue
            }
            let line = raw.trimmingCharacters(in: .whitespaces)
            if raw.hasPrefix("```") { flush(); code = []; continue }
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("#") {
                flush()
                let level = line.prefix { $0 == "#" }.count
                blocks.append(.heading(level, line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
            } else if line.hasPrefix("|") {
                if table.isEmpty { flush() }
                let cells = line.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                if !cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { table.append(cells) }
            } else if line.hasPrefix("> ") || line == ">" {
                if tip.isEmpty { flush() }
                tip.append(String(line.dropFirst(line == ">" ? 1 : 2)))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                if list.isEmpty || listNumbered { flush(); listNumbered = false }
                list.append(String(line.dropFirst(2)))
            } else if let r = line.range(of: #"^\d+\. "#, options: .regularExpression) {
                if list.isEmpty || !listNumbered { flush(); listNumbered = true }
                list.append(String(line[r.upperBound...]))
            } else if !list.isEmpty && raw.hasPrefix("  ") {
                list[list.count - 1] += " " + line          // continuation of a list item
            } else if !tip.isEmpty {
                tip.append(line)
            } else {
                if !list.isEmpty || !table.isEmpty { flush() }
                para.append(line)
            }
        }
        if let c = code { blocks.append(.code(c.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
    }

    @ViewBuilder func view(for block: Block) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inline(text))
                .font(level == 1 ? .largeTitle.weight(.bold) : level == 2 ? .title2.weight(.semibold) : .headline)
                .padding(.top, level == 1 ? 0 : 8)
        case .paragraph(let text):
            richText(text)
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 8) {
                        Text("•").foregroundStyle(.secondary)
                        richText(item)
                    }
                }
            }
        case .numbered(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 18, alignment: .trailing)
                        richText(item)
                    }
                }
            }
        case .table(let rows):
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(inline(cell))
                                .fontWeight(r == 0 ? .semibold : .regular)
                                .foregroundStyle(r == 0 ? .secondary : .primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 6)
                        }
                    }
                    if r < rows.count - 1 { Divider().gridCellUnsizedAxes(.horizontal) }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        case .code(let text):
            Text(text)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
        case .tip(let text):
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lightbulb.fill").foregroundStyle(.yellow)
                richText(text)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.yellow.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.yellow.opacity(0.3)))
        }
    }

    /// Text with links goes through AppKit, whose link clicks are dependable.
    @ViewBuilder func richText(_ s: String) -> some View {
        if s.contains("](") {
            LinkText(attributed: inline(s), onLink: onLink)
        } else {
            Text(inline(s)).fixedSize(horizontal: false, vertical: true).lineSpacing(2)
        }
    }

    /// Inline Markdown, with the search words highlighted.
    func inline(_ s: String) -> AttributedString {
        var a = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
        for word in highlight.lowercased().split(separator: " ") where word.count >= 2 {
            var start = a.startIndex
            while start < a.endIndex, let r = a[start...].range(of: word, options: .caseInsensitive) {
                a[r].backgroundColor = Color.yellow.opacity(0.35)
                start = r.upperBound
            }
        }
        return a
    }
}

/// Help text containing links to other topics. Links are not URLs: each one
/// carries its topic in a private attribute, and clicks are handled here, so
/// nothing is ever passed to macOS to open.
struct LinkText: NSViewRepresentable {
    let attributed: AttributedString
    let onLink: (URL) -> Void

    func makeNSView(context: Context) -> HelpTextView {
        let tv = HelpTextView(usingTextLayoutManager: false)
        tv.isEditable = false
        tv.isSelectable = false
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        return tv
    }

    func updateNSView(_ tv: HelpTextView, context: Context) {
        tv.onLink = onLink
        tv.textStorage?.setAttributedString(Self.appKit(attributed))
        tv.window?.invalidateCursorRects(for: tv)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView tv: HelpTextView, context: Context) -> CGSize? {
        let width = min(proposal.width ?? 600, 10_000)
        let rect = Self.appKit(attributed).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                                        options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: width, height: ceil(rect.height) + 1)
    }

    /// Fonts for Markdown's bold, italic and code (AppKit doesn't read them from
    /// intents), and link styling without a .link attribute.
    static func appKit(_ a: AttributedString) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let base = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 2
        for run in a.runs {
            let text = String(a[run.range].characters)
            var font = base
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.code) { font = .monospacedSystemFont(ofSize: base.pointSize - 1, weight: .regular) }
                var traits: NSFontDescriptor.SymbolicTraits = []
                if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
                if intent.contains(.emphasized) { traits.insert(.italic) }
                if !traits.isEmpty { font = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: font.pointSize) ?? font }
            }
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: para]
            if let link = run.link {
                attrs[HelpTextView.topicKey] = link.absoluteString
                attrs[.foregroundColor] = NSColor.linkColor
            }
            if run.swiftUI.backgroundColor != nil { attrs[.backgroundColor] = NSColor.systemYellow.withAlphaComponent(0.35) }
            out.append(NSAttributedString(string: text, attributes: attrs))
        }
        return out
    }
}

/// Finds the link under a click and reports it; shows a pointing hand over links.
final class HelpTextView: NSTextView {
    static let topicKey = NSAttributedString.Key("BibStudioHelpTopic")
    var onLink: ((URL) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The link target at a point in the view, if the point is on a link's text.
    func link(at point: NSPoint) -> (String, NSRange)? {
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let p = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        var fraction: CGFloat = 0
        let glyph = lm.glyphIndex(for: p, in: tc, fractionOfDistanceThroughGlyph: &fraction)
        guard lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc).contains(p) else { return nil }
        let index = lm.characterIndexForGlyph(at: glyph)
        guard index < storage.length else { return nil }
        var range = NSRange()
        guard let target = storage.attribute(Self.topicKey, at: index, effectiveRange: &range) as? String else { return nil }
        return (target, range)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let (target, _) = link(at: point), let url = URL(string: target) {
            onLink?(url)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage else { return }
        storage.enumerateAttribute(Self.topicKey, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value != nil else { return }
            let glyphs = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            lm.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: tc) { rect, _ in
                self.addCursorRect(rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y), cursor: .pointingHand)
            }
        }
    }
}
