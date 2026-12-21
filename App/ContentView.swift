import SwiftUI
import UniformTypeIdentifiers
import CoreSpotlight
import BibCore

struct ContentView: View {
    @Binding var document: BibDocument
    let fileURL: URL?

    @State private var index = LibraryIndex()
    @State private var session = Session()
    @FocusState private var searchFieldFocused: Bool
    @State private var saveWatcher: SaveHookWatcher?
    @SceneStorage("showCitations") private var showCitations = false
    @State private var sortOrder = [KeyPathComparator(\EntryRow.dateAdded, order: .reverse)]
    @AppStorage(Preferences.nameDisplay) private var nameDisplay = "abbreviated"

    var controller: DocumentController {
        DocumentController(document: $document, session: session, fileURL: fileURL, index: index)
    }

    var visibleRows: [EntryRow] {
        index.visibleRows(item: session.sidebar ?? .all, search: session.searchText, sortOrder: sortOrder, session: session)
    }

    var body: some View {
        let controller = self.controller
        let rows = visibleRows
        // Split into stages so each modifier chain is type-checked on its own
        // (as one expression it could exceed the compiler's type-checking time limit).
        commands(documentEvents(dialogs(searchAndToolbar(splitView(rows, controller), controller), controller), controller), controller, rows)
    }

