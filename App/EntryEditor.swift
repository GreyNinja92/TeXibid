import SwiftUI
import AppKit
import PDFKit
import QuickLook
import UniformTypeIdentifiers
import BibCore

struct EntryEditor: View {
    let controller: DocumentController
    let entryID: UUID
    let isDuplicateKey: Bool

    enum Tab: String, CaseIterable, Identifiable {
        case fields = "Fields", bibtex = "BibTeX", file = "File", preview = "Preview", tex = "TeX"
        var id: String { rawValue }
    }

    @SceneStorage("EntryEditorTab") private var tab: Tab = .fields
    /// Fields the user added that have no value yet (empty fields aren't stored).
    @State private var pendingFields: [String] = []
    @State private var quickLookURL: URL?
    @State private var showFileImporter = false
    @State private var fileDropTargeted = false
    @AppStorage(Preferences.editorFontSize) private var editorFontSize = 13.0
    @AppStorage(Preferences.editorFontName) private var editorFontName = ""
    @AppStorage(Preferences.pathDisplay) private var pathDisplay = "relative"

    var lib: BibLibrary { controller.lib }
    var entry: BibEntry { lib.entry(id: entryID) ?? BibEntry(type: "misc", citeKey: "") }
    var macros: MacroResolver { controller.index.macros }
    var settings: FieldSettings { controller.index.settings }
    var parent: BibEntry? { lib.crossrefParent(of: entry) }

