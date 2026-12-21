import SwiftUI
import UniformTypeIdentifiers
import BibCore

/// BibDesk's global macros (Defaults preferences ▸ Macros): definitions and
/// macro files every library can use without its own @string.
struct GlobalMacroSettings: View {
    struct Row: Identifiable, Hashable { var id = UUID(); var name: String; var value: String }

    @State private var rows: [Row] = []
    @State private var files: [URL] = []
    @State private var selectedRows: Set<UUID> = []
    @State private var selectedFile: URL?
    @State private var choosingFiles = false
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                Table($rows, selection: $selectedRows) {
                    TableColumn("Macro") { $r in TextField("Macro", text: $r.name, prompt: Text("name")).labelsHidden().font(.system(.body, design: .monospaced)) }.width(130)
                    TableColumn("Definition") { $r in TextField("Definition", text: $r.value, prompt: Text("e.g. {Journal of Things} or jan # \" 1\"")).labelsHidden() }
                }
                .frame(height: 170)
                HStack {
                    Button { rows.append(Row(name: "macro\(rows.count + 1)", value: "")) } label: { Image(systemName: "plus") }
                    Button { rows.removeAll { selectedRows.contains($0.id) }; selectedRows = [] } label: { Image(systemName: "minus") }
                        .disabled(selectedRows.isEmpty)
                    Spacer()
                }
                .buttonStyle(.borderless)
            } header: {
                Text("Global Macros")
            } footer: {
                Text("Available in every library. A library’s own @string definitions take precedence. Definitions may use other macros, e.g. acm # \" Press\".")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                List(files, id: \.self, selection: $selectedFile) { u in
                    HStack {
                        Image(systemName: FileManager.default.fileExists(atPath: u.path) ? "doc.text" : "exclamationmark.triangle")
                        Text(u.lastPathComponent)
                        Text(u.deletingLastPathComponent().path).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                }
                .frame(height: 100)
                HStack {
                    Button { choosingFiles = true } label: { Image(systemName: "plus") }
                    Button { files.removeAll { $0 == selectedFile }; selectedFile = nil } label: { Image(systemName: "minus") }
                        .disabled(selectedFile == nil)
                    Spacer()
                    Text("\(MacroResolver.global.definitions.count) macros defined")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Button("Reload Files") { Preferences.globalMacros = GlobalMacros(definitions: definitions, files: files) }
                }
                .buttonStyle(.borderless)
            } header: {
                Text("Macro Files")
            } footer: {
                Text("@string definitions from .bib files and MACRO definitions from .bst styles, read in order.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.bibtex, UTType(filenameExtension: "bst") ?? .plainText, .plainText],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { files += urls.filter { !files.contains($0) } }
        }
        .onAppear {
            let g = Preferences.globalMacros
            rows = g.definitions.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map { Row(name: $0.key, value: $0.value) }
            files = g.files
            loaded = true
        }
        .onChange(of: rows) { save() }
        .onChange(of: files) { save() }
    }

    var definitions: [String: String] {
        var d: [String: String] = [:]
        for r in rows {
            let n = r.name.trimmingCharacters(in: .whitespaces)
            if !n.isEmpty, !n.contains(where: { $0.isWhitespace || "{}\"#%".contains($0) }) { d[n] = r.value }
        }
        return d
    }

    func save() {
        guard loaded else { return }
        let new = GlobalMacros(definitions: definitions, files: files)
        if new != Preferences.globalMacros { Preferences.globalMacros = new }
    }
}

/// BibDesk's Script Hooks preferences: a script per event.
struct ScriptHookSettings: View {
    @State private var paths: [ScriptHookEvent: URL] = Preferences.scriptHookPaths
    @State private var choosing: ScriptHookEvent?