    func splitView(_ rows: [EntryRow], _ controller: DocumentController) -> some View {
        @Bindable var session = session
        return NavigationSplitView {
            SidebarView(index: index, session: session, controller: controller)
                .navigationSplitViewColumnWidth(min: 190, ideal: 230)
        } content: {
            Group {
                if session.sidebar == .web {
                    WebGroupView(controller: controller)
                } else {
                    PublicationTable(rows: rows, index: index, session: session, sortOrder: $sortOrder, controller: controller)
                        .overlay { emptyState(rows) }
                        .safeAreaInset(edge: .top, spacing: 0) { externalHeader }
                        .safeAreaInset(edge: .top, spacing: 0) { combinedHeader }
                        .inspector(isPresented: $showCitations) {
                            CitationsDrawer(controller: controller)
                                .inspectorColumnWidth(min: 180, ideal: 220, max: 320)
                        }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { statusBar(rows) }
            .navigationSplitViewColumnWidth(min: 420, ideal: 700)
        } detail: {
            detail
                .navigationSplitViewColumnWidth(min: 340, ideal: 440)
        }
    }

    func searchAndToolbar(_ content: some View, _ controller: DocumentController) -> some View {
        @Bindable var session = session
        return content
        .searchable(text: $session.searchText, placement: .toolbar, prompt: "Search (author:knuth year:1984)")
        .searchFocused($searchFieldFocused)
        .onChange(of: session.searchFocused) { _, wanted in
            if wanted { searchFieldFocused = true; session.searchFocused = false }
        }
        .searchSuggestions {
            // BibDesk's recent searches.
            if session.searchText.isEmpty {
                let recent = Preferences.recentSearchList
                if !recent.isEmpty {
                    Section("Recent Searches") {
                        ForEach(recent, id: \.self) { Text($0).searchCompletion($0) }
                    }
                }
            }
        }
        .task(id: session.searchText) {
            // A search left in place for a moment counts as a recent search.
            guard !session.searchText.isEmpty else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { Preferences.rememberSearch(session.searchText) }
        }
        .toolbar { toolbar(controller) }
    }

    func dialogs(_ content: some View, _ controller: DocumentController) -> some View {
        @Bindable var session = session
        return content
        .sheet(item: $session.sheet) { sheet in
            SheetHost(kind: sheet, controller: controller, index: index)
        }
        .alert("Something Went Wrong", isPresented: Binding(get: { session.errorMessage != nil }, set: { if !$0 { session.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(session.errorMessage ?? "") }
        .alert(session.infoMessage ?? "", isPresented: Binding(get: { session.infoMessage != nil }, set: { if !$0 { session.infoMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .confirmationDialog(deleteTitle, isPresented: $session.confirmDelete) {
            let files = controller.selectedLinkedFiles.count
            Button("Delete", role: .destructive) { controller.delete(trashFiles: false) }
            if files > 0 {
                Button("Delete and Move \(files) Linked File\(files == 1 ? "" : "s") to Trash", role: .destructive) { controller.delete(trashFiles: true) }
            }
        } message: {
            Text("⌘Z restores the publications. Files moved to the Trash stay there until you empty it.")
        }
        .background {
            // Its own view, so the "Don't ask again" toggle applies to this dialog only.
            Color.clear
                .confirmationDialog(removeFromGroupTitle, isPresented: $session.confirmRemoveFromGroup) {
                    Button("Remove") { controller.removeFromCurrentGroup() }
                } message: {
                    Text("They stay in the library. ⌘Z puts them back in the group.")
                }
                .dialogSuppressionToggle("Don’t ask again", isSuppressed: Binding(
                    get: { !Preferences.defaults.bool(forKey: Preferences.warnRemoveFromGroup) },
                    set: { Preferences.defaults.set(!$0, forKey: Preferences.warnRemoveFromGroup) }))
        }
    }

    func documentEvents(_ content: some View, _ controller: DocumentController) -> some View {
        content
        .onChange(of: document.library) { _, lib in index.update(lib) }
        .onReceive(NotificationCenter.default.publisher(for: .libraryDisplayChanged)) { _ in
            index.invalidate(); index.update(document.library)
        }
        .task(id: fileURL) {
            // Save Document hook: watch the file for our own saves.
            saveWatcher?.stop()
            saveWatcher = fileURL.map { SaveHookWatcher(token: document.hookToken, url: $0) }
            // The first save of a new document lands before its URL is known.
            if let fileURL, SaveHooks.takePending(document.hookToken) { SaveHooks.run(path: fileURL.path) }
        }
        .onDisappear { saveWatcher?.stop() }
        .onChange(of: nameDisplay) { index.invalidate(); index.update(document.library) }
        .modifier(RegisterLibrary(controller: controller, isNewAndEmpty: fileURL == nil && document.library.entries.isEmpty))
        .task {
            index.update(document.library)
            if fileURL != nil { controller.hook(.openDocument, entries: []) }
            if ProcessInfo.processInfo.environment["BIBSTUDIO_BENCH_EDITS"] != nil { benchmarkEdits() }
        }
        .task(id: index.version) {
            // Keep Spotlight in step with the library, a few seconds after edits settle.
            guard let fileURL, index.version > 0 else { return }
            try? await Task.sleep(for: .seconds(3))
            if Task.isCancelled { return }
            let lib = document.library
            await Task.detached(priority: .utility) { await SpotlightIndexer.index(lib, fileURL: fileURL) }.value
        }
    }

    func commands(_ content: some View, _ controller: DocumentController, _ rows: [EntryRow]) -> some View {
        content
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
                  let target = SpotlightIndexer.parse(identifier: id), target.path == fileURL?.path,
                  let e = document.library.entry(citeKey: target.citeKey) else { return }
            session.sidebar = .all
            session.searchText = ""
            session.selection = [e.id]
        }
        .onChange(of: session.sidebar) { _, _ in
            // Keep only selected publications that are visible in the new view.
            let visible = Set(visibleRows.map(\.id))
            session.selection = session.selection.intersection(visible)
        }
        .onChange(of: session.sidebar) { _, item in
            if let item, item.isExternal, item != .web, session.externalEntries[item] == nil, !session.externalLoading.contains(item) {
                controller.refresh(item)
            }
        }
        .focusedSceneValue(\.documentController, controller)
        .focusedSceneValue(\.visibleRows, rows)
        .environment(\.documentController, controller)
        .onDeleteCommand { if controller.hasSelection && !session.isExternalSelected { session.confirmDelete = true } }
        .onCopyCommand { controller.hasSelection ? [NSItemProvider(object: Preferences.citation(for: controller.selectedKeys) as NSString)] : [] }
        .onPasteCommand(of: [.fileURL, .plainText]) { providers in handlePaste(providers, controller) }
        .dropDestination(for: URL.self) { urls, _ in
            for u in urls { if u.isFileURL { controller.importFile(u) } else { controller.importFromWeb(u) } }
            return true
        }
    }

    // MARK: Detail

    @ViewBuilder var detail: some View {
        let controller = self.controller
        if session.selection.count == 1, let id = session.selection.first {
            if document.library.entry(id: id) != nil {
                EntryEditor(controller: controller, entryID: id, isDuplicateKey: index.duplicateKeys.contains(index.rowsByID[id]?.citeKey ?? ""))
                    .id(id)
            } else if let e = session.externalEntry(id) {
                ExternalEntryView(entry: e, controller: controller)
            } else {
                noSelection
            }
        } else if session.selection.count > 1 {
            MultiSelectionView(controller: controller, count: session.selection.count)
        } else {
            noSelection
        }
    }

    var noSelection: some View {
        ContentUnavailableView("No Selection", systemImage: "books.vertical",
                               description: Text("Select a publication to edit it, or drop PDFs, .bib/.ris files or web links here."))
    }

    @ViewBuilder func emptyState(_ rows: [EntryRow]) -> some View {
        let item = session.sidebar ?? .all
        if item.isExternal {
            if session.externalLoading.contains(item) && rows.isEmpty {
                ProgressView("Loading…")
            } else if let err = session.externalErrors[item] {
                ContentUnavailableView {
                    Label("Couldn’t Load Group", systemImage: "exclamationmark.triangle")
                } description: { Text(err) } actions: {
                    if let host = session.browserCheckHosts[item], let url = URL(string: "https://\(host)") {
                        Button("Open \(host) in Web Group") { session.pendingWebURL = url; session.sidebar = .web }
                            .buttonStyle(.borderedProminent)
                    }
                    Button("Try Again") { controller.refresh(item) }
                }
            } else if rows.isEmpty {
                ContentUnavailableView("No Results", systemImage: "magnifyingglass")
            }
        } else if index.rows.isEmpty {
            ContentUnavailableView {
                Label("Empty Library", systemImage: "text.book.closed")
            } description: {
                Text("Add references by DOI, arXiv id or search, paste BibTeX/RIS, or drop PDFs and files here.")
            } actions: {
                Button("Add References…") { session.sheet = .importReferences(initialText: "") }
                    .buttonStyle(.borderedProminent)
            }
        } else if rows.isEmpty {
            if session.searchText.isEmpty {
                ContentUnavailableView("No Publications", systemImage: "tray")
            } else {
                ContentUnavailableView.search(text: session.searchText)
            }
        }
    }

    /// Shown when several groups are selected: whether publications must be in all of them.
    @ViewBuilder var combinedHeader: some View {
        if let groups = session.combinedGroups {
            @Bindable var session = session
            HStack(spacing: 8) {
                Image(systemName: "square.stack.3d.up").foregroundStyle(.secondary)
                Text("Publications in").font(.callout)
                Picker("Match", selection: $session.intersectGroups) {
                    Text("Any").tag(false)
                    Text("All").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Text("of \(groups.count) selected groups").font(.callout)
                if session.sidebarSelection.contains(where: \.isExternal) {
                    Text("· external groups can’t be combined").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.bar)
        }
    }

    /// Search-group query bar, or the import bar for other external groups.
    @ViewBuilder var externalHeader: some View {
        if let item = session.sidebar, item.isExternal, item != .web {
            HStack(spacing: 8) {
                if case .search(let name) = item, let g = index.searchGroups.first(where: { $0.name == name }) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    Text(g.server.name).font(.callout.weight(.medium))
                    Text(g.query).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Button("Edit…") { session.sheet = .searchGroup(existing: g) }.buttonStyle(.link)
                    if let p = session.searchPaging[item] {
                        Text("\(p.next) of \(p.total)").font(.caption).foregroundStyle(.tertiary).monospacedDigit()
                        if p.next < p.total {
                            Button("Load More") { controller.refresh(item, more: true) }.controlSize(.small)
                        }
                    }
                } else {
                    Image(systemName: item.icon).foregroundStyle(.secondary)
                    Text("These publications aren’t in your library until you import them.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if session.externalLoading.contains(item) { ProgressView().controlSize(.small) }
                Button { controller.refresh(item) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Refresh")
                Button("Import Selected") { controller.importSelectedExternal() }
                    .disabled(session.selection.isEmpty)
                    .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.bar)
        }
    }

    func statusBar(_ rows: [EntryRow]) -> some View {
        HStack(spacing: 8) {
            if let busy = session.busyMessage {
                ProgressView().controlSize(.small)
                Text(busy)
            } else {
                let total = (session.sidebar?.isExternal ?? false) ? rows.count : index.rows.count
                Text(rows.count == total ? "\(total) publication\(total == 1 ? "" : "s")" : "\(rows.count) of \(total) publications")
                if session.selection.count > 1 { Text("· \(session.selection.count) selected") }
            }
            Spacer()
            if document.encoding != .utf8 {
                Text(TextEncodings.name(document.encoding))
                    .help("This library is saved in \(TextEncodings.name(document.encoding)). Change it with Library ▸ Text Encoding.")
            }
            if !document.parseIssues.isEmpty {
                Button {
                    session.sheet = .errors
                } label: {
                    Label("\(document.parseIssues.count) parse issue\(document.parseIssues.count == 1 ? "" : "s")", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }
            if document.library.needsCrossrefSort && !Preferences.defaults.bool(forKey: Preferences.autoSortCrossrefs) {
                Button("Sort for Crossrefs") { controller.mutate { $0.sortForCrossrefs() } }
                    .buttonStyle(.link).help("BibTeX needs crossref parents after the entries that cite them")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
    }

    @ToolbarContentBuilder func toolbar(_ c: DocumentController) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("New Empty Publication") { c.newPublication() }
                Button("Add by DOI, arXiv or Search…") { session.sheet = .importReferences(initialText: "") }
                Button("Add from Text…") { session.sheet = .textImport }
                Divider()
                Button("New Smart Group…") { session.sheet = .smartGroup(existing: nil) }
                Button("New Search Group…") { session.sheet = .searchGroup(existing: nil) }
            } label: {
                Label("Add", systemImage: "plus")
            } primaryAction: {
                session.sheet = .importReferences(initialText: "")
            }
            .help("Add references by DOI, arXiv id, search, or BibTeX/RIS")

            Button { c.generateCiteKeys() } label: { Label("Generate Cite Key", systemImage: "key") }
                .disabled(!c.hasSelection || session.isExternalSelected)
                .help("Generate cite keys for the selection (⌘K)")

            Button { c.copy(.cite) } label: { Label("Copy Citation", systemImage: "quote.opening") }
                .disabled(!c.hasSelection)
                .help("Copy \\cite{…} for the selection")

            Button { c.openFiles() } label: { Label("Open", systemImage: "doc.viewfinder") }
                .disabled(!c.hasSelection)
                .help("Open linked file or URL")

            Toggle(isOn: $showCitations) { Label("Custom Citations", systemImage: "text.quote") }
                .help("Show custom cite commands (\\citet, \\citep…) to drag or copy")
        }
    }

    /// Times incremental index updates after single edits (BIBSTUDIO_BENCH_EDITS=1).
    func benchmarkEdits() {
        var lib = document.library
        guard let id = lib.entries.first?.id else { return }
        let t = Date()
        for i in 0..<20 {
            lib.updateEntry(id: id) { $0.set("note", string: "bench \(i)") }
            index.update(lib)
        }
        NSLog("TRACE edit+update avg %.1f ms", Date().timeIntervalSince(t) * 1000 / 20)
        let t2 = Date()
        for q in ["k", "kn", "knu", "knut", "knuth"] {
            _ = index.visibleRows(item: .all, search: q, sortOrder: sortOrder, session: session)
        }
        NSLog("TRACE search keystroke avg %.1f ms", Date().timeIntervalSince(t2) * 1000 / 5)
        let t3 = Date()
        _ = index.visibleRows(item: .all, search: "", sortOrder: [KeyPathComparator(\EntryRow.[sortKey: "Title"])], session: session)
        NSLog("TRACE sort by title %.1f ms", Date().timeIntervalSince(t3) * 1000)
        index.update(document.library)
    }

    var removeFromGroupTitle: String {
        let n = session.selection.count
        let group: String
        switch session.sidebar {
        case .group(let g)?: group = g
        case .fieldValue(_, let v)?: group = v
        default: group = "the group"
        }
        return "Remove \(n == 1 ? "this publication" : "\(n) publications") from “\(group)”?"
    }

    var deleteTitle: String {
        session.selection.count == 1 ? "Delete this publication?" : "Delete \(session.selection.count) publications?"
    }

    func handlePaste(_ providers: [NSItemProvider], _ c: DocumentController) {
        for p in providers {
            if p.canLoadObject(ofClass: URL.self) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in url.isFileURL ? c.importFile(url) : c.importFromWeb(url) }
                }
            } else if p.canLoadObject(ofClass: String.self) {
                _ = p.loadObject(ofClass: String.self) { text, _ in
                    guard let text else { return }
                    Task { @MainActor in c.pasteText(text) }
                }
            }
        }
    }
}

extension SidebarItem {
    var icon: String {
        switch self {
        case .all: return "books.vertical"
        case .lastImport: return "square.and.arrow.down"
        case .withFiles: return "doc.richtext"
        case .withoutFiles: return "doc.badge.ellipsis"
        case .recentlyAdded: return "clock"
        case .duplicates: return "square.on.square"
        case .incomplete: return "exclamationmark.circle"
        case .type: return "doc"
        case .fieldValue: return "tag"
        case .group: return "folder"
        case .smart: return "gearshape"
        case .url: return "link"
        case .script: return "terminal"
        case .search: return "magnifyingglass"
        case .web: return "globe"
        case .combined: return "square.stack.3d.up"
        }
    }
}
