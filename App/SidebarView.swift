import SwiftUI
import BibCore

struct SidebarView: View {
    let index: LibraryIndex
    @Bindable var session: Session
    let controller: DocumentController

    @AppStorage(Preferences.groupField) private var groupField = "Keywords"
    @AppStorage(Preferences.groupSortByCount) private var sortByCount = false
    @AppStorage(Preferences.groupHighlights) private var groupHighlights = true
    @State private var renaming: String?
    @State private var renameText = ""
    @State private var showAllValues = false

    var body: some View {
        List(selection: $session.sidebarSelection) {
            Section("Library") {
                row(.all, "All Publications")
                if !session.lastImportIDs.isEmpty { row(.lastImport, "Last Import") }
                row(.recentlyAdded, "Added in Last 30 Days")
                row(.withFiles, "With Files")
                row(.withoutFiles, "Missing Files")
                if !index.incompleteIDs.isEmpty { row(.incomplete, "Incomplete") }
                if !index.duplicateIDs.isEmpty || !index.duplicateKeys.isEmpty { row(.duplicates, "Possible Duplicates") }
            }

            Section {
                ForEach(index.smartGroups) { g in
                    row(.smart(g.name), g.name)
                        .contextMenu {
                            Button("Edit Smart Group…") { session.sheet = .smartGroup(existing: g) }
                            Button("Delete Group", role: .destructive) { controller.deleteGroup(.smart(g.name)) }
                        }
                }
            } header: {
                header("Smart Groups") { Button("New Smart Group…") { session.sheet = .smartGroup(existing: nil) } }
            }

            Section {
                ForEach(index.staticGroups) { group in staticRow(group) }
            } header: {
                header("Groups") {
                    Button("New Group") { controller.newStaticGroup(withSelection: false) }
                    Button("New Group with Selection") { controller.newStaticGroup(withSelection: true) }.disabled(!controller.hasSelection)
                }
            }

            fieldGroupSection

            if !index.typeCounts.isEmpty {
                Section("Types") {
                    ForEach(index.typeCounts, id: \.type) { t in
                        row(.type(t.type), t.label, count: t.count, icon: Self.icon(forType: t.type))
                    }
                }
            }

            Section {
                ForEach(index.searchGroups) { g in
                    externalRow(.search(g.name), g.name) { session.sheet = .searchGroup(existing: g) }
                }
                ForEach(index.urlGroups) { g in
                    externalRow(.url(g.name), g.name) { session.sheet = .urlGroup(existing: g) }
                }
                ForEach(index.scriptGroups) { g in
                    externalRow(.script(g.name), g.name) { session.sheet = .scriptGroup(existing: g) }
                }
                Label("Web", systemImage: "globe").tag(SidebarItem.web)
            } header: {
                header("External") {
                    Button("New Search Group…") { session.sheet = .searchGroup(existing: nil) }
                    let marks = Preferences.searchBookmarkList
                    if !marks.isEmpty {
                        Menu("New Search Group from Bookmark") {
                            ForEach(marks, id: \.name) { b in Button(b.name) { controller.addSearchGroup(b) } }
                        }
                    }
                    Button("New External File Group…") { session.sheet = .urlGroup(existing: nil) }
                    Button("New Script Group…") { session.sheet = .scriptGroup(existing: nil) }
                    Divider()
                    Button("Refresh All External Groups") { controller.refreshAllExternal() }
                }
            }
        }
        .listStyle(.sidebar)
    }

    // MARK: Rows

    /// BibDesk's group highlights: groups holding the selected publications are
    /// marked (any of them, or all with "Show Publications in All Selected Groups").
    func isHighlighted(_ item: SidebarItem) -> Bool {
        guard groupHighlights, !session.selection.isEmpty, session.selection.count <= 500, !session.isExternalSelected else { return false }
        switch item {
        case .group, .smart, .fieldValue, .type: break
        default: return false
        }
        let check = { (id: UUID) in index.group(item, contains: id, sessionStart: session.sessionStart) }
        return session.intersectGroups ? session.selection.allSatisfy(check) : session.selection.contains(where: check)
    }

