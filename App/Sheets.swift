import SwiftUI
import UniformTypeIdentifiers
import BibCore

struct SheetHost: View {
    let kind: SheetKind
    let controller: DocumentController
    let index: LibraryIndex

    var body: some View {
        switch kind {
        case .importReferences(let text):
            ImportSheet(initialText: text) { entries in controller.add(entries) }
        case .smartGroup(let g): SmartGroupEditor(existing: g, controller: controller, index: index)
        case .urlGroup(let g): URLGroupSheet(existing: g, controller: controller)
        case .scriptGroup(let g): ScriptGroupSheet(existing: g, controller: controller)
        case .searchGroup(let g): SearchGroupSheet(existing: g, controller: controller)
        case .macros: MacroEditor(controller: controller)
        case .documentInfo: DocumentInfoEditor(controller: controller)
        case .findReplace: FindReplaceSheet(controller: controller, index: index)
        case .fieldOperation(let op): FieldOperationSheet(operation: op, controller: controller, index: index)
        case .export: ExportSheet(controller: controller)
        case .errors: ErrorsSheet(controller: controller)
        case .orphanedFiles: OrphanedFilesSheet(controller: controller)
        case .textImport: TextImportSheet(controller: controller)
        case .fileContentSearch: FileContentSearchSheet(controller: controller)
        case .matchFiles(let urls): FileMatchSheet(files: urls, controller: controller)
        }
    }
}

/// Standard sheet chrome: title, content, Cancel / primary buttons.
struct SheetFrame<Content: View>: View {
    let title: String
    var primary: String = "OK"
    var primaryDisabled = false
    var width: CGFloat = 520
    let onPrimary: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            content()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(primary) { onPrimary(); dismiss() }.keyboardShortcut(.defaultAction).disabled(primaryDisabled)
            }
        }
        .padding(20)
        .frame(width: width)
    }
}

// MARK: - Smart groups

struct SmartGroupEditor: View {
    let existing: SmartGroup?
    let controller: DocumentController
    let index: LibraryIndex
    @State private var group = SmartGroup(name: "New Smart Group")

    var keys: [String] {
        var seen = Set<String>()
        return ([SmartCondition.anyField, "Author", "Editor", "Title", "Year", "Journal", "Booktitle", "Keywords", "Abstract", "Note",
                 SmartCondition.citeKeyKey, SmartCondition.typeKey, BibSpecialFields.dateAdded, BibSpecialFields.dateModified,
                 SmartCondition.localFileKey, SmartCondition.remoteURLKey, "Rating", "Read"] + index.allFieldNames)
            .filter { seen.insert($0.lowercased()).inserted }
    }

    var body: some View {
        let ctx = SmartContext(macros: index.macros, settings: index.settings, staticGroups: index.staticGroups, sessionStart: controller.session.sessionStart)
        let matches = controller.lib.entries.filter { group.matches($0, context: ctx) }.count
        SheetFrame(title: existing == nil ? "New Smart Group" : "Edit Smart Group", primary: existing == nil ? "Create" : "Save",
                   primaryDisabled: group.name.trimmingCharacters(in: .whitespaces).isEmpty, width: 640) {
            controller.saveSmartGroup(group, replacing: existing)
        } content: {
            TextField("Name", text: $group.name).textFieldStyle(.roundedBorder)
            HStack {
                Text("Match")
                Picker("", selection: $group.conjunction) {
                    Text("all").tag(SmartGroup.Conjunction.and)
                    Text("any").tag(SmartGroup.Conjunction.or)
                }
                .labelsHidden().fixedSize()
                Text("of the following conditions:")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach($group.conditions) { $c in
                        ConditionRow(condition: $c, keys: keys) {
                            if group.conditions.count > 1 { group.conditions.removeAll { $0.id == c.id } }
                        } onAdd: {
                            let i = group.conditions.firstIndex { $0.id == c.id } ?? group.conditions.count - 1
                            group.conditions.insert(SmartCondition(), at: i + 1)
                        }
                    }
                }
            }
            .frame(minHeight: 120, maxHeight: 300)
            Text("\(matches) matching publication\(matches == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { if let existing { group = existing } }
    }
}

struct ConditionRow: View {
    @Binding var condition: SmartCondition
    let keys: [String]
    let onRemove: () -> Void
    let onAdd: () -> Void