    func edit(_ body: (inout BibEntry) -> Void) { controller.edit(entryID, body) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("View", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal)
            .padding(.bottom, 8)
            Divider()
            switch tab {
            case .fields: fieldsForm.font(Preferences.font(family: editorFontName, size: editorFontSize))
            case .bibtex:
                RawBibTeXEditor(entry: entry) { parsed in
                    edit { e in e.type = parsed.type; e.citeKey = parsed.citeKey; e.fields = parsed.fields }
                }
            case .file: filePreview
            case .preview: TemplatedPreview(entry: entry, controller: controller, macros: macros)
            case .tex: TeXPreviewPane(controller: controller, entries: [entry])
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .quickLookPreview($quickLookURL)
    }

    // MARK: Header

    var header: some View {
        let resolved = lib.resolvingCrossref(entry, settings: settings).entry
        return VStack(alignment: .leading, spacing: 4) {
            Text(resolved.title(macros: macros).isEmpty ? "Untitled" : resolved.title(macros: macros))
                .font(.title3.weight(.semibold))
                .lineLimit(3)
                .textSelection(.enabled)
            let people = resolved.people(macros: macros)
            if !people.isEmpty {
                Text(people.map(\.displayName).joined(separator: ", ")).foregroundStyle(.secondary).lineLimit(2)
            }
            let venueLine = [resolved.venue(macros: macros), resolved.year(macros: macros)].filter { !$0.isEmpty }.joined(separator: " · ")
            if !venueLine.isEmpty { Text(venueLine).font(.callout).foregroundStyle(.tertiary).italic() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }

    // MARK: Fields

    var fieldsForm: some View {
        Form {
            Section {
                Picker("Type", selection: Binding(get: { entry.normalizedType }, set: { t in edit { $0.type = t } })) {
                    ForEach(BibEntryType.all) { Text($0.label).tag($0.name) }
                    if BibEntryType.named(entry.type) == nil {
                        Text(BibEntryType.label(for: entry.type)).tag(entry.normalizedType)
                    }
                }
                LabeledContent("Cite Key") {
                    HStack(spacing: 6) {
                        CommitTextField("cite key", value: entry.citeKey, monospaced: true) { new in
                            let key = new.trimmingCharacters(in: .whitespaces)
                            if !key.isEmpty { edit { $0.citeKey = key } }
                        }
                        if isDuplicateKey {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("Another publication uses this cite key")
                        }
                        Button { controller.mutate { $0.generateCiteKeys(for: [entryID]) } } label: { Image(systemName: "wand.and.stars") }
                            .buttonStyle(.borderless).help("Generate cite key from format (⌘K)")
                    }
                }
                LabeledContent("Crossref") {
                    HStack(spacing: 6) {
                        CommitTextField("parent cite key", value: entry.string("crossref", macros: .none) ?? "", monospaced: true,
                                        suggestions: { lib.entries.filter { ["proceedings", "book", "collection", "periodical"].contains($0.normalizedType) }.map(\.citeKey) }) { new in
                            edit { $0.set("crossref", string: new.isEmpty ? nil : new) }
                        }
                        if let parent {
                            Button { controller.session.sidebar = .all; controller.select([parent.id]) } label: { Image(systemName: "arrow.up.forward.square") }
                                .buttonStyle(.borderless).help("Select parent “\(parent.citeKey)”")
                        } else if entry.hasField("crossref") {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("No publication has this cite key")
                        }
                    }
                }
            }

            Section("Fields") {
                let type = BibEntryType.named(entry.type)
                let shown = entry.orderedFieldNames.filter { $0.lowercased() != "crossref" }
                let names = shown + pendingFields.filter { p in !shown.contains { $0.lowercased() == p.lowercased() } }
                ForEach(names, id: \.self) { name in
                    FieldEditorRow(
                        name: name,
                        value: entry.value(name),
                        inherited: entry.value(name) == nil ? parent?.value(name) : nil,
                        inheritedFrom: parent?.citeKey,
                        isRequired: type?.required.contains(name.lowercased()) ?? false,
                        macros: macros,
                        kind: settings.kind(of: name),
                        suggestions: { suggestions(for: name) },
                        onCommit: { v in edit { $0.set(name, v) } },
                        onSelectKey: { key in
                            if let e = lib.entry(citeKey: key) { controller.session.sidebar = .all; controller.select([e.id]) }
                        }
                    )
                }
                AddFieldMenu(existing: Set(names.map { $0.lowercased() }), allFields: controller.index.allFieldNames) { name in
                    pendingFields.append(name)
                }
            }

            filesSection
            linksSection
            childrenSection
            notesSection

            if entry.dateAdded != nil || entry.dateModified != nil {
                Section {
                    if let d = entry.dateAdded { LabeledContent("Added", value: d.formatted(date: .abbreviated, time: .shortened)) }
                    if let d = entry.dateModified { LabeledContent("Modified", value: d.formatted(date: .abbreviated, time: .shortened)) }
                }
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// Completion values from the library for fields people reuse (BibDesk's completion server).
    func suggestions(for name: String) -> [String] {
        let n = name.lowercased()
        let reusable: Set<String> = ["journal", "booktitle", "publisher", "address", "series", "school", "institution", "organization",
                                     "keywords", "author", "editor", "howpublished", "type", "language"]
        guard reusable.contains(n) || settings.kind(of: name) == .person else { return [] }
        return controller.index.fieldGroups(BibWriter.formatName(name, .capitalized)).sorted { $0.ids.count > $1.ids.count }.prefix(200).map(\.value)
    }

    // MARK: Files & links

    /// BibDesk's path display styles: the file's location as stored (relative to
    /// the library), its full path, or nothing beyond the name.
    static func displayPath(_ file: LinkedFile, url: URL?, style: String) -> String? {
        switch style {
        case "name": return nil
        case "full": return url.map { ($0.path as NSString).abbreviatingWithTildeInPath }
        default: return file.relativePath
        }
    }

    var filesSection: some View {
        Section {
            ForEach(entry.linkedFiles) { file in
                let url = file.resolvedURL(relativeTo: controller.baseDirectory)
                HStack(spacing: 8) {
                    Image(nsImage: url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(systemSymbolName: "questionmark.folder", accessibilityDescription: nil)!)
                        .resizable().frame(width: 20, height: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(file.displayName).lineLimit(1)
                            if let url, SkimNotes.hasNotes(at: url) {
                                Image(systemName: "note.text").font(.caption).foregroundStyle(.yellow).help("Has Skim notes")
                            }
                        }
                        if url == nil {
                            Text("Missing — \(file.relativePath ?? "")")
                                .font(.caption).foregroundStyle(.red).lineLimit(1).truncationMode(.middle)
                        } else if let shown = Self.displayPath(file, url: url, style: pathDisplay) {
                            Text(shown).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                .help(url?.path ?? "")
                        }
                    }
                    Spacer()
                    if let url {
                        Button { quickLookURL = url } label: { Image(systemName: "eye") }
                            .buttonStyle(.borderless).help("Quick Look")
                        Button { NSWorkspace.shared.open(url) } label: { Image(systemName: "arrow.up.forward.app") }
                            .buttonStyle(.borderless).help("Open")
                        Menu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            Button("AutoFile") { controller.autoFile(ids: [entryID]) }
                            Button("Copy Path") { Pasteboard.copy(url.path) }
                        } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                    Button { edit { $0.removeLinkedFile(file) } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).help("Remove link (the file is not deleted)")
                }
            }
            HStack {
                Button("Attach File…") { showFileImporter = true }
                if !entry.linkedURLs.isEmpty {
                    Button("Download PDF") { controller.session.selection = [entryID]; controller.downloadURLs() }
                }
            }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { attach(urls) }
            }
        } header: {
            Text("Files")
        } footer: {
            Text("Drop files here to attach them.").font(.caption).foregroundStyle(.tertiary)
        }
        .dropDestination(for: URL.self) { urls, _ in attach(urls); return true } isTargeted: { fileDropTargeted = $0 }
        .listRowBackground(fileDropTargeted ? Color.accentColor.opacity(0.15) : nil)
    }

    func attach(_ urls: [URL]) {
        edit { e in for u in urls where u.isFileURL { e.attachFile(u, relativeTo: controller.baseDirectory) } }
        if Preferences.defaults.bool(forKey: Preferences.autoFileOnAttach) { controller.autoFile(ids: [entryID]) }
    }

    @ViewBuilder var linksSection: some View {
        let urls = entry.linkedURLs
        if !urls.isEmpty {
            Section("Links") {
                ForEach(urls, id: \.self) { url in
                    HStack {
                        Link(destination: url) { Label(url.absoluteString, systemImage: "link").lineLimit(1).truncationMode(.middle) }
                        Spacer()
                        Button { Pasteboard.copy(url.absoluteString) } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless).help("Copy URL")
                    }
                }
            }
        }
    }

    @ViewBuilder var childrenSection: some View {
        let children = (controller.index.crossrefChildren[entry.citeKey.lowercased()] ?? []).compactMap { lib.entry(id: $0) }
        if !children.isEmpty {
            Section("Cited by Crossref") {
                ForEach(children) { c in
                    Button { controller.select([c.id]) } label: {
                        HStack { Text(c.citeKey).font(.system(.body, design: .monospaced)); Text(c.title(macros: macros)).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder var notesSection: some View {
        let notes = entry.linkedFiles.compactMap { $0.resolvedURL(relativeTo: controller.baseDirectory) }.compactMap(SkimNotes.textNotes)
        if !notes.isEmpty {
            Section("Skim Notes") {
                Text(notes.joined(separator: "\n\n")).font(.callout).textSelection(.enabled)
            }
        }
    }

    // MARK: File preview

    @ViewBuilder var filePreview: some View {
        if let url = entry.linkedFiles.lazy.compactMap({ $0.resolvedURL(relativeTo: controller.baseDirectory) }).first {
            if url.pathExtension.lowercased() == "pdf" {
                PDFKitView(url: url)
            } else {
                ContentUnavailableView {
                    Label(url.lastPathComponent, systemImage: "doc")
                } actions: {
                    Button("Quick Look") { quickLookURL = url }
                    Button("Open") { NSWorkspace.shared.open(url) }
                }
            }
        } else {
            ContentUnavailableView("No Linked File", systemImage: "doc.questionmark",
                                   description: Text("Attach a PDF in the Fields tab or drop one onto the Files section."))
        }
    }
}

// MARK: - Field row

struct FieldEditorRow: View {
    let name: String
    let value: BibValue?
    let inherited: BibValue?
    let inheritedFrom: String?
    let isRequired: Bool
    let macros: MacroResolver
    let kind: FieldSettings.Kind
    let suggestions: () -> [String]
    let onCommit: (BibValue?) -> Void
    let onSelectKey: (String) -> Void

    @State private var pendingOverride: BibValue?
    @AppStorage(Preferences.warnEditInherited) private var warnEditInherited = true

    var key: String { name.lowercased() }
    var isComplex: Bool { value?.isComplex ?? false }

    /// BibDesk's "Warn on editing inherited fields": typing into a field inherited
    /// from the crossref parent creates a value in this publication instead.
    func commit(_ v: BibValue?) {
        if warnEditInherited, inherited != nil, value == nil, let v, !v.isEmpty {
            pendingOverride = v
        } else {
            onCommit(v)
        }
    }
    var text: String { value?.editingText ?? "" }

    var body: some View {
        LabeledContent {
            VStack(alignment: .leading, spacing: 2) {
                editor
                if let preview { Text(preview).font(.caption).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(Self.label(for: name))
                .fontWeight(isRequired ? .medium : .regular)
                .foregroundStyle(value == nil && !isRequired ? .secondary : .primary)
        }
        .contextMenu {
            if value != nil { Button("Clear Field") { onCommit(nil) } }
            if let inherited, value == nil { Button("Copy Inherited Value Here") { onCommit(inherited) } }
        }
        .background {
            Color.clear
                .confirmationDialog("“\(Self.label(for: name))” is inherited from \(inheritedFrom ?? "the parent")",
                                    isPresented: Binding(get: { pendingOverride != nil }, set: { if !$0 { pendingOverride = nil } })) {
                    Button("Set in This Publication") { if let v = pendingOverride { onCommit(v) }; pendingOverride = nil }
                    if let from = inheritedFrom {
                        Button("Edit \(from) Instead") { pendingOverride = nil; onSelectKey(from) }
                    }
                    Button("Cancel", role: .cancel) { pendingOverride = nil }
                } message: {
                    Text("A value here replaces the inherited one for this publication only. To change it for every publication citing \(inheritedFrom ?? "the parent"), edit the parent.")
                }
                .dialogSuppressionToggle("Don’t ask again", isSuppressed: Binding(get: { !warnEditInherited }, set: { warnEditInherited = !$0 }))
        }
    }

    @ViewBuilder var editor: some View {
        switch kind {
        case .rating:
            RatingView(rating: Int(text) ?? 0) { r in onCommit(r == 0 ? nil : BibValue(String(r))) }
        case .boolean:
            Toggle("", isOn: Binding(get: { TriState(fieldValue: text) == .on }, set: { onCommit($0 ? BibValue("1") : nil) }))
                .toggleStyle(.checkbox).labelsHidden()
        case .triState:
            Picker("", selection: Binding(get: { TriState(fieldValue: text) }, set: { onCommit($0.fieldValue.map(BibValue.init)) })) {
                Text("No").tag(TriState.off); Text("Yes").tag(TriState.on); Text("Mixed").tag(TriState.mixed)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        case .color:
            HStack {
                ColorPicker("", selection: Binding(get: { value.map { Color(bibDeskColor: $0.expanded(with: .none)) } ?? .clear },
                                                   set: { onCommit($0.bibDeskString.map(BibValue.init)) }))
                    .labelsHidden()
                if value != nil { Button("Clear") { onCommit(nil) }.buttonStyle(.link) }
            }
        case .citation:
            VStack(alignment: .leading, spacing: 4) {
                textField
                let keys = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if !keys.isEmpty {
                    HStack { ForEach(keys, id: \.self) { k in Button(k) { onSelectKey(k) }.buttonStyle(.link).font(.caption) } }
                }
            }
        default:
            textField
        }
    }

    var textField: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            CommitTextField(placeholder,
                            value: text,
                            axis: BibSpecialFields.multiline.contains(key) || text.count > 60 ? .vertical : .horizontal,
                            monospaced: isComplex,
                            suggestions: suggestions,
                            listCompletion: key == "keywords" || kind == .person) { new in
                commit(new.isEmpty ? nil : BibValue.fromEditingText(new, asExpression: isComplex))
            }
            if isComplex {
                Text("ƒ").font(.caption.bold()).foregroundStyle(.purple)
                    .help("Uses @string macros: edit as a BibTeX expression, e.g. jan # { 1}")
            }
            if kind == .remoteURL || kind == .localFile, let v = value?.expanded(with: macros), let url = Self.url(for: v, key: key) {
                Button { NSWorkspace.shared.open(url) } label: { Image(systemName: "arrow.up.forward.square") }
                    .buttonStyle(.borderless).help("Open")
            }
        }
    }

    var placeholder: String {
        if let inherited { return TeX.toUnicode(inherited.expanded(with: macros)) }
        return isRequired ? "required" : ""
    }

    static func url(for v: String, key: String) -> URL? {
        if key == "doi" { return URL(string: "https://doi.org/" + v.replacingOccurrences(of: #"^https?://(dx\.)?doi\.org/"#, with: "", options: .regularExpression)) }
        if v.hasPrefix("http") || v.hasPrefix("file:") { return URL(string: v) }
        if v.hasPrefix("/") || v.hasPrefix("~") { return URL(fileURLWithPath: v.expandingTilde) }
        return nil
    }

    /// Unicode rendering when the stored text contains TeX or macros, or parsed names, or inheritance.
    var preview: String? {
        if value == nil, inherited != nil, let from = inheritedFrom { return "Inherited from \(from)" }
        guard let value, !value.isEmpty else { return nil }
        let raw = value.expanded(with: macros)
        if kind == .person {
            let names = BibNameParser.parseList(raw)
            let formatted = names.map(\.abbreviated).joined(separator: "; ")
            return formatted == text || names.count < 2 && !raw.contains(where: { "{\\".contains($0) }) ? nil : formatted
        }
        guard kind == .text || kind == .citation else { return nil }
        let uni = TeX.toUnicode(raw)
        return (uni != text && uni != raw.trimmingCharacters(in: .whitespaces)) || isComplex ? uni : nil
    }

    static let labels: [String: String] = [
        "booktitle": "Book Title", "howpublished": "How Published", "archiveprefix": "Archive Prefix",
        "primaryclass": "Primary Class", "doi": "DOI", "url": "URL", "isbn": "ISBN", "issn": "ISSN",
        "urldate": "URL Date", "journaltitle": "Journal Title", "eprinttype": "Eprint Type", "pmid": "PMID", "pmcid": "PMCID",
        "local-url": "Local URL", "cited-by": "Cited By", "bdsk-color": "Color",
    ]

    static func label(for name: String) -> String {
        labels[name.lowercased()] ?? BibWriter.formatName(name, .capitalized).replacingOccurrences(of: "-", with: " ")
    }
}

struct AddFieldMenu: View {
    let existing: Set<String>
    let allFields: [String]
    let onAdd: (String) -> Void
    @State private var askCustom = false
    @State private var custom = ""

    var body: some View {
        Menu {
            let common = BibSpecialFields.common.filter { !existing.contains($0) }
            ForEach(common, id: \.self) { f in Button(FieldEditorRow.label(for: f)) { onAdd(f) } }
            let used = allFields.filter { f in !existing.contains(f.lowercased()) && !common.contains(f.lowercased()) && !BibSpecialFields.isManaged(f) }
            if !used.isEmpty {
                Divider()
                Menu("Used in This Library") { ForEach(used.prefix(40), id: \.self) { f in Button(f) { onAdd(f) } } }
            }
            Divider()
            Button("Rating") { onAdd("Rating") }.disabled(existing.contains("rating"))
            Button("Read") { onAdd("Read") }.disabled(existing.contains("read"))
            Button("Color") { onAdd("Bdsk-Color") }.disabled(existing.contains("bdsk-color"))
            Divider()
            Button("Custom Field…") { custom = ""; askCustom = true }
        } label: {
            Label("Add Field", systemImage: "plus")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .alert("Add Field", isPresented: $askCustom) {
            TextField("Field name", text: $custom)
            Button("Add") {
                let n = custom.trimmingCharacters(in: .whitespaces).filter { !$0.isWhitespace && !"{}=,#\"".contains($0) }
                if !n.isEmpty { onAdd(n) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

// MARK: - Commit-on-exit text field

/// A text field that edits a local draft and commits on Return or when focus
/// leaves, so each edit is a single undo step. Offers completions from the library.
struct CommitTextField: View {
    let prompt: String
    let value: String
    var axis: Axis = .horizontal
    var monospaced = false
    /// Computed only while the field is being edited (they can be expensive).
    var suggestions: () -> [String] = { [] }
    /// Complete only the last comma/"and"-separated item.
    var listCompletion = false
    let onCommit: (String) -> Void

    @State private var draft = ""
    @State private var cachedSuggestions: [String]?
    @FocusState private var focused: Bool

    init(_ prompt: String, value: String, axis: Axis = .horizontal, monospaced: Bool = false,
         suggestions: @escaping () -> [String] = { [] }, listCompletion: Bool = false, onCommit: @escaping (String) -> Void) {
        self.prompt = prompt
        self.value = value
        self.axis = axis
        self.monospaced = monospaced
        self.suggestions = suggestions
        self.listCompletion = listCompletion
        self.onCommit = onCommit
        _draft = State(initialValue: value)
    }

    var body: some View {
        // An explicit prompt: inside a Form the title alone is treated as a (hidden)
        // label, so inherited values and "required" never showed as placeholders.
        TextField(prompt, text: $draft, prompt: Text(prompt), axis: axis)
            .labelsHidden()
            .textFieldStyle(.plain)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(monospaced ? .system(.body, design: .monospaced) : .body)
            .lineLimit(axis == .vertical ? 1...12 : 1...1)
            .focused($focused)
            .textInputSuggestions(focused ? matches : [], id: \.self) { s in
                Text(s).textInputCompletion(completion(for: s))
            }
            .onSubmit(commit)
            .onChange(of: focused) { _, isFocused in
                if isFocused { cachedSuggestions = suggestions() } else { cachedSuggestions = nil; commit() }
            }
            .onChange(of: value) { _, new in if !focused { draft = new } }
            .onDisappear(perform: commit)
    }

    /// The part of the draft being completed.
    var currentToken: (prefix: String, token: String) {
        guard listCompletion else { return ("", draft) }
        for sep in [", ", " and ", ","] {
            if let r = draft.range(of: sep, options: .backwards) {
                return (String(draft[..<r.upperBound]), String(draft[r.upperBound...]).trimmingCharacters(in: .whitespaces))
            }
        }
        return ("", draft)
    }

    var matches: [String] {
        let token = currentToken.token
        guard focused, token.count >= 2 else { return [] }
        let all = cachedSuggestions ?? suggestions()
        let t = BibQuery.foldUnicode(token)
        return Array(all.lazy.filter { BibQuery.foldUnicode($0).hasPrefix(t) && $0 != token }.prefix(8))
    }

    func completion(for s: String) -> String { currentToken.prefix + s }

    func commit() {
        if draft != value { onCommit(draft) }
    }
}

// MARK: - Raw BibTeX

struct RawBibTeXEditor: View {
    let entry: BibEntry
    let onApply: (BibEntry) -> Void

    @State private var draft = ""
    @State private var error: String?

    var source: String { BibWriter.write(entry, options: Preferences.writerOptions) }

    var body: some View {
        VStack(spacing: 0) {
            TextEditor(text: $draft)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
            Divider()
            HStack {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.caption).lineLimit(2)
                }
                Spacer()
                Button("Revert") { draft = source; error = nil }.disabled(draft == source)
                Button("Apply") { apply() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(draft == source)
            }
            .padding(10)
        }
        .onAppear { draft = source }
        .onChange(of: source) { _, new in draft = new; error = nil }
    }

    func apply() {
        let r = BibParser.parse(draft)
        if let issue = r.issues.first { error = issue.description; return }
        let entries = r.library.entries
        guard entries.count == 1, let parsed = entries.first else {
            error = entries.isEmpty ? "No entry found." : "Edit one entry at a time."
            return
        }
        error = nil
        onApply(parsed)
    }
}

// MARK: - TeX preview

struct TeXPreviewPane: View {
    let controller: DocumentController
    let entries: [BibEntry]
    @AppStorage(Preferences.texStyle) private var style = "plain"
    @State private var pdf: URL?
    @State private var log = ""
    @State private var error: String?
    @State private var running = false
    @State private var showLog = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Style", selection: $style) {
                    ForEach(TeXPreview.commonStyles + (TeXPreview.commonStyles.contains(style) ? [] : [style]), id: \.self) { Text($0).tag($0) }
                }
                .fixedSize()
                Button(running ? "Typesetting…" : "Typeset") { Task { await run() } }.disabled(running)
                Spacer()
                if !log.isEmpty { Button("Log") { showLog.toggle() }.buttonStyle(.link) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            Group {
            if let error {
                ContentUnavailableView { Label("TeX Failed", systemImage: "exclamationmark.triangle") } description: { Text(error).font(.caption) }
            } else if let pdf, let image = NSImage(contentsOf: pdf) {
                // The PDF is cropped to the bibliography; show it top-aligned at full width.
                ScrollView {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(maxWidth: .infinity, alignment: .top)
                        .background(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .shadow(radius: 1)
                        .padding(12)
                        .contextMenu { Button("Copy PDF") { Pasteboard.copyPDF(pdf) } }
                }
            } else if !Preferences.texPreview.isAvailable {
                ContentUnavailableView("TeX Not Found", systemImage: "function",
                                       description: Text("Install MacTeX or set the TeX binary folder in Settings ▸ TeX."))
            } else {
                ContentUnavailableView("TeX Preview", systemImage: "function", description: Text("Typesets the selection with BibTeX and the chosen style."))
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .popover(isPresented: $showLog) {
            ScrollView { Text(log).font(.system(.caption, design: .monospaced)).textSelection(.enabled).padding() }.frame(width: 560, height: 400)
        }
        .task(id: entries.map(\.id)) { if Preferences.texPreview.isAvailable { await run() } }
        .onChange(of: style) { Task { await run() } }
    }

    func run() async {
        running = true
        defer { running = false }
        let lib = controller.lib
        do {
            let out = try await Preferences.texPreview.run(citeKeys: entries.map(\.citeKey), bibTeX: ReferenceExporter.bibTeX(entries, from: lib), preamble: lib.preamble)
            pdf = out.pdf; log = out.log; error = nil
        } catch let f as TeXPreview.Failure {
            log = f.log; error = f.localizedDescription
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - PDF

struct PDFKitView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.document = PDFDocument(url: url)
        return v
    }

    func updateNSView(_ v: PDFView, context: Context) {
        if v.document?.documentURL != url { v.document = PDFDocument(url: url) }
    }
}

// MARK: - External & multiple selection

struct ExternalEntryView: View {
    let entry: BibEntry
    let controller: DocumentController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.title()).font(.title3.weight(.semibold)).textSelection(.enabled)
                Text(entry.people().map(\.displayName).joined(separator: ", ")).foregroundStyle(.secondary)
                Text([entry.venue(), entry.year()].filter { !$0.isEmpty }.joined(separator: " · ")).font(.callout).foregroundStyle(.tertiary).italic()
                HStack {
                    Button("Import into Library") { controller.session.selection = [entry.id]; controller.importSelectedExternal() }
                        .buttonStyle(.borderedProminent)
                    ForEach(entry.linkedURLs.prefix(2), id: \.self) { u in Link(u.host ?? "Link", destination: u) }
                }
                .padding(.top, 4)
            }
            .padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let abs = entry.string("abstract") {
                        Text(TeX.toUnicode(abs)).font(.callout).textSelection(.enabled)
                    }
                    Text(BibWriter.write(entry)).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
        }
    }
}

struct MultiSelectionView: View {
    let controller: DocumentController
    let count: Int

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "square.stack.3d.up").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("\(count) Publications Selected").font(.title3.weight(.semibold))
            VStack(spacing: 8) {
                Button("Copy Citation") { controller.copy(.cite) }
                ShareLink(item: controller.shareText, subject: Text("References"), preview: SharePreview("\(count) references")) { Text("Share…") }
                Menu("Copy As") { ForEach(DocumentController.CopyFormat.allCases) { f in Button(f.rawValue) { controller.copy(f) } } }.fixedSize()
                if controller.session.isExternalSelected {
                    Button("Import into Library") { controller.importSelectedExternal() }.buttonStyle(.borderedProminent)
                } else {
                    Button("Generate Cite Keys") { controller.generateCiteKeys() }
                    Button("AutoFile Files") { controller.autoFile() }
                    if !controller.lib.staticGroups.isEmpty {
                        Menu("Add to Group") {
                            ForEach(controller.lib.staticGroups) { g in Button(g.name) { controller.mutate { $0.addToGroup(g.name, keys: controller.selectedKeys) } } }
                        }
                        .fixedSize()
                    }
                    Button("Delete…", role: .destructive) { controller.session.confirmDelete = true }
                }
            }
            .controlSize(.large)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