    func row(_ item: SidebarItem, _ title: String, count: Int? = nil, icon: String? = nil) -> some View {
        Label {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                if isHighlighted(item) {
                    Circle().fill(.tint).frame(width: 6, height: 6)
                        .help(session.intersectGroups ? "Contains all the selected publications" : "Contains a selected publication")
                }
                Text("\(count ?? index.count(for: item, session: session))")
                    .foregroundStyle(.secondary).monospacedDigit().font(.caption)
            }
        } icon: {
            Image(systemName: icon ?? item.icon)
        }
        .tag(item)
    }

    func header<Content: View>(_ title: String, @ViewBuilder menu: () -> Content) -> some View {
        HStack {
            Text(title)
            Spacer()
            Menu { menu() } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Add")
        }
    }

    @ViewBuilder func staticRow(_ group: StaticGroup) -> some View {
        if renaming == group.name {
            TextField("Group name", text: $renameText)
                .onSubmit { commitRename(group.name) }
                .onExitCommand { renaming = nil }
        } else {
            row(.group(group.name), group.name)
                .dropDestination(for: String.self) { items, _ in
                    let keys = items.flatMap(Self.citeKeys(fromDragged:))
                    controller.mutate { $0.addToGroup(group.name, keys: keys) }
                    return !keys.isEmpty
                }
                .contextMenu {
                    Button("Rename") { renameText = group.name; renaming = group.name }
                    Button("Delete Group", role: .destructive) { controller.deleteGroup(.group(group.name)) }
                }
        }
    }

    func externalRow(_ item: SidebarItem, _ name: String, edit: @escaping () -> Void) -> some View {
        Label {
            HStack {
                Text(name).lineLimit(1)
                Spacer()
                if session.externalLoading.contains(item) { ProgressView().controlSize(.mini) }
                else if session.externalErrors[item] != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption) }
                else if let n = session.externalEntries[item]?.count { Text("\(n)").foregroundStyle(.secondary).font(.caption).monospacedDigit() }
            }
        } icon: { Image(systemName: item.icon) }
        .tag(item)
        .contextMenu {
            Button("Refresh") { controller.refresh(item) }
            Button("Edit…", action: edit)
            Button("Delete Group", role: .destructive) { controller.deleteGroup(item) }
        }
    }

    // MARK: Field groups (BibDesk "Group Fields")

    var groupFieldChoices: [String] {
        var seen = Set<String>()
        return (["Keywords", "Author", "Editor", "Year", "Journal", "Booktitle", "Publisher", "Series", "BibTeX Type"] + index.allFieldNames)
            .filter { seen.insert($0.lowercased()).inserted && !["title", "abstract", "annote", "note", "pages", "doi", "url"].contains($0.lowercased()) }
    }

    @ViewBuilder var fieldGroupSection: some View {
        let all = index.fieldGroups(groupField)
        let sorted = sortByCount ? all.sorted { $0.ids.count > $1.ids.count } : all
        let shown = showAllValues ? sorted : Array(sorted.prefix(15))
        Section {
            ForEach(shown, id: \.value) { g in
                row(.fieldValue(field: groupField, value: g.value), g.value, count: g.ids.count, icon: "tag")
                    .dropDestination(for: String.self) { items, _ in
                        let keys = Set(items.flatMap(Self.citeKeys(fromDragged:)))
                        for e in controller.lib.entries where keys.contains(e.citeKey) {
                            controller.edit(e.id) { FieldGroups.add(g.value, to: groupField, in: &$0, settings: Preferences.fields) }
                        }
                        return !keys.isEmpty
                    }
            }
            if sorted.count > 15 {
                Button(showAllValues ? "Show Fewer" : "Show All \(sorted.count)") { showAllValues.toggle() }
                    .buttonStyle(.link).font(.caption)
            }
        } header: {
            HStack {
                Menu {
                    Picker("Group by", selection: $groupField) {
                        ForEach(groupFieldChoices, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Toggle("Sort by Count", isOn: $sortByCount)
                } label: {
                    Text(groupField == "Keywords" ? "Keywords" : "By \(groupField)")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
            }
        }
    }

    // MARK: Helpers

    /// Dragged rows carry `\cite{a,b}`; pull the keys back out.
    static func citeKeys(fromDragged s: String) -> [String] {
        guard let open = s.firstIndex(of: "{"), let close = s.lastIndex(of: "}"), open < close else {
            return s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return s[s.index(after: open)..<close].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    func commitRename(_ old: String) {
        let new = renameText.trimmingCharacters(in: .whitespaces)
        defer { renaming = nil }
        guard !new.isEmpty, new != old, !controller.lib.staticGroups.contains(where: { $0.name == new }) else { return }
        controller.mutate { lib in
            var groups = lib.staticGroups
            if let i = groups.firstIndex(where: { $0.name == old }) { groups[i].name = new }
            lib.staticGroups = groups
        }
        if session.sidebar == .group(old) { session.sidebar = .group(new) }
    }

    static func icon(forType t: String) -> String {
        switch t {
        case "article", "periodical": return "doc.text"
        case "book", "inbook", "booklet": return "book.closed"
        case "inproceedings", "proceedings", "conference": return "person.3"
        case "incollection": return "books.vertical"
        case "phdthesis", "mastersthesis", "thesis", "jurthesis": return "graduationcap"
        case "techreport", "report", "manual": return "doc.plaintext"
        case "online", "electronic", "webpage", "url": return "globe"
        case "software": return "chevron.left.forwardslash.chevron.right"
        case "dataset": return "cylinder.split.1x2"
        case "misc": return "tray"
        default: return "doc"
        }
    }
}