    var body: some View {
        Form {
            Section {
                ForEach(ScriptHookEvent.allCases) { event in
                    LabeledContent {
                        HStack(spacing: 6) {
                            if let u = paths[event] {
                                Text(u.lastPathComponent)
                                    .foregroundStyle(FileManager.default.fileExists(atPath: u.path) ? .primary : Color.orange)
                                    .lineLimit(1).truncationMode(.middle)
                                    .help(u.path)
                                Button { NSWorkspace.shared.activateFileViewerSelecting([u]) } label: { Image(systemName: "magnifyingglass") }
                                    .buttonStyle(.borderless).help("Show in Finder")
                                Button { paths[event] = nil } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove")
                            }
                            Button(paths[event] == nil ? "Choose…" : "Change…") { choosing = event }
                        }
                    } label: {
                        Text(event.rawValue).help(event.help)
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("A hook can be a shell or Python script, an AppleScript (.scpt, .applescript) or JavaScript (.js). It gets BIBSTUDIO_EVENT, BIBSTUDIO_DOCUMENT, BIBSTUDIO_CITE_KEYS, BIBSTUDIO_FIELD, BIBSTUDIO_OLD_VALUES and BIBSTUDIO_NEW_VALUES (one value per line), and the publications’ BibTeX on standard input.")
                    Text("If it prints BibTeX, publications with the same cite key are updated with the fields it prints; an empty field removes one. Hover over an event for details.")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } }),
                      allowedContentTypes: [.item]) { result in
            if case .success(let u) = result, let e = choosing { paths[e] = u }
            choosing = nil
        }
        .onChange(of: paths) { Preferences.scriptHookPaths = paths }
    }
}

/// BibDesk's template documents and template list: your export / preview
/// templates, edited here with a live preview on sample publications.
struct TemplateSettings: View {
    @State private var files: [URL] = TemplateLibrary.allTemplateFiles
    @State private var selected: URL?
    @State private var text = ""
    @State private var loadedText = ""
    @State private var newName = ""
    @State private var confirmDelete = false

    static let sampleLibrary: BibLibrary = BibParser.parse("""
    @string{cj = "The Computer Journal"}
    @article{Knuth:1984, author = {Donald E. Knuth}, title = {Literate Programming}, journal = cj, year = 1984, volume = 27, number = 2, pages = {97--111}, doi = {10.1093/comjnl/27.2.97}, keywords = {literate programming}}
    @book{Lamport:1994, author = {Leslie Lamport}, title = {{\\LaTeX}: A Document Preparation System}, publisher = {Addison-Wesley}, year = 1994, edition = {2nd}}
    @inproceedings{Vaswani:2017, author = {Ashish Vaswani and Noam Shazeer and others}, title = {Attention Is All You Need}, booktitle = {Advances in Neural Information Processing Systems}, year = 2017}
    """).library