    var type: SmartCondition.KeyType { SmartCondition.keyType(condition.key, settings: Preferences.fields) }

    var body: some View {
        HStack(spacing: 6) {
            Picker("", selection: Binding(get: { condition.key }, set: { newKey in
                let oldType = type
                condition.key = newKey
                if SmartCondition.keyType(newKey, settings: Preferences.fields) != oldType {
                    // Reset comparison/value when the kind of key changes.
                    switch SmartCondition.keyType(newKey, settings: Preferences.fields) {
                    case .date: condition.comparison = SmartCondition.DateComparison.inLast.rawValue; condition.value = "7 1"
                    case .attachment: condition.comparison = SmartCondition.AttachmentComparison.countLarger.rawValue; condition.value = "0"
                    case .boolean, .triState, .rating: condition.comparison = SmartCondition.StringComparison.equal.rawValue; condition.value = "1"
                    default: condition.comparison = SmartCondition.StringComparison.contain.rawValue; condition.value = ""
                    }
                }
            })) {
                ForEach(keys, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden().frame(width: 150)

            switch type {
            case .date: dateEditor
            case .attachment:
                Picker("", selection: $condition.comparison) {
                    ForEach(SmartCondition.AttachmentComparison.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
                .labelsHidden().frame(width: 160)
                TextField("", text: $condition.value).textFieldStyle(.roundedBorder)
            case .boolean, .triState:
                Picker("", selection: $condition.comparison) {
                    Text("is").tag(SmartCondition.StringComparison.equal.rawValue)
                    Text("is not").tag(SmartCondition.StringComparison.notEqual.rawValue)
                }
                .labelsHidden().frame(width: 100)
                Picker("", selection: $condition.value) {
                    Text("Yes").tag("1"); Text("No").tag("0")
                    if type == .triState { Text("Mixed").tag("-1") }
                }
                .labelsHidden().frame(width: 90)
                Spacer()
            case .rating:
                Picker("", selection: $condition.comparison) {
                    ForEach([SmartCondition.StringComparison.equal, .notEqual, .smaller, .larger], id: \.rawValue) { c in
                        Text(c == .smaller ? "is less than" : c == .larger ? "is more than" : c.label).tag(c.rawValue)
                    }
                }
                .labelsHidden().frame(width: 130)
                RatingView(rating: Int(condition.value) ?? 0) { condition.value = String($0) }
                Spacer()
            default:
                Picker("", selection: $condition.comparison) {
                    ForEach(SmartCondition.StringComparison.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
                .labelsHidden().frame(width: 150)
                TextField("", text: $condition.value).textFieldStyle(.roundedBorder)
            }
            Button(action: onRemove) { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
            Button(action: onAdd) { Image(systemName: "plus.circle") }.buttonStyle(.borderless)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    typealias D = SmartCondition.DateComparison

    @ViewBuilder var dateEditor: some View {
        Picker("", selection: $condition.comparison) {
            ForEach(D.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
        }
        .labelsHidden().frame(width: 150)
        let parts = condition.value.split(separator: " ").map(String.init)
        switch D(rawValue: condition.comparison) ?? .today {
        case .exactly, .inLast, .notInLast:
            TextField("", text: Binding(get: { parts.first ?? "1" }, set: { condition.value = "\($0) \(parts.count > 1 ? parts[1] : "1")" }))
                .textFieldStyle(.roundedBorder).frame(width: 50)
            periodPicker(Binding(get: { Int(parts.count > 1 ? parts[1] : "1") ?? 1 }, set: { condition.value = "\(parts.first ?? "1") \($0)" }))
            if D(rawValue: condition.comparison) == .exactly { Text("ago") }
        case .between:
            TextField("", text: Binding(get: { parts.first ?? "1" }, set: { condition.value = "\($0) \(parts.count > 1 ? parts[1] : "2") \(parts.count > 2 ? parts[2] : "1")" }))
                .textFieldStyle(.roundedBorder).frame(width: 40)
            Text("and")
            TextField("", text: Binding(get: { parts.count > 1 ? parts[1] : "2" }, set: { condition.value = "\(parts.first ?? "1") \($0) \(parts.count > 2 ? parts[2] : "1")" }))
                .textFieldStyle(.roundedBorder).frame(width: 40)
            periodPicker(Binding(get: { Int(parts.count > 2 ? parts[2] : "1") ?? 1 }, set: { condition.value = "\(parts.first ?? "1") \(parts.count > 1 ? parts[1] : "2") \($0)" }))
            Text("ago")
        case .date, .afterDate, .beforeDate:
            DatePicker("", selection: Binding(get: { BibSpecialFields.date(from: condition.value) ?? Date() },
                                              set: { condition.value = BibSpecialFields.dateString($0) }), displayedComponents: .date)
                .labelsHidden()
        case .inDateRange:
            let range = condition.value.components(separatedBy: " to ").compactMap(BibSpecialFields.date)
            let from = range.first ?? Date(), to = range.count > 1 ? range[1] : Date()
            DatePicker("", selection: Binding(get: { from }, set: { condition.value = "\(BibSpecialFields.dateString($0)) to \(BibSpecialFields.dateString(to))" }), displayedComponents: .date).labelsHidden()
            Text("to")
            DatePicker("", selection: Binding(get: { to }, set: { condition.value = "\(BibSpecialFields.dateString(from)) to \(BibSpecialFields.dateString($0))" }), displayedComponents: .date).labelsHidden()
        default:
            Spacer()
        }
    }

    func periodPicker(_ binding: Binding<Int>) -> some View {
        Picker("", selection: binding) {
            ForEach(SmartCondition.Period.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
        }
        .labelsHidden().frame(width: 90)
    }
}

// MARK: - External groups

struct URLGroupSheet: View {
    let existing: URLGroup?
    let controller: DocumentController
    @State private var name = ""
    @State private var urlString = ""
    @State private var choose = false

    var body: some View {
        SheetFrame(title: existing == nil ? "New External File Group" : "Edit External File Group",
                   primaryDisabled: name.isEmpty || URL(string: urlString)?.scheme == nil) {
            guard let url = URL(string: urlString) else { return }
            let g = URLGroup(name: name, url: url)
            controller.mutate { lib in
                var groups = lib.urlGroups
                if let existing, let i = groups.firstIndex(where: { $0.name == existing.name }) { groups[i] = g } else { groups.append(g) }
                lib.urlGroups = groups
            }
            controller.session.externalEntries[.url(name)] = nil
            controller.session.sidebar = .url(name)
            controller.refresh(.url(name))
        } content: {
            Text("Shows publications from a .bib, RIS or other file on the web or on disk, refreshed on demand.")
                .font(.callout).foregroundStyle(.secondary)
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            HStack {
                TextField("https://… or file:///…", text: $urlString).textFieldStyle(.roundedBorder)
                Button("Choose…") { choose = true }
            }
        }
        .fileImporter(isPresented: $choose, allowedContentTypes: [.item]) { r in
            if case .success(let u) = r { urlString = u.absoluteString; if name.isEmpty { name = u.deletingPathExtension().lastPathComponent } }
        }
        .onAppear { if let existing { name = existing.name; urlString = existing.url.absoluteString } }
    }
}

struct ScriptGroupSheet: View {
    let existing: ScriptGroup?
    let controller: DocumentController
    @State private var name = ""
    @State private var path = ""
    @State private var args = ""
    @State private var choose = false

    var body: some View {
        SheetFrame(title: existing == nil ? "New Script Group" : "Edit Script Group", primaryDisabled: name.isEmpty || path.isEmpty) {
            let g = ScriptGroup(name: name, scriptPath: path, arguments: args)
            controller.mutate { lib in
                var groups = lib.scriptGroups
                if let existing, let i = groups.firstIndex(where: { $0.name == existing.name }) { groups[i] = g } else { groups.append(g) }
                lib.scriptGroups = groups
            }
            controller.session.externalEntries[.script(name)] = nil
            controller.session.sidebar = .script(name)
            controller.refresh(.script(name))
        } content: {
            Text("Runs an executable script and shows the BibTeX, RIS or other references it prints.")
                .font(.callout).foregroundStyle(.secondary)
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            HStack {
                TextField("Script path", text: $path).textFieldStyle(.roundedBorder)
                Button("Choose…") { choose = true }
            }
            TextField("Arguments", text: $args).textFieldStyle(.roundedBorder)
        }
        .fileImporter(isPresented: $choose, allowedContentTypes: [.item]) { r in
            if case .success(let u) = r { path = u.path; if name.isEmpty { name = u.deletingPathExtension().lastPathComponent } }
        }
        .onAppear { if let existing { name = existing.name; path = existing.scriptPath; args = existing.arguments } }
    }
}

struct SearchGroupSheet: View {
    let existing: SearchGroup?
    let controller: DocumentController
    @State private var name = ""
    @State private var query = ""
    @State private var serverName = SearchServerInfo.defaults[0].name
    @State private var customSRU = ""
    @State private var bookmarks = Preferences.searchBookmarkList

    var servers: [SearchServerInfo] { Preferences.servers }

    var body: some View {
        SheetFrame(title: existing == nil ? "New Search Group" : "Edit Search Group", primary: "Search",
                   primaryDisabled: query.trimmingCharacters(in: .whitespaces).isEmpty) {
            var server = servers.first { $0.name == serverName } ?? servers[0]
            if serverName == "Custom SRU…" { server = SearchServerInfo(name: URL(string: customSRU)?.host ?? "SRU", kind: .sru, database: customSRU) }
            let finalName = name.isEmpty ? "\(server.name): \(query)" : name
            let g = SearchGroup(name: finalName, server: server, query: query)
            controller.mutate { lib in
                var groups = lib.searchGroups
                if let existing, let i = groups.firstIndex(where: { $0.name == existing.name }) { groups[i] = g } else { groups.append(g) }
                lib.searchGroups = groups
            }
            controller.session.externalEntries[.search(finalName)] = nil
            controller.session.sidebar = .search(finalName)
            controller.refresh(.search(finalName))
        } content: {
            Picker("Database", selection: $serverName) {
                ForEach(servers) { Text($0.name).tag($0.name) }
                Divider()
                Text("Custom SRU…").tag("Custom SRU…")
            }
            if serverName == "Custom SRU…" {
                TextField("SRU base URL (e.g. http://lx2.loc.gov:210/LCDB)", text: $customSRU).textFieldStyle(.roundedBorder)
            }
            if servers.first(where: { $0.name == serverName })?.needsAPIKey == true {
                if Keychain.read(Keychain.webOfScience) == nil {
                    HStack {
                        Label("Web of Science needs your API key.", systemImage: "key").font(.callout).foregroundStyle(.orange)
                        SettingsLink { Text("Add Key in Settings…") }.controlSize(.small)
                    }
                } else {
                    Text("Plain words search titles, abstracts and keywords; or use field tags, e.g. AU=Knuth AND PY=1984, TI=(deep learning), DO=10.1093/comjnl/27.2.97.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            TextField("Search terms", text: $query).textFieldStyle(.roundedBorder)
            TextField("Group name (optional)", text: $name).textFieldStyle(.roundedBorder)
            HStack {
                Text("PubMed and arXiv accept their own field syntax, e.g. au:knuth or knuth[au].").font(.caption).foregroundStyle(.secondary)
                Spacer()
                // BibDesk's search group bookmarks: saved searches for any library.
                Menu("Bookmarks") {
                    if bookmarks.isEmpty { Text("No Bookmarks") }
                    ForEach(bookmarks, id: \.name) { b in
                        Button(b.name) { serverName = b.server.name; query = b.query; name = b.name }
                    }
                    Divider()
                    Button("Bookmark This Search") {
                        let server = servers.first { $0.name == serverName } ?? servers[0]
                        let b = SearchGroup(name: name.isEmpty ? "\(server.name): \(query)" : name, server: server, query: query)
                        bookmarks = bookmarks.filter { $0.name != b.name } + [b]
                        Preferences.searchBookmarkList = bookmarks
                    }
                    .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || serverName == "Custom SRU…")
                    if !bookmarks.isEmpty {
                        Menu("Remove Bookmark") {
                            ForEach(bookmarks, id: \.name) { b in
                                Button(b.name) { bookmarks.removeAll { $0.name == b.name }; Preferences.searchBookmarkList = bookmarks }
                            }
                        }
                    }
                }
                .fixedSize()
            }
        }
        .onAppear {
            if let existing { name = existing.name; query = existing.query; serverName = existing.server.name }
        }
    }
}

// MARK: - Macros, document info

struct MacroEditor: View {
    let controller: DocumentController
    @State private var rows: [Row] = []
    @State private var preamble = ""

    /// Global macros other than the month names.
    var globalOnly: [(String, String)] {
        MacroResolver.global.definitions.filter { MacroResolver.months[$0.key] != $0.value }
            .sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    struct Row: Identifiable, Hashable { var id = UUID(); var name: String; var value: String; var original: String? }

    var body: some View {
        SheetFrame(title: "Macros & Preamble", primary: "Save", width: 620) {
            let lib = controller.lib
            controller.mutate { l in
                let kept = Set(rows.map { $0.original?.lowercased() ?? "" })
                for m in lib.stringMacros where !kept.contains(m.name.lowercased()) { l.setMacro(m.name, value: nil) }
                for r in rows where !r.name.isEmpty {
                    if let o = r.original, o != r.name { l.renameMacro(o, to: r.name) }
                    let v = (try? BibParser.parseValueExpression("{\(r.value)}")) ?? BibValue(r.value)
                    if l.stringMacros.first(where: { $0.name.lowercased() == r.name.lowercased() })?.value != v { l.setMacro(r.name, value: v) }
                }
                if preamble != (lib.preamble ?? "") { l.setPreamble(preamble) }
            }
        } content: {
            Table($rows) {
                TableColumn("Macro") { $r in TextField("", text: $r.name).font(.system(.body, design: .monospaced)) }.width(140)
                TableColumn("Definition") { $r in TextField("", text: $r.value) }
            }
            .frame(height: 240)
            HStack {
                Button { rows.append(Row(name: "macro\(rows.count + 1)", value: "", original: nil)) } label: { Image(systemName: "plus") }
                Text("Use macros in fields by editing a value as an expression, e.g. jcp # { 12}.").font(.caption).foregroundStyle(.secondary)
            }
            let defined = Set(rows.map { $0.name.lowercased() })
            let undefined = controller.lib.undefinedMacros().filter { !defined.contains($0.lowercased()) }.sorted()
            if !undefined.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    Label("Used but not defined: " + undefined.prefix(12).joined(separator: ", ") + (undefined.count > 12 ? "…" : ""),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                    Spacer()
                    Button("Add Definitions") {
                        for n in undefined { rows.append(Row(name: n, value: "", original: nil)) }
                    }
                    .controlSize(.small)
                }
            }
            DisclosureGroup("Global macros (\(globalOnly.count))") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(globalOnly, id: \.0) { m in
                            HStack(alignment: .firstTextBaseline) {
                                Text(m.0).font(.system(.caption, design: .monospaced)).frame(width: 120, alignment: .leading)
                                Text(m.1).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 90)
                HStack {
                    Text("Defined in Settings ▸ Macros. This library’s macros of the same name take precedence.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    SettingsLink { Text("Edit Global Macros…") }.controlSize(.small)
                }
            }
            .font(.callout)
            Text("Preamble").font(.subheadline)
            TextEditor(text: $preamble).font(.system(.body, design: .monospaced)).frame(height: 80).border(.separator)
        }
        .onAppear {
            rows = controller.lib.stringMacros.map { Row(name: $0.name, value: $0.value.isComplex ? $0.value.bibTeXExpression : $0.value.expanded(with: .none), original: $0.name) }
            preamble = controller.lib.preamble ?? ""
        }
    }
}

struct DocumentInfoEditor: View {
    let controller: DocumentController
    @State private var rows: [MacroEditor.Row] = []

    var body: some View {
        SheetFrame(title: "Document Info", primary: "Save") {
            controller.mutate { $0.setDocumentInfo(rows.filter { !$0.name.isEmpty }.map { BibField(name: $0.name, value: BibValue($0.value)) }) }
        } content: {
            Text("Key/value notes stored with the file (BibDesk’s document info). Usable in templates as <$documentInfo.Key/> and in AutoFile as %i{Key}.")
                .font(.callout).foregroundStyle(.secondary)
            Table($rows) {
                TableColumn("Key") { $r in TextField("", text: $r.name) }.width(140)
                TableColumn("Value") { $r in TextField("", text: $r.value) }
            }
            .frame(height: 200)
            Button { rows.append(.init(name: "", value: "", original: nil)) } label: { Image(systemName: "plus") }
        }
        .onAppear { rows = controller.lib.documentInfo.map { .init(name: $0.name, value: $0.value.expanded(with: .none), original: $0.name) } }
    }
}

// MARK: - Find & replace, field operations

struct FindReplaceSheet: View {
    let controller: DocumentController
    let index: LibraryIndex
    @State private var find = ""
    @State private var replace = ""
    @State private var field = SmartCondition.anyField
    @State private var mode: FindReplace.Mode = .substring
    @State private var action: FindReplace.Action = .replace
    @State private var caseSensitive = false
    @State private var selectionOnly = false

    var fr: FindReplace {
        var f = FindReplace(find: find, replace: replace, field: field, mode: mode, action: action, caseSensitive: caseSensitive)
        f.includeComplex = false
        return f
    }

    var matchCount: Int {
        guard !find.isEmpty || mode == .wholeField || action != .replace else { return 0 }
        let ids = selectionOnly ? controller.session.selection : nil
        return controller.lib.entries.filter { e in
            guard ids?.contains(e.id) ?? true else { return false }
            var c = e
            return fr.apply(to: &c) > 0
        }.count
    }

    var body: some View {
        SheetFrame(title: "Find and Replace", primary: action == .replace ? "Replace All" : "Apply", primaryDisabled: matchCount == 0) {
            let r = controller.lib
            _ = r
            var result = (entries: 0, fields: 0)
            controller.mutate { result = $0.findAndReplace(fr, in: selectionOnly ? controller.session.selection : nil) }
            controller.session.infoMessage = "Changed \(result.fields) field\(result.fields == 1 ? "" : "s") in \(result.entries) publication\(result.entries == 1 ? "" : "s")."
        } content: {
            Form {
                Picker("Field", selection: $field) {
                    Text(SmartCondition.anyField).tag(SmartCondition.anyField)
                    Text(SmartCondition.citeKeyKey).tag(SmartCondition.citeKeyKey)
                    Divider()
                    ForEach(index.allFieldNames, id: \.self) { Text($0).tag($0) }
                }
                Picker("Action", selection: $action) {
                    Text("Find and replace").tag(FindReplace.Action.replace)
                    Text("Prepend prefix").tag(FindReplace.Action.prepend)
                    Text("Append suffix").tag(FindReplace.Action.append)
                    Text("Overwrite or add field").tag(FindReplace.Action.overwriteOrAdd)
                }
                TextField(action == .replace ? "Find" : "Only where field matches (optional)", text: $find)
                TextField(action == .replace ? "Replace with" : action == .overwriteOrAdd ? "New value" : action == .prepend ? "Prefix" : "Suffix", text: $replace)
                Picker("Match", selection: $mode) {
                    Text("Contains").tag(FindReplace.Mode.substring)
                    Text("Starts with").tag(FindReplace.Mode.startsWith)
                    Text("Ends with").tag(FindReplace.Mode.endsWith)
                    Text("Whole field").tag(FindReplace.Mode.wholeField)
                    Text("Regular expression").tag(FindReplace.Mode.regex)
                }
                Toggle("Case sensitive", isOn: $caseSensitive)
                Toggle("Only selected publications", isOn: $selectionOnly).disabled(controller.session.selection.isEmpty)
            }
            Text("\(matchCount) publication\(matchCount == 1 ? "" : "s") will change. Undo with ⌘Z.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct FieldOperationSheet: View {
    let operation: SheetKind.FieldOperation
    let controller: DocumentController
    let index: LibraryIndex
    @State private var field = ""
    @State private var newName = ""
    @State private var value = ""

    var body: some View {
        let title = ["add": "Add Field to Selection", "remove": "Remove Field from Selection", "rename": "Change Field Name"][operation.rawValue]!
        SheetFrame(title: title, primaryDisabled: field.isEmpty || (operation == .rename && newName.isEmpty)) {
            switch operation {
            case .add: controller.addField(field, value: value)
            case .remove: controller.removeField(field)
            case .rename: controller.renameField(field, to: newName)
            }
        } content: {
            Form {
                if operation == .add {
                    TextField("Field", text: $field)
                    TextField("Value", text: $value)
                } else {
                    Picker("Field", selection: $field) {
                        Text("Choose…").tag("")
                        ForEach(index.allFieldNames, id: \.self) { Text($0).tag($0) }
                    }
                    if operation == .rename { TextField("New name", text: $newName) }
                }
            }
            Text(operation == .rename && controller.session.selection.isEmpty ? "Applies to every publication." : "Applies to the \(controller.session.selection.count) selected publication(s).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Export

struct ExportSheet: View {
    let controller: DocumentController
    @State private var format: ExportFormat = .bibtex
    @State private var selectionOnly = false
    @State private var showExporter = false
    @State private var exportDoc = ExportFile(wrapper: FileWrapper(regularFileWithContents: Data()))
    @Environment(\.dismiss) private var dismiss

    var formats: [ExportFormat] { ExportFormat.builtIn + TemplateLibrary.customTemplates.map { .custom($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export").font(.headline)
            Form {
                Picker("Format", selection: $format) {
                    ForEach(formats) { Text($0.label).tag($0) }
                }
                Toggle("Only selected publications (\(controller.session.selection.count))", isOn: $selectionOnly)
                    .disabled(controller.session.selection.isEmpty)
            }
            Text("Custom templates in ~/Library/Application Support/BibStudio/Templates (or BibDesk’s Templates folder) appear here. They use BibDesk’s template syntax.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export…") {
                    do {
                        exportDoc = ExportFile(wrapper: try controller.exportFile(format, selectionOnly: selectionOnly))
                        showExporter = true
                    } catch {
                        controller.session.errorMessage = "Couldn’t export as \(format.label): \(error.localizedDescription)"
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .fileExporter(isPresented: $showExporter, document: exportDoc, contentType: format.contentType,
                      defaultFilename: (controller.fileURL?.deletingPathExtension().lastPathComponent ?? "Bibliography") + "." + format.fileExtension) { _ in
            dismiss()
        }
    }
}

/// The file to export. The wrapper is built once and never changed afterwards.
struct ExportFile: FileDocument, @unchecked Sendable {
    static var readableContentTypes: [UTType] { [.data] }
    static var writableContentTypes: [UTType] { [.data, .package] }
    let wrapper: FileWrapper
    init(wrapper: FileWrapper) { self.wrapper = wrapper }
    init(configuration: ReadConfiguration) throws { wrapper = configuration.file }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { wrapper }
}

extension ExportFormat {
    var contentType: UTType {
        switch self {
        case .rtfd: return .rtfd
        case .doc: return UTType("com.microsoft.word.doc") ?? .data
        case .docx: return UTType("org.openxmlformats.wordprocessingml.document") ?? .data
        default: return UTType(filenameExtension: fileExtension) ?? .plainText
        }
    }
}

// MARK: - Errors (unparsed text)

struct ErrorsSheet: View {
    let controller: DocumentController
    @State private var editing: Int?
    @State private var draft = ""
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    /// Text blocks that look like failed entries.
    var broken: [(index: Int, text: String)] {
        controller.lib.blocks.enumerated().compactMap { i, b in
            if case .text(let t) = b, t.range(of: #"(?m)^\s*@[A-Za-z]"#, options: .regularExpression) != nil { return (i, t) }
            return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Parse Errors").font(.headline)
            Text("These parts of the file couldn’t be read as BibTeX. They’re kept as-is when saving; fix them here to turn them into publications.")
                .font(.callout).foregroundStyle(.secondary)
            if broken.isEmpty {
                ContentUnavailableView("No Problems", systemImage: "checkmark.circle")
            } else {
                List(broken, id: \.index) { item in
                    VStack(alignment: .leading) {
                        Text(item.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
                            .font(.system(.caption, design: .monospaced)).lineLimit(6)
                        Button("Fix…") { editing = item.index; draft = item.text; error = nil }.buttonStyle(.link)
                    }
                }
                .frame(minHeight: 200)
            }
            if let editing {
                TextEditor(text: $draft).font(.system(.body, design: .monospaced)).frame(height: 180).border(.separator)
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Apply Fix") {
                        let r = BibParser.parse(draft)
                        if let issue = r.issues.first { error = issue.description; return }
                        controller.mutate { lib in
                            var blocks = lib.blocks
                            guard editing < blocks.count else { return }
                            blocks.replaceSubrange(editing...editing, with: r.library.blocks)
                            lib.setBlocks(blocks)
                        }
                        self.editing = nil
                    }
                }
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(width: 640, height: 560)
    }
}

// MARK: - Orphaned files

struct OrphanedFilesSheet: View {
    let controller: DocumentController
    @State private var orphans: [URL] = []
    @State private var selection: Set<URL> = []
    @State private var loading = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Orphaned Files").font(.headline)
            Text("Files in your papers folder (\(Preferences.autoFiler.papersFolder.path)) that no publication links to.")
                .font(.callout).foregroundStyle(.secondary)
            if loading { ProgressView() } else if orphans.isEmpty {
                ContentUnavailableView("No Orphaned Files", systemImage: "checkmark.circle")
            } else {
                List(orphans, id: \.self, selection: $selection) { u in
                    Label(u.path.replacingOccurrences(of: Preferences.autoFiler.papersFolder.path + "/", with: ""), systemImage: "doc")
                }
                .frame(minHeight: 260)
            }
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Array(selection)) }.disabled(selection.isEmpty)
                Button("Move to Trash") {
                    NSWorkspace.shared.recycle(Array(selection))
                    orphans.removeAll { selection.contains($0) }
                    selection = []
                }
                .disabled(selection.isEmpty)
                Button("Attach to Selected") {
                    guard let id = controller.session.selection.first else { return }
                    controller.edit(id) { e in for u in selection { e.attachFile(u, relativeTo: controller.baseDirectory) } }
                    orphans.removeAll { selection.contains($0) }
                    selection = []
                }
                .disabled(selection.isEmpty || controller.session.selection.count != 1)
                Button("Match…") {
                    let files = selection.isEmpty ? orphans : orphans.filter { selection.contains($0) }
                    controller.session.sheet = .matchFiles(files)
                }
                .disabled(orphans.isEmpty)
                .help("Suggest which publication each file belongs to (all files, or the selected ones)")
                Button("New Publications") {
                    for u in selection { controller.importPDF(u) }
                    orphans.removeAll { selection.contains($0) }
                    selection = []
                }
                .disabled(selection.isEmpty)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 780, height: 480)
        .task {
            let folder = Preferences.autoFiler.papersFolder
            let base = controller.baseDirectory
            let linked = Set(controller.lib.entries.flatMap { $0.linkedFiles.compactMap { $0.resolvedURL(relativeTo: base)?.standardizedFileURL.path } })
            orphans = await Task.detached {
                guard let en = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [URL]() }
                var out: [URL] = []
                for case let u as URL in en.allObjects where (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    if !linked.contains(u.standardizedFileURL.path) { out.append(u) }
                }
                return out.sorted { $0.path < $1.path }
            }.value
            loading = false
        }
    }
}

// MARK: - Text import (BibDesk "New Publications from Text")

struct TextImportSheet: View {
    let controller: DocumentController
    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var entry = BibEntry(type: "article", citeKey: "")
    @Environment(\.dismiss) private var dismiss

    var selectedText: String {
        guard let selection, case .selection(let range) = selection.indices else { return "" }
        return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var fields: [String] {
        let t = BibEntryType.named(entry.type)
        return (t?.required ?? []) + (t?.optional ?? []) + ["abstract", "keywords"]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Publication from Text").font(.headline)
            Text("Paste text, select a part of it, then click the field it belongs to.").font(.callout).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 12) {
                TextEditor(text: $text, selection: $selection)
                    .font(.body).border(.separator)
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Type", selection: $entry.type) { ForEach(BibEntryType.all) { Text($0.label).tag($0.name) } }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(fields, id: \.self) { f in
                                HStack {
                                    Button(FieldEditorRow.label(for: f)) {
                                        let s = selectedText
                                        guard !s.isEmpty else { return }
                                        if f == "author" || f == "editor", let cur = entry.string(f, macros: .none) { entry.set(f, string: cur + " and " + s) }
                                        else { entry.set(f, string: s.replacingOccurrences(of: "\n", with: " ")) }
                                    }
                                    .frame(width: 110, alignment: .leading)
                                    Text(entry.string(f, macros: .none) ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                }
                .frame(width: 300)
            }
            .frame(height: 360)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") { controller.add([entry], forceGenerateKeys: true); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(entry.fields.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 820)
        .onAppear {
            if let s = NSPasteboard.general.string(forType: .string), text.isEmpty { text = s }
        }
    }
}
