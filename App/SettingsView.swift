import SwiftUI
import BibCore

/// Settings as a sidebar of panes, like System Settings: ten panes no longer fit a toolbar.
struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general, citeKeys, fields, macros, autoFile, saving, tex, templates, search, scriptHooks
        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: return "General"
            case .citeKeys: return "Cite Keys"
            case .fields: return "Fields"
            case .macros: return "Macros"
            case .autoFile: return "AutoFile"
            case .saving: return "Saving"
            case .tex: return "TeX"
            case .templates: return "Templates"
            case .search: return "Search"
            case .scriptHooks: return "Script Hooks"
            }
        }
        var icon: String {
            switch self {
            case .general: return "gearshape.fill"
            case .citeKeys: return "key.fill"
            case .fields: return "list.bullet.rectangle.fill"
            case .macros: return "number"
            case .autoFile: return "folder.fill"
            case .saving: return "square.and.arrow.down.fill"
            case .tex: return "function"
            case .templates: return "doc.richtext.fill"
            case .search: return "magnifyingglass"
            case .scriptHooks: return "applescript.fill"
            }
        }
        var tint: Color {
            switch self {
            case .general: return .gray
            case .citeKeys: return .yellow
            case .fields: return .blue
            case .macros: return .purple
            case .autoFile: return .cyan
            case .saving: return .green
            case .tex: return .orange
            case .templates: return .pink
            case .search: return .teal
            case .scriptHooks: return .indigo
            }
        }
        static let sections: [(String, [Pane])] = [
            ("Library", [.general, .citeKeys, .fields, .macros]),
            ("Files", [.autoFile, .saving]),
            ("Output", [.tex, .templates]),
            ("Connections", [.search, .scriptHooks]),
        ]
    }

    @AppStorage("SettingsPane") private var pane: Pane = .general

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { pane }, set: { if let p = $0 { pane = p } })) {
                ForEach(Pane.sections, id: \.0) { title, panes in
                    Section(title) {
                        ForEach(panes) { p in
                            Label {
                                Text(p.title)
                            } icon: {
                                Image(systemName: p.icon)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 20, height: 20)
                                    .background(p.tint.gradient, in: RoundedRectangle(cornerRadius: 5))
                            }
                            .tag(p)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(200)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
                .navigationTitle(pane.title)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 820, height: 620)
    }

    @ViewBuilder var detail: some View {
        switch pane {
        case .general: GeneralSettings()
        case .citeKeys: CiteKeySettings()
        case .fields: FieldSettingsView()
        case .macros: GlobalMacroSettings()
        case .autoFile: AutoFileSettings()
        case .saving: FileSettings()
        case .tex: TeXSettings()
        case .templates: TemplateSettings()
        case .search: ServerSettings()
        case .scriptHooks: ScriptHookSettings()
        }
    }
}

/// A text setting with a menu of presets beside it (cite key format, citation command, BibTeX style…).
struct PresetField: View {
    let title: String
    @Binding var text: String
    let presets: [(value: String, label: String)]
    var monospaced = true

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(title, text: $text)
                    .labelsHidden()
                    .font(monospaced ? .system(.body, design: .monospaced) : .body)
                Menu {
                    ForEach(presets, id: \.value) { p in
                        Button { text = p.value } label: {
                            if p.value == text { Label(p.label, systemImage: "checkmark") } else { Text(p.label) }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("\(title) Presets")
                .help("Presets")
            }
        }
    }
}

struct CiteKeySettings: View {
    @AppStorage(Preferences.citeKeyFormat) private var format = CiteKeyGenerator.defaultFormat
    @AppStorage(Preferences.citeKeyLowercase) private var lowercase = false
    @AppStorage(Preferences.generateKeysOnImport) private var generateOnImport = true
    @AppStorage(Preferences.citeTemplate) private var citeTemplate = "\\cite{%keys}"
    @AppStorage(Preferences.citePrependTilde) private var tilde = false
    @AppStorage(Preferences.citeSeparate) private var separate = false
    @AppStorage(Preferences.autoGenerateKeys) private var autoGenerate = true