    var preview: AttributedString {
        guard let selected else { return AttributedString() }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("bibstudio-preview-" + selected.lastPathComponent)
        // Render the unsaved text, with the item template next to it as on disk.
        try? text.write(to: tmp, atomically: true, encoding: .utf8)
        let itemSource = selected.deletingLastPathComponent().appendingPathComponent(selected.deletingPathExtension().lastPathComponent + " item." + selected.pathExtension)
        let itemTmp = tmp.deletingLastPathComponent().appendingPathComponent(tmp.deletingPathExtension().lastPathComponent + " item." + tmp.pathExtension)
        try? FileManager.default.removeItem(at: itemTmp)
        try? FileManager.default.copyItem(at: itemSource, to: itemTmp)
        let out = TemplateLibrary.render(custom: tmp, entries: Self.sampleLibrary.entries, library: Self.sampleLibrary, fileURL: nil)
        return TemplateLibrary.displayable(out, ext: selected.pathExtension)
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 6) {
                List(files, id: \.self, selection: $selected) { u in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(u.lastPathComponent).lineLimit(1)
                        if u.path.contains("/BibDesk/") { Text("BibDesk").font(.caption2).foregroundStyle(.secondary) }
                    }
                }
                HStack(spacing: 6) {
                    Menu {
                        ForEach(TemplateLibrary.Starter.allCases) { s in
                            Button(s.rawValue) { create(s) }
                        }
                    } label: { Image(systemName: "plus") }
                        .menuIndicator(.hidden).fixedSize().help("New Template")
                    Button { confirmDelete = true } label: { Image(systemName: "minus") }.disabled(selected == nil)
                        .help("Move to Trash")
                    Spacer()
                    Button { NSWorkspace.shared.activateFileViewerSelecting([selected ?? TemplateLibrary.templateFolder]) } label: { Image(systemName: "folder") }
                        .help("Show in Finder")
                }
                .buttonStyle(.borderless)
            }
            .frame(minWidth: 170, idealWidth: 190, maxWidth: 240, maxHeight: .infinity, alignment: .top)

            if let selected {
                VSplitView {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(selected.lastPathComponent).font(.headline).lineLimit(1)
                            Spacer()
                            Button("Open in Editor") { NSWorkspace.shared.open(selected) }.controlSize(.small)
                            Button("Save") { save() }.controlSize(.small).keyboardShortcut("s").disabled(text == loadedText)
                        }
                        TextEditor(text: $text)
                            .font(.system(size: 11, design: .monospaced))
                            .autocorrectionDisabled()
                    }
                    .frame(minHeight: 160)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Preview with sample publications").font(.caption).foregroundStyle(.secondary)
                        ScrollView {
                            Text(preview).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(6)
                        }
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                    }
                    .frame(minHeight: 120)
                }
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                ContentUnavailableView {
                    Label("No Template Selected", systemImage: "doc.richtext")
                } description: {
                    Text("Templates use BibDesk’s syntax, e.g. <$publications>…</$publications>, <$fields.Title/>, <$authors.name.@componentsJoinedByCommaAndAnd/>. Use them for Export, Copy Using Template and the editor’s Preview tab.")
                } actions: {
                    Menu("New Template") { ForEach(TemplateLibrary.Starter.allCases) { s in Button(s.rawValue) { create(s) } } }.fixedSize()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: selected) { old, new in
            if let old, text != loadedText { try? text.write(to: old, atomically: true, encoding: .utf8) }
            text = new.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            loadedText = text
        }
        .onDisappear { save() }
        .confirmationDialog("Move “\(selected?.lastPathComponent ?? "")” to the Trash?", isPresented: $confirmDelete) {
            Button("Move to Trash", role: .destructive) {
                if let s = selected { NSWorkspace.shared.recycle([s]) { _, _ in } }
                selected = nil
                Task { try? await Task.sleep(for: .milliseconds(300)); files = TemplateLibrary.allTemplateFiles }
            }
        }
    }

    func create(_ s: TemplateLibrary.Starter) {
        do {
            let u = try TemplateLibrary.create(s, name: "My Template")
            files = TemplateLibrary.allTemplateFiles
            selected = u
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func save() {
        guard let selected, text != loadedText else { return }
        do { try text.write(to: selected, atomically: true, encoding: .utf8); loadedText = text } catch { NSAlert(error: error).runModal() }
    }
}

/// BibDesk's character-conversion editor: your own character ↔ TeX pairs, used
/// for display and search (TeX → character) and Convert to TeX (character → TeX).
struct CharacterConversionSection: View {
    struct Row: Identifiable, Hashable { var id = UUID(); var character: String; var tex: String }
    @State private var rows: [Row] = Preferences.charConversionTable
        .sorted { $0.key < $1.key }.map { Row(character: $0.key, tex: $0.value) }
    @State private var selection: Set<UUID> = []

    var body: some View {
        Section {
            Table($rows, selection: $selection) {
                TableColumn("Character") { $r in
                    TextField("Character", text: $r.character, prompt: Text("Ω")).labelsHidden()
                }
                .width(80)
                TableColumn("TeX") { $r in
                    TextField("TeX", text: $r.tex, prompt: Text(#"{\textohm}"#)).labelsHidden().font(.system(.body, design: .monospaced))
                }
                TableColumn("Built in") { $r in
                    Text(r.character.count == 1 ? (TeXConverter.builtInTeX(for: r.character.first!) ?? "—") : "")
                        .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                }
                .width(90)
            }
            .frame(height: 130)
            HStack {
                Button { rows.append(Row(character: "", tex: "")) } label: { Image(systemName: "plus") }
                Button { rows.removeAll { selection.contains($0.id) }; selection = [] } label: { Image(systemName: "minus") }
                    .disabled(selection.isEmpty)
                Spacer()
                let invalid = rows.filter { !$0.character.isEmpty && $0.character.count != 1 }.count
                if invalid > 0 {
                    Text("A character entry must be one character.").font(.caption).foregroundStyle(.orange)
                }
            }
            .buttonStyle(.borderless)
        } header: {
            Text("Character Conversions")
        } footer: {
            Text("Added to BibDesk’s built-in table and used before it: TeX is shown as the character, and Convert to TeX writes your TeX.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: rows) {
            var t: [String: String] = [:]
            for r in rows where r.character.count == 1 && !r.tex.isEmpty { t[r.character] = r.tex }
            if t != Preferences.charConversionTable { Preferences.charConversionTable = t }
        }
    }
}