    static let sample = BibEntry(type: "article", citeKey: "", fields: [
        BibField(name: "author", value: BibValue(#"Kurt G{\"o}del and Alan Turing"#)),
        BibField(name: "title", value: BibValue("On Formally Undecidable Propositions")),
        BibField(name: "year", value: BibValue("1931")),
        BibField(name: "month", value: BibValue(parts: [.macro("mar")])),
        BibField(name: "journal", value: BibValue("Monatshefte")),
        BibField(name: "keywords", value: BibValue("logic, incompleteness")),
    ])

    static let presets: [(String, String)] = [
        ("%a1:%Y%u2", "BibDesk default — Godel:1931aa"),
        ("%a1:%Y%u0", "Godel:1931"),
        ("%a33%y%m", "GodTur31 03"),
        ("%a1%Y%t15", "Godel1931OnFormallyUnde"),
        ("%a1%Y%T[3]1", "Godel1931Formally (Google Scholar style)"),
        ("%a[_]2%y%u0", "Godel_Turing31"),
    ]

    var body: some View {
        Form {
            Section {
                PresetField(title: "Format", text: $format, presets: Self.presets.map { ($0.0, $0.1) })
                LabeledContent("Example") {
                    Text(CiteKeyGenerator(format: format, lowercase: lowercase).generate(for: Self.sample, existingKeys: []))
                        .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                Toggle("Lowercase keys", isOn: $lowercase)
                Toggle("Generate keys for imported references", isOn: $generateOnImport)
                Toggle("Generate the key automatically when enough fields are filled in", isOn: $autoGenerate)
                    .help("Like BibDesk: a generated key follows the author/year as you edit; keys you typed yourself are never changed.")
            } footer: {
                Text("%a authors · %A with initials · %t/%T title · %y/%Y year · %m month · %k keywords · %f{Field} any field · %w{Field} words · %c{Field} acronym · %s{Field} yes/no · %i{Key} document info · %r/%R/%d random · %u/%U/%n unique suffix. Same syntax as BibDesk.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                PresetField(title: "Citation command", text: $citeTemplate, presets: [
                    ("\\cite{%keys}", "\\cite{…}"), ("\\citep{%keys}", "\\citep{…}"), ("\\citet{%keys}", "\\citet{…}"),
                    ("\\autocite{%keys}", "\\autocite{…}"), ("\\parencite{%keys}", "\\parencite{…}"),
                    ("[@%keys]", "[@key] (Pandoc)"), ("\\cite[%keys]", "\\cite[…] (ConTeXt)"), ("@%keys", "@key (Typst)"),
                ])
                Toggle("Prepend a tilde (~\\cite)", isOn: $tilde)
                Toggle("One command per publication", isOn: $separate)
                LabeledContent("Example") {
                    Text(Preferences.citation(for: ["knuth84", "lamport94"])).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                    .id("\(citeTemplate)\(tilde)\(separate)")
            } header: { Text("Copy & Drag") } footer: {
                Text("Used for ⌘C and when dragging publications into your editor. %keys is replaced by the cite keys.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct GeneralSettings: View {
    @AppStorage(Preferences.nameDisplay) private var nameDisplay = "abbreviated"
    @AppStorage(Preferences.downloadOnImport) private var download = false
    @AppStorage(Preferences.tableFontSize) private var tableFont = 13.0
    @AppStorage(Preferences.editorFontSize) private var editorFont = 13.0
    @AppStorage(Preferences.tableFontName) private var tableFontName = ""
    @AppStorage(Preferences.editorFontName) private var editorFontName = ""
    @AppStorage(Preferences.groupHighlights) private var highlights = true
    @AppStorage(Preferences.pathDisplay) private var pathDisplay = "relative"
    @AppStorage(Preferences.warnRemoveFromGroup) private var warnRemove = true
    @AppStorage(Preferences.warnEditInherited) private var warnInherited = true

    static let sizes: [Double] = [10, 11, 12, 13, 14, 15, 16, 18, 20]
    static let families = Preferences.fontFamilies

    /// BibDesk's font preferences: a family (or the system font) and a size, with a sample.
    func fontRow(_ title: String, family: Binding<String>, size: Binding<Double>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Text("Aa").font(Preferences.font(family: family.wrappedValue, size: size.wrappedValue))
                    .frame(minWidth: 28)
                Picker("Font", selection: family) {
                    Text("System").tag("")
                    Divider()
                    ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(width: 170)
                Picker("Size", selection: size) {
                    ForEach(Self.sizes, id: \.self) { Text("\(Int($0)) pt").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    var body: some View {
        Form {
            Section("Display") {
                Picker("Author names", selection: $nameDisplay) {
                    Text("Knuth, D. E.").tag("abbreviated")
                    Text("Knuth, Donald E.").tag("lastFirst")
                    Text("Donald E. Knuth").tag("full")
                }
                fontRow("Publication list font", family: $tableFontName, size: $tableFont)
                fontRow("Editor font", family: $editorFontName, size: $editorFont)
                Picker("Linked file locations", selection: $pathDisplay) {
                    Text("Relative to the library").tag("relative")
                    Text("Full path").tag("full")
                    Text("File name only").tag("name")
                }
                Toggle("Mark groups that contain the selected publications", isOn: $highlights)
            }
            Section("Warnings") {
                Toggle("Ask before removing publications from a group", isOn: $warnRemove)
                Toggle("Ask before overriding a field inherited from a crossref parent", isOn: $warnInherited)
            }
            UpdateSettingsSection()
            Section {
                Toggle("Download linked PDFs automatically when importing", isOn: $download)
            } header: { Text("Importing") } footer: {
                Text("Applies to imported publications whose URL points to a PDF; files go to the AutoFile papers folder.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct AutoFileSettings: View {
    @AppStorage(Preferences.papersFolder) private var folder = "~/Documents/Papers".expandingTilde
    @AppStorage(Preferences.autoFileFormat) private var format = "%a1/%Y%u0%e"
    @AppStorage(Preferences.autoFileLowercase) private var lowercase = false
    @AppStorage(Preferences.autoFileOnAttach) private var onAttach = false
    @State private var choose = false

    var example: String {
        let f = AutoFiler(papersFolder: URL(fileURLWithPath: "/"), format: format, lowercase: lowercase)
        return f.destination(for: URL(fileURLWithPath: "/tmp/download.pdf"), entry: CiteKeySettings.sample, documentURL: URL(fileURLWithPath: "/x/thesis.bib")).path
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Papers folder") {
                    HStack {
                        Text(folder).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Button("Choose…") { choose = true }
                    }
                }
                Toggle("File papers automatically when attached", isOn: $onAttach)
            }
            Section {
                PresetField(title: "Format", text: $format, presets: [
                    ("%l%n0%e", "Original name — %l%n0%e"), ("%a1/%Y%u0%e", "Author/Year — %a1/%Y%u0%e"), ("%a1/%T5%n0%e", "Author/Title — %a1/%T5%n0%e"),
                ])
                LabeledContent("Example") {
                    Text(example).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                Toggle("Lowercase file names", isOn: $lowercase)
            } footer: {
                Text("Same specifiers as cite keys, plus %l/%L original name, %e/%E extension, %b .bib file name. “/” makes folders.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choose, allowedContentTypes: [.folder]) { r in if case .success(let u) = r { folder = u.path } }
    }
}

struct FieldSettingsView: View {
    @State private var s = Preferences.fields

    var body: some View {
        Form {
            Section {
                row("Person fields", \.personFields)
                row("Local file fields", \.localFileFields)
                row("Remote URL fields", \.remoteURLFields)
                row("Rating fields", \.ratingFields)
                row("Checkbox fields", \.booleanFields)
                row("Three-state fields", \.triStateFields)
                row("Citation fields", \.citationFields)
                row("Shown for every type", \.defaultFields)
                TextField("Group separators", text: $s.groupSeparators)
            } footer: {
                Text("Comma-separated field names. These control how fields are edited, grouped and searched, like BibDesk’s field preferences.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: s) { _, new in Preferences.fields = new }
    }

    func row(_ label: String, _ kp: WritableKeyPath<FieldSettings, [String]>) -> some View {
        TextField(label, text: Binding(get: { s[keyPath: kp].joined(separator: ", ") }, set: {
            s[keyPath: kp] = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }))
    }
}

struct TeXSettings: View {
    @AppStorage(Preferences.texStyle) private var style = "plain"
    @AppStorage(Preferences.texBinPath) private var bin = "/Library/TeX/texbin"

    var body: some View {
        Form {
            Section {
                PresetField(title: "BibTeX style", text: $style, presets: TeXPreview.commonStyles.map { ($0, $0) })
                TextField("TeX binaries folder", text: $bin).font(.system(.body, design: .monospaced))
                LabeledContent("Status") {
                    let ok = TeXPreview(texBinDirectory: URL(fileURLWithPath: bin)).isAvailable
                    Label(ok ? "pdflatex and bibtex found" : "pdflatex/bibtex not found", systemImage: ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(ok ? .green : .red)
                }
            } footer: {
                Text("Used by the TeX preview and by Copy As ▸ LaTeX / PDF. The library’s @preamble is included.").font(.caption).foregroundStyle(.secondary)
            }
            CharacterConversionSection()
        }
        .formStyle(.grouped)
    }
}

struct FileSettings: View {
    @AppStorage(Preferences.fieldNameCase) private var fieldCase = BibWriterOptions.FieldNameCase.preserve.rawValue
    @AppStorage(Preferences.alignEquals) private var alignEquals = true
    @AppStorage(Preferences.trackDates) private var trackDates = true
    @AppStorage(Preferences.convertToTeXOnSave) private var toTeX = false
    @AppStorage(Preferences.autoSortCrossrefs) private var sortCrossrefs = true
    @AppStorage(Preferences.bibDeskLinks) private var bibDeskLinks = true
    @AppStorage(Preferences.longFieldsLast) private var longFieldsLast = false
    @AppStorage(Preferences.normalizeNamesOnSave) private var normalizeNames = false
    @AppStorage(Preferences.writeHeader) private var writeHeader = false
    @AppStorage(Preferences.headerTemplate) private var headerTemplate = ""
    @AppStorage(Preferences.newEncoding) private var newEncoding = Int(String.Encoding.utf8.rawValue)
    @AppStorage(Preferences.fallbackEncoding) private var fallbackEncoding = Int(String.Encoding.windowsCP1252.rawValue)

    var body: some View {
        Form {
            Section {
                Picker("Field names", selection: $fieldCase) {
                    Text("As written").tag(BibWriterOptions.FieldNameCase.preserve.rawValue)
                    Text("lowercase").tag(BibWriterOptions.FieldNameCase.lowercase.rawValue)
                    Text("Capitalized (BibDesk)").tag(BibWriterOptions.FieldNameCase.capitalized.rawValue)
                }
                Toggle("Align = signs", isOn: $alignEquals)
                Toggle("Record Date-Added and Date-Modified", isOn: $trackDates)
                Toggle("Convert accented characters to TeX in edited publications", isOn: $toTeX)
                Toggle("Keep crossref parents after their children", isOn: $sortCrossrefs)
                Toggle("Add BibDesk link fields (Bdsk-Url) for URLs and DOIs", isOn: $bibDeskLinks)
                    .help("BibDesk converts Url and Doi fields into Bdsk-Url links when it opens a file, and shows a warning. Writing the links up front avoids that.")
            } footer: {
                Text("Publications you haven’t edited are always saved exactly as they were read, so version-control diffs only show real changes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("Encoding for new libraries", selection: $newEncoding) {
                    ForEach(TextEncodings.choices, id: \.rawValue) { Text(TextEncodings.name($0)).tag(Int($0.rawValue)) }
                }
                Picker("Read files that aren’t UTF-8 as", selection: $fallbackEncoding) {
                    ForEach(TextEncodings.choices.filter { $0 != .utf8 && $0 != .utf16 }, id: \.rawValue) { Text(TextEncodings.name($0)).tag(Int($0.rawValue)) }
                }
            } header: {
                Text("Text Encoding")
            } footer: {
                Text("A library is saved in the encoding it was read in; change it with Library ▸ Text Encoding. Characters the encoding can’t hold are written as TeX (ö → {\\\"o}). Files BibDesk saved name their encoding in their header, which is used first.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Save Annote and Abstract at the end of each publication", isOn: $longFieldsLast)
                Toggle("Save author and editor names as Last, First", isOn: $normalizeNames)
                    .help("BibDesk’s “Save normalized names”: Donald E. Knuth → Knuth, Donald E.")
            } header: {
                Text("Rewriting")
            } footer: {
                Text("These change every publication they apply to, not only edited ones, the next time a file is saved.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Write a header at the top of the file", isOn: $writeHeader)
                TextEditor(text: $headerTemplate)
                    .font(.system(.body, design: .monospaced))
                    .frame(height: 60)
                    .disabled(!writeHeader)
                    .opacity(writeHeader ? 1 : 0.5)
            } header: {
                Text("Header")
            } footer: {
                Text("Like BibDesk’s template file: this text, then “Created for <you> at <date>”, replaces the comment lines at the top of the file each time it’s saved. Lines become % comments.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct ServerSettings: View {
    @State private var servers = Preferences.servers
    @State private var wosKey = Keychain.read(Keychain.webOfScience) ?? ""
    @State private var wosStatus: (ok: Bool, text: String)?
    @State private var testing = false
    @State private var adsToken = Keychain.read(Keychain.ads) ?? ""
    @State private var adsStatus: String?

    var body: some View {
        Form {
            Section {
                ForEach($servers) { $s in
                    HStack {
                        TextField("Name", text: $s.name).frame(width: 140)
                        Picker("", selection: $s.kind) { ForEach(SearchServerInfo.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                            .labelsHidden().frame(width: 170)
                        if s.kind == .sru || s.kind == .entrez || s.kind == .webOfScience {
                            TextField(s.kind == .sru ? "SRU URL" : s.kind == .entrez ? "Entrez db" : "Database", text: $s.database)
                        }
                        Button { servers.removeAll { $0.id == s.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
                HStack {
                    Button("Add Server") { servers.append(SearchServerInfo(name: "New Server \(servers.count + 1)", kind: .sru, database: "https://")) }
                    Button("Restore Defaults") { servers = SearchServerInfo.defaults }
                }
            } footer: {
                Text("Search groups query these. SRU is the HTTP form of Z39.50, offered by most library catalogues.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                SecureField("API key", text: $wosKey, prompt: Text("Paste your Clarivate API key"))
                    .onSubmit(saveKey)
                HStack {
                    Button("Save Key", action: saveKey).disabled(wosKey == (Keychain.read(Keychain.webOfScience) ?? ""))
                    Button(testing ? "Testing…" : "Test Key") { Task { await testKey() } }
                        .disabled(wosKey.trimmingCharacters(in: .whitespaces).isEmpty || testing)
                    if !servers.contains(where: { $0.kind == .webOfScience }) {
                        Button("Add Web of Science Server") { servers.append(.init(name: "Web of Science", kind: .webOfScience, database: "WOS")) }
                    }
                    Spacer()
                    Link("Get a key", destination: URL(string: "https://developer.clarivate.com/apis/wos-starter")!)
                }
                if let s = wosStatus {
                    Label(s.text, systemImage: s.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(s.ok ? .green : .orange).font(.caption)
                }
            } header: {
                Text("Web of Science")
            } footer: {
                Text("Uses Clarivate’s Web of Science Starter API. Anyone can get a free trial key (50 searches a day, no citation counts); institutional keys allow more and include times cited. The key is kept in your keychain, never in library files. Search with plain words or field tags such as AU=Knuth AND PY=1984.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                SecureField("API token", text: $adsToken, prompt: Text("Optional"))
                    .onSubmit(saveADS)
                HStack {
                    Button("Save Token", action: saveADS).disabled(adsToken == (Keychain.read(Keychain.ads) ?? ""))
                    if let adsStatus { Text(adsStatus).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Link("Get a token", destination: URL(string: "https://ui.adsabs.harvard.edu/user/settings/token")!)
                }
            } header: {
                Text("NASA ADS")
            } footer: {
                Text("Optional. Pages from NASA ADS import without it through the DOI or arXiv link ADS gives; with a free ADS token they import ADS’s own BibTeX, including records with neither. Kept in your keychain.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: servers) { _, new in Preferences.servers = new }
    }

    func saveADS() {
        adsStatus = Keychain.write(adsToken, Keychain.ads)
            ? (adsToken.trimmingCharacters(in: .whitespaces).isEmpty ? "Token removed." : "Token saved in your keychain.")
            : "The keychain didn’t accept the token."
    }

    func saveKey() {
        wosStatus = Keychain.write(wosKey, Keychain.webOfScience)
            ? (true, wosKey.trimmingCharacters(in: .whitespaces).isEmpty ? "Key removed." : "Key saved in your keychain.")
            : (false, "The keychain didn’t accept the key.")
    }

    /// One small search (it counts toward the key's daily limit).
    func testKey() async {
        testing = true
        defer { testing = false }
        do {
            let server = SearchServerInfo(name: "Web of Science", kind: .webOfScience, database: "WOS")
            let r = try await SearchClient(webOfScienceKey: wosKey).search(server, query: "PY=2020", start: 0, count: 1)
            wosStatus = (true, "The key works (\(r.total.formatted()) records for PY=2020).")
            if wosKey != (Keychain.read(Keychain.webOfScience) ?? "") { saveKey() }
        } catch {
            wosStatus = (false, error.localizedDescription)
        }
    }
}
