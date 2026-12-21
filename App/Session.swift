import SwiftUI
import Observation
import UniformTypeIdentifiers
import BibCore

indirect enum SidebarItem: Hashable {
    case all
    case lastImport
    case withFiles
    case withoutFiles
    case recentlyAdded
    case duplicates
    case incomplete
    case type(String)
    case fieldValue(field: String, value: String)
    case group(String)
    case smart(String)
    case url(String)
    case script(String)
    case search(String)
    case web
    /// Several groups selected at once: publications in all (`intersect`) or any of them.
    case combined(Set<SidebarItem>, intersect: Bool)

    var isExternal: Bool {
        switch self {
        case .url, .script, .search, .web: return true
        default: return false
        }
    }
}

enum SheetKind: Identifiable {
    case importReferences(initialText: String)
    case smartGroup(existing: SmartGroup?)
    case urlGroup(existing: URLGroup?)
    case scriptGroup(existing: ScriptGroup?)
    case searchGroup(existing: SearchGroup?)
    case macros
    case documentInfo
    case findReplace
    case fieldOperation(FieldOperation)
    case export
    case errors
    case orphanedFiles
    case textImport
    case fileContentSearch
    case matchFiles([URL])

    enum FieldOperation: String { case add, remove, rename }

    var id: String {
        switch self {
        case .importReferences: return "import"
        case .smartGroup: return "smart"
        case .urlGroup: return "url"
        case .scriptGroup: return "script"
        case .searchGroup: return "search"
        case .macros: return "macros"
        case .documentInfo: return "info"
        case .findReplace: return "find"
        case .fieldOperation(let o): return "field-\(o.rawValue)"
        case .export: return "export"
        case .errors: return "errors"
        case .orphanedFiles: return "orphans"
        case .textImport: return "textImport"
        case .fileContentSearch: return "fileSearch"
        case .matchFiles: return "matchFiles"
        }
    }
}

/// State for one document window.
@MainActor
@Observable
final class Session {
    /// What the sidebar has selected (⌘-click selects several groups, like BibDesk).
    var sidebarSelection: Set<SidebarItem> = [.all]
    var intersectGroups = Preferences.defaults.bool(forKey: Preferences.intersectGroups) {
        didSet { Preferences.defaults.set(intersectGroups, forKey: Preferences.intersectGroups) }
    }

    /// The item the publication list shows. Several library groups combine;
    /// external groups (whose publications aren't in the library) can't, so with
    /// one of them in a multiple selection the library groups win.
    var sidebar: SidebarItem? {
        get {
            if sidebarSelection.count <= 1 { return sidebarSelection.first }
            let local = sidebarSelection.filter { !$0.isExternal }
            if local.count == 1 { return local.first }
            if local.isEmpty { return sidebarSelection.sorted { "\($0)" < "\($1)" }.first }
            return .combined(local, intersect: intersectGroups)
        }
        set { sidebarSelection = newValue.map { [$0] } ?? [] }
    }

    /// The groups being combined, when several are selected.
    var combinedGroups: Set<SidebarItem>? {
        if case .combined(let items, _)? = sidebar { return items }
        return nil
    }
    var selection: Set<UUID> = []
    var searchText = ""
    /// Set by Edit ▸ Find (⌘F) to put the cursor in the toolbar search field.
    var searchFocused = false
    var sheet: SheetKind?
    var busyMessage: String?
    var errorMessage: String?
    var infoMessage: String?
    var confirmDelete = false
    var confirmRemoveFromGroup = false
    /// Nonzero while hook output or hooked actions edit the document (no field hooks then).
    @ObservationIgnored var hooksSuspended = 0
    var lastImportIDs: [UUID] = []
    let sessionStart = Date()

    /// Publications of external groups, keyed by sidebar item.
    var externalEntries: [SidebarItem: [BibEntry]] = [:]
    var externalLoading: Set<SidebarItem> = []
    var externalErrors: [SidebarItem: String] = [:]
    /// Sites whose browser check stopped a group (offers to open them in the Web group).
    var browserCheckHosts: [SidebarItem: String] = [:]
    /// Search group paging: next start offset and total.
    var searchPaging: [SidebarItem: (next: Int, total: Int)] = [:]

    /// A page to show in the Web group (from the Open URL service).
    var pendingWebURL: URL?

    var texPreviewPDF: URL?
    var texPreviewLog = ""
    var texPreviewRunning = false

    var isExternalSelected: Bool { sidebar?.isExternal ?? false }

    func externalEntry(_ id: UUID) -> BibEntry? {
        for list in externalEntries.values { if let e = list.first(where: { $0.id == id }) { return e } }
        return nil
    }
}

/// All document operations, built per view update from the document binding.
@MainActor
struct DocumentController {
    var document: Binding<BibDocument>
    let session: Session
    let fileURL: URL?
    let index: LibraryIndex

    var library: Binding<BibLibrary> { document.library }
    var encoding: String.Encoding { document.wrappedValue.encoding }

    /// Library ▸ Text Encoding: the encoding the file is saved in from now on.
    func setEncoding(_ e: String.Encoding) {
        guard e != encoding else { return }
        document.wrappedValue.encoding = e
    }

    /// Library ▸ Reopen Using Encoding: reads the file again, interpreting its bytes
    /// in another encoding (for a file that was guessed wrong).
    func reopen(using e: String.Encoding) {
        guard let fileURL else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            guard let text = String(data: data, encoding: e) else {
                session.errorMessage = "“\(fileURL.lastPathComponent)” isn’t valid \(TextEncodings.name(e)) text."
                return
            }
            let result = BibParser.parse(text)
            var d = document.wrappedValue
            d.library = result.library
            d.parseIssues = result.issues
            d.encoding = e
            document.wrappedValue = d
            session.selection = []
        } catch {
            session.errorMessage = error.localizedDescription
        }
    }

    var lib: BibLibrary { library.wrappedValue }
    var baseDirectory: URL? { fileURL?.deletingLastPathComponent() }
    var settings: FieldSettings { Preferences.fields }

    func mutate(_ body: (inout BibLibrary) -> Void) {
        var copy = library.wrappedValue
        body(&copy)
        if copy != library.wrappedValue {
            if LibraryIndex.trace { NSLog("TRACE document write\n%@", Thread.callStackSymbols.prefix(14).joined(separator: "\n")) }
            let before = library.wrappedValue
            library.wrappedValue = copy
            fireEditHooks(before: before, after: copy)
        }
    }

    // MARK: Selection

    var selectedIDs: [UUID] {
        // Keep table order.
        let pos = index.positions
        return session.selection.sorted { (pos[$0] ?? .max) < (pos[$1] ?? .max) }
    }

    var selectedEntries: [BibEntry] {
        selectedIDs.compactMap { lib.entry(id: $0) ?? session.externalEntry($0) }
    }

    var selectedLibraryEntries: [BibEntry] { selectedIDs.compactMap { lib.entry(id: $0) } }
    var selectedKeys: [String] { selectedEntries.map(\.citeKey) }
    var hasSelection: Bool { !session.selection.isEmpty }

    func select(_ ids: [UUID]) {
        session.selection = Set(ids)
    }

    // MARK: Adding

    @discardableResult
    func add(_ entries: [BibEntry], forceGenerateKeys: Bool = false, select: Bool = true, isImport: Bool = true) -> [UUID] {
        var ids: [UUID] = []
        mutate { ids = $0.addPublications(entries, forceGenerateKeys: forceGenerateKeys) }
        if isImport, !ids.isEmpty { hook(.importPublications, entries: ids.compactMap { lib.entry(id: $0) }) }
        // Imported entries may carry Local-Url/Url fields: convert like BibDesk can.
        session.lastImportIDs = ids
        // BibDesk "Automatically download remote URLs when importing" (only links that look like PDFs).
        if Preferences.defaults.bool(forKey: Preferences.downloadOnImport) {
            let pdfIDs = ids.filter { id in
                lib.entry(id: id).map { e in e.linkedFiles.isEmpty && e.fields.contains { ($0.key == "url" || $0.key.hasPrefix("bdsk-url-")) && $0.value.expanded(with: .none).lowercased().hasSuffix(".pdf") } } ?? false
            }
            if !pdfIDs.isEmpty { downloadURLs(ids: pdfIDs) }
        }
        if select {
            // Stay in views the new entries belong to; otherwise show them in the library.
            switch session.sidebar {
            case .all?, .group?, .type?, .fieldValue?, .lastImport?: break
            default: session.sidebar = .all
            }
            session.selection = Set(ids)
        }
        if case .group(let g)? = session.sidebar {
            let keys = ids.compactMap { lib.entry(id: $0)?.citeKey }
            mutate { $0.addToGroup(g, keys: keys) }
        }
        return ids
    }

    func newPublication(crossref parent: BibEntry? = nil) {
        var e = BibEntry(type: "article", citeKey: "")
        if case .type(let t)? = session.sidebar { e.type = t }
        if case .fieldValue(let f, let v)? = session.sidebar { FieldGroups.add(v, to: f, in: &e, settings: settings) }
        if let parent {
            e.type = parent.normalizedType == "proceedings" ? "inproceedings" : parent.normalizedType == "book" ? "incollection" : e.type
            e.set("crossref", string: parent.citeKey)
        }
        add([e], forceGenerateKeys: true, isImport: false)
    }

    func importText(_ text: String, format: ReferenceFormat? = nil, baseURL: URL? = nil) -> Int {
        let entries = ReferenceImporter.parse(text, format: format, baseURL: baseURL)
        if !entries.isEmpty { add(entries) }
        return entries.count
    }

    func importFile(_ url: URL) {
        switch url.pathExtension.lowercased() {
        case "pdf": importPDF(url)
        case "aux": selectFromAux(url)
        default:
            guard let data = try? Data(contentsOf: url) else { return }
            let n = importText(BibParser.decode(data), baseURL: url)
            if n == 0 { session.errorMessage = "No references found in \(url.lastPathComponent)." }
        }
    }

    /// Creates an entry for a PDF: looks up a DOI/arXiv id found inside it,
    /// falling back to the PDF's own metadata, then attaches the file.
    func importPDF(_ url: URL) {
        session.busyMessage = "Reading \(url.lastPathComponent)…"
        let base = baseDirectory
        let session = self.session
        Task {
            let ids = await Task.detached { PDFMetadata.identifiers(in: url) }.value
            var entry: BibEntry? = nil
            for id in ids.prefix(3) {
                session.busyMessage = "Looking up \(id)…"
                if let e = try? await ReferenceFetcher().fetch(id) { entry = e; break }
            }
            var e = entry ?? PDFMetadata.fallbackEntry(for: url)
            e.attachFile(url, relativeTo: base)
            let added = add([e], forceGenerateKeys: entry == nil)
            if Preferences.defaults.bool(forKey: Preferences.autoFileOnAttach), let id = added.first { autoFile(ids: [id]) }
            session.busyMessage = nil
        }
    }

    func importFromWeb(_ url: URL) {
        session.busyMessage = "Loading \(url.host ?? url.absoluteString)…"
        let session = self.session
        Task {
            defer { session.busyMessage = nil }
            do {
                // Site-specific importers, then the page's metadata, BibTeX links and DOIs.
                let entries = url.isFileURL ? try await ExternalSources.load(url: url)
                    : try await SiteImporters.entries(url: url, adsToken: Keychain.read(Keychain.ads))
                if entries.isEmpty { session.errorMessage = "No citation information found on \(url.host ?? "the page")." } else { add(entries) }
            } catch {
                session.errorMessage = error.localizedDescription
            }
        }
    }

    func pasteText(_ text: String) {
        if importText(text) == 0 {
            session.sheet = .importReferences(initialText: text)
        }
    }

    /// BibDesk "Paste and Merge": merge pasted entries into existing ones with the same key.
    func pasteAndMerge(_ text: String) {
        let entries = ReferenceImporter.parse(text)
        var fresh: [BibEntry] = []
        var mergedIDs: [UUID] = []
        mutate { lib in
            for e in entries {
                if let existing = lib.entry(citeKey: e.citeKey) {
                    lib.editPublication(existing.id) { $0.merge(from: e) }
                    mergedIDs.append(existing.id)
                } else { fresh.append(e) }
            }
        }
        let added = add(fresh, select: false)
        select(mergedIDs + added)
    }

    // MARK: Editing

    func edit(_ id: UUID, _ body: (inout BibEntry) -> Void) {
        mutate { $0.editPublication(id, body) }
    }

    func generateCiteKeys() {
        let ids = selectedIDs
        if Self.hookScript(.willGenerateCiteKey) != nil {
            Task {
                await runHook(.willGenerateCiteKey, entries: ids.compactMap { lib.entry(id: $0) })
                performGenerateCiteKeys(ids)
            }
        } else {
            performGenerateCiteKeys(ids)
        }
    }

    private func performGenerateCiteKeys(_ ids: [UUID]) {
        let oldKeys = ids.compactMap { lib.entry(id: $0)?.citeKey }
        withoutHooks { mutate { $0.generateCiteKeys(for: ids) } }
        hook(.didGenerateCiteKey, entries: ids.compactMap { lib.entry(id: $0) }, field: "Cite Key", old: oldKeys,
             new: ids.compactMap { lib.entry(id: $0)?.citeKey })
    }

    /// Linked files of the selected publications that exist on disk.
    var selectedLinkedFiles: [URL] {
        selectedLibraryEntries.flatMap { $0.linkedFiles.compactMap { $0.resolvedURL(relativeTo: baseDirectory) } }
    }

    /// Deletes the selection; optionally moves its linked files to the Trash
    /// (BibDesk "Ask me to move deleted linked files to the trash"). The Trash keeps
    /// them recoverable, and ⌘Z restores the publications.
    func delete(trashFiles: Bool) {
        if trashFiles {
            let files = selectedLinkedFiles
            if !files.isEmpty { NSWorkspace.shared.recycle(files) }
        }
        delete()
    }

    func delete() {
        let ids = session.selection
        hook(.willDeletePublications, entries: selectedLibraryEntries)
        mutate { $0.removeEntries(ids: ids) }
        session.selection = []
    }

    var canRemoveFromCurrentGroup: Bool {
        switch session.sidebar {
        case .group?, .fieldValue?: return true
        default: return false
        }
    }

    /// BibDesk's "Warn before removing from a group" (Settings ▸ General).
    func requestRemoveFromCurrentGroup() {
        if Preferences.defaults.bool(forKey: Preferences.warnRemoveFromGroup) { session.confirmRemoveFromGroup = true }
        else { removeFromCurrentGroup() }
    }

    func removeFromCurrentGroup() {
        guard let item = session.sidebar else { return }
        let keys = Set(selectedKeys)
        switch item {
        case .group(let g): mutate { $0.removeFromGroup(g, keys: keys) }
        case .fieldValue(let f, let v):
            for id in selectedIDs { edit(id) { FieldGroups.remove(v, from: f, in: &$0, settings: settings) } }
        default: break
        }
    }

    func duplicate() {
        let copies = selectedLibraryEntries.map { e in
            BibEntry(type: e.type, citeKey: e.citeKey, fields: e.fields.filter { !BibSpecialFields.isManaged($0.name) })
        }
        add(copies, forceGenerateKeys: true, isImport: false)
    }

    func duplicateTitleToBooktitle() {
        for e in selectedLibraryEntries {
            guard let t = e.value("title") else { continue }
            edit(e.id) { $0.set("booktitle", t) }
        }
    }

    func selectParent() {
        guard let e = selectedLibraryEntries.first, let p = lib.crossrefParent(of: e) else { return }
        session.sidebar = .all
        select([p.id])
    }

    func selectCrossrefs() {
        let parents = selectedLibraryEntries.compactMap { lib.crossrefParent(of: $0)?.id }
        let children = selectedLibraryEntries.flatMap { lib.crossrefChildren(of: $0).map(\.id) }
        session.sidebar = .all
        select(Array(Set(parents + children)))
    }

    func addField(_ name: String, value: String = "") {
        for id in selectedIDs { edit(id) { e in if !e.hasField(name) { e.set(name, string: value.isEmpty ? "?" : value) } } }
    }

    func removeField(_ name: String) {
        for id in selectedIDs { edit(id) { $0.set(name, nil) } }
    }

    func renameField(_ old: String, to new: String) {
        mutate { $0.renameField(old, to: new, in: session.selection.isEmpty ? nil : session.selection) }
    }

    func toggleBoolean(_ field: String, id: UUID) {
        edit(id) { e in e.set(field, string: e.bool(field) ? nil : "1") }
    }

    func setRating(_ rating: Int, field: String = "Rating", id: UUID) {
        edit(id) { $0.set(field, string: rating == 0 ? nil : String(rating)) }
    }

    /// BibDesk's "Convert File and URL Fields": adds Bdsk-File / Bdsk-Url links for
    /// Local-Url, Url and Doi (plus JabRef `file` and `pdf`), keeping the original fields.
    func convertFileAndURLFields() {
        var converted = 0
        let s = settings
        let base = baseDirectory
        mutate { lib in
            for e in lib.entries {
                var c = e
                // JabRef / pdf fields BibDesk doesn't know about become linked files too.
                if !c.hasBibDeskLinks {
                    for p in c.string("file", macros: .none).map(LinkedFileCodec.parseJabRef) ?? [] {
                        let u = p.hasPrefix("/") ? URL(fileURLWithPath: p) : (base?.appendingPathComponent(p) ?? URL(fileURLWithPath: p))
                        if FileManager.default.fileExists(atPath: u.path) { c.attachFile(u.standardizedFileURL, relativeTo: base) }
                    }
                    if let p = c.string("pdf", macros: .none) {
                        let u = p.hasPrefix("/") ? URL(fileURLWithPath: p) : (base?.appendingPathComponent(p) ?? URL(fileURLWithPath: p))
                        if FileManager.default.fileExists(atPath: u.path) { c.attachFile(u.standardizedFileURL, relativeTo: base) }
                    }
                }
                c.addBibDeskLinkFields(settings: s, baseDirectory: base)
                if c != e { converted += 1; lib.replaceEntry(c) }
            }
        }
        session.infoMessage = converted == 0 ? "No file or URL fields to convert." : "Added BibDesk link fields to \(converted) publication\(converted == 1 ? "" : "s")."
    }

    // MARK: Copy

    enum CopyFormat: String, CaseIterable, Identifiable {
        case cite = "TeX Cite Command", bibtex = "BibTeX Record", minimal = "Minimal BibTeX Record", ris = "RIS Record"
        case richText = "Rich Text", pdf = "PDF", latex = "LaTeX", amsrefs = "Amsrefs LaTeX", url = "Item URL", text = "Formatted Text"
        case cslJSON = "CSL-JSON", mods = "MODS XML"
        var id: String { rawValue }
    }

    /// BibDesk "Copy Using Template" with one of the user's templates.
    func copy(usingTemplate url: URL) {
        let entries = selectedEntries
        guard !entries.isEmpty else { return }
        let text = TemplateLibrary.render(custom: url, entries: entries, library: lib, fileURL: fileURL)
        switch url.pathExtension.lowercased() {
        case "html", "htm": Pasteboard.copyHTML(text)
        case "rtf":
            if let data = text.data(using: .utf8), let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
                NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([attr])
            }
        default: Pasteboard.copy(text)
        }
    }

    /// BibTeX for the selection, for the share sheet.
    var shareText: String { ReferenceExporter.bibTeX(selectedEntries, from: lib, options: Preferences.writerOptions) }

    func copy(_ format: CopyFormat) {
        let entries = selectedEntries
        guard !entries.isEmpty else { return }
        let m = lib.macroResolver
        switch format {
        case .cite: Pasteboard.copy(Preferences.citation(for: entries.map(\.citeKey)))
        case .bibtex: Pasteboard.copy(ReferenceExporter.bibTeX(entries, from: lib, options: Preferences.writerOptions))
        case .minimal: Pasteboard.copy(ReferenceExporter.minimalBibTeX(entries, options: Preferences.writerOptions))
        case .ris: Pasteboard.copy(ReferenceExporter.ris(entries, macros: m))
        case .amsrefs: Pasteboard.copy(ReferenceExporter.amsrefs(entries, macros: m))
        case .cslJSON: Pasteboard.copy(ReferenceExporter.cslJSON(entries, macros: m))
        case .mods: Pasteboard.copy(ReferenceExporter.mods(entries, macros: m))
        case .url: Pasteboard.copy(entries.compactMap { $0.linkedURLs.first?.absoluteString }.joined(separator: "\n"))
        case .text: Pasteboard.copy(TemplateLibrary.render(.text, entries: entries, library: lib, fileURL: fileURL))
        case .richText:
            let html = TemplateLibrary.render(.html, entries: entries, library: lib, fileURL: fileURL)
            Pasteboard.copyHTML(html)
        case .latex, .pdf:
            let bib = ReferenceExporter.bibTeX(entries, from: lib)
            let keys = entries.map(\.citeKey)
            session.busyMessage = "Running BibTeX…"
            let session = self.session
            let preamble = lib.preamble
            Task {
                defer { session.busyMessage = nil }
                do {
                    let out = try await Preferences.texPreview.run(citeKeys: keys, bibTeX: bib, preamble: preamble, latex: format == .pdf)
                    if format == .latex { Pasteboard.copy(out.bbl) } else if let pdf = out.pdf { Pasteboard.copyPDF(pdf) }
                } catch { session.errorMessage = error.localizedDescription }
            }
        }
    }

    // MARK: Files

    func openFiles() {
        for e in selectedEntries {
            if let url = e.linkedFiles.lazy.compactMap({ $0.resolvedURL(relativeTo: baseDirectory) }).first { NSWorkspace.shared.open(url) }
            else if let url = e.linkedURLs.first { NSWorkspace.shared.open(url) }
        }
    }

    func revealFiles() {
        let urls = selectedEntries.flatMap { $0.linkedFiles.compactMap { $0.resolvedURL(relativeTo: baseDirectory) } }
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    func openURLs() {
        for e in selectedEntries { for u in e.linkedURLs { NSWorkspace.shared.open(u) } }
    }

    /// Moves linked files into the papers folder using the AutoFile format.
    func autoFile(ids: [UUID]? = nil) {
        let targets = ids ?? selectedIDs
        if Self.hookScript(.willAutoFile) != nil {
            Task {
                await runHook(.willAutoFile, entries: targets.compactMap { lib.entry(id: $0) })
                performAutoFile(targets, quiet: ids != nil)
            }
        } else {
            performAutoFile(targets, quiet: ids != nil)
        }
    }

    private func performAutoFile(_ targets: [UUID], quiet: Bool) {
        let filer = Preferences.autoFiler
        var moved = 0
        var failures: [String] = []
        var oldPaths: [String] = [], newPaths: [String] = []
        var filed: [UUID] = []
        for id in targets {
            guard let e = lib.entry(id: id) else { continue }
            var updated = e
            for file in e.linkedFiles {
                guard let url = file.resolvedURL(relativeTo: baseDirectory) else { continue }
                let dest = filer.destination(for: url, entry: e, documentURL: fileURL, library: lib)
                if dest.standardizedFileURL == url.standardizedFileURL { continue }
                do {
                    let final = try AutoFiler.move(url, to: dest)
                    updated.removeLinkedFile(file)
                    updated.attachFile(final, relativeTo: baseDirectory)
                    moved += 1
                    oldPaths.append(url.path); newPaths.append(final.path)
                } catch { failures.append("\(url.lastPathComponent): \(error.localizedDescription)") }
            }
            if updated != e { withoutHooks { edit(id) { $0 = updated } }; filed.append(id) }
        }
        if !filed.isEmpty { hook(.didAutoFile, entries: filed.compactMap { lib.entry(id: $0) }, old: oldPaths, new: newPaths) }
        if !failures.isEmpty { session.errorMessage = failures.joined(separator: "\n") }
        else if !quiet { session.infoMessage = moved == 0 ? "Files are already filed." : "Filed \(moved) file\(moved == 1 ? "" : "s") in \(filer.papersFolder.lastPathComponent)." }
    }

    /// Downloads remote URLs that point to files (PDFs) and attaches them.
    func downloadURLs(ids: [UUID]? = nil) {
        let entries = ids.map { $0.compactMap { lib.entry(id: $0) } } ?? selectedLibraryEntries
        let quiet = ids != nil
        let targets = entries.compactMap { e -> (UUID, URL)? in
            let candidates = e.fields.filter { $0.key.hasPrefix("bdsk-url-") || $0.key == "url" }.compactMap { URL(string: $0.value.expanded(with: .none)) }
            guard let u = candidates.first(where: { $0.pathExtension.lowercased() == "pdf" }) ?? candidates.first else { return nil }
            return (e.id, u)
        }
        guard !targets.isEmpty else { if !quiet { session.infoMessage = "No URLs to download." }; return }
        let folder = Preferences.autoFiler.papersFolder
        let base = baseDirectory
        let session = self.session
        session.busyMessage = "Downloading \(targets.count) file\(targets.count == 1 ? "" : "s")…"
        Task {
            defer { session.busyMessage = nil }
            var failed: [String] = []
            for (id, url) in targets {
                do {
                    let (tmp, resp) = try await BibNetwork.session.download(for: BibNetwork.request(url))
                    let mime = (resp as? HTTPURLResponse)?.mimeType ?? ""
                    guard mime.contains("pdf") || url.pathExtension.lowercased() == "pdf" else { failed.append("\(url.host ?? ""): not a PDF (\(mime))"); continue }
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    var dest = folder.appendingPathComponent(resp.suggestedFilename ?? url.lastPathComponent)
                    if dest.pathExtension.isEmpty { dest.appendPathExtension("pdf") }
                    var n = 1
                    while FileManager.default.fileExists(atPath: dest.path) {
                        dest = folder.appendingPathComponent("\(dest.deletingPathExtension().lastPathComponent)-\(n).pdf"); n += 1
                    }
                    try FileManager.default.moveItem(at: tmp, to: dest)
                    edit(id) { $0.attachFile(dest, relativeTo: base) }
                    if Preferences.defaults.bool(forKey: Preferences.autoFileOnAttach) { autoFile(ids: [id]) }
                } catch { failed.append("\(url.absoluteString): \(error.localizedDescription)") }
            }
            if !failed.isEmpty { session.errorMessage = failed.joined(separator: "\n") }
        }
    }

    /// BibDesk "Send to LyX": inserts the citation through LyX's server pipe.
    func sendToLyX() {
        let candidates = ["~/.lyx/lyxpipe.in", "~/Library/Application Support/LyX-2.4/.lyxpipe.in", "~/Library/Application Support/LyX-2.3/.lyxpipe.in"].map(\.expandingTilde)
        guard let pipe = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }),
              let h = FileHandle(forWritingAtPath: pipe) else {
            session.errorMessage = "LyX's server pipe wasn't found. Turn on the LyX server in LyX ▸ Settings ▸ Paths."
            return
        }
        h.write(Data("LYXCMD:bibstudio:citation-insert:\(selectedKeys.joined(separator: ","))\n".utf8))
        try? h.close()
    }

    // MARK: Selection commands

    func selectFromAux(_ url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let keys = Set(AuxFile.citedKeys(in: text).map { $0.lowercased() })
        let ids = lib.entries.filter { keys.contains($0.citeKey.lowercased()) }.map(\.id)
        session.sidebar = .all
        select(ids)
        let missing = keys.count - ids.count
        session.infoMessage = "Selected \(ids.count) cited publication\(ids.count == 1 ? "" : "s")" + (missing > 0 ? "; \(missing) cited key\(missing == 1 ? " is" : "s are") not in this library." : ".")
    }

    func selectDuplicates() { session.sidebar = .all; select(lib.exactDuplicates().flatMap { $0.dropFirst() }) }
    func selectPossibleDuplicates() { session.sidebar = .duplicates; session.selection = index.duplicateIDs }
    func selectIncomplete() { session.sidebar = .incomplete; session.selection = [] }

    func invertSelection(visible: [EntryRow]) {
        session.selection = Set(visible.map(\.id)).subtracting(session.selection)
    }

    // MARK: Groups

    func newStaticGroup(withSelection: Bool) {
        var name = "Untitled Group"
        var n = 2
        let existing = Set(lib.staticGroups.map(\.name))
        while existing.contains(name) { name = "Untitled Group \(n)"; n += 1 }
        let keys = withSelection ? selectedKeys : []
        mutate { $0.staticGroups.append(StaticGroup(name: name, keys: keys)) }
        session.sidebar = .group(name)
    }

    /// BibDesk "New Field Group With Selection": put the selection into a field group value.
    func addSelection(toField field: String, value: String) {
        for id in selectedIDs { edit(id) { FieldGroups.add(value, to: field, in: &$0, settings: settings) } }
        session.sidebar = .fieldValue(field: field, value: value)
    }

    func saveSmartGroup(_ g: SmartGroup, replacing old: SmartGroup?) {
        mutate { lib in
            var groups = lib.smartGroups
            if let old, let i = groups.firstIndex(where: { $0.name == old.name }) { groups[i] = g } else { groups.append(g) }
            lib.smartGroups = groups
        }
        session.sidebar = .smart(g.name)
    }

    func deleteGroup(_ item: SidebarItem) {
        mutate { lib in
            switch item {
            case .group(let n): lib.staticGroups.removeAll { $0.name == n }
            case .smart(let n): lib.smartGroups.removeAll { $0.name == n }
            case .url(let n): lib.urlGroups.removeAll { $0.name == n }
            case .script(let n): lib.scriptGroups.removeAll { $0.name == n }
            case .search(let n): lib.searchGroups.removeAll { $0.name == n }
            default: break
            }
        }
        session.externalEntries[item] = nil
        if session.sidebar == item { session.sidebar = .all }
    }

    // MARK: External groups

    func refresh(_ item: SidebarItem, more: Bool = false) {
        let session = self.session
        let lib = self.lib
        session.externalLoading.insert(item)
        session.externalErrors[item] = nil
        session.browserCheckHosts[item] = nil
        let trace = LibraryIndex.trace
        if trace { NSLog("TRACE refresh start %@ groups=%d", "\(item)", lib.searchGroups.count) }
        Task {
            defer {
                session.externalLoading.remove(item)
                if trace { NSLog("TRACE refresh end %@ entries=%d error=%@", "\(item)", session.externalEntries[item]?.count ?? -1, session.externalErrors[item] ?? "none") }
            }
            do {
                var entries: [BibEntry]
                switch item {
                case .url(let name):
                    guard let g = lib.urlGroups.first(where: { $0.name == name }) else { return }
                    entries = try await ExternalSources.load(url: g.url)
                case .script(let name):
                    guard let g = lib.scriptGroups.first(where: { $0.name == name }) else { return }
                    entries = try await ExternalSources.run(script: URL(fileURLWithPath: g.scriptPath.expandingTilde), arguments: g.argumentList)
                case .search(let name):
                    guard let g = lib.searchGroups.first(where: { $0.name == name }) else { return }
                    let start = more ? (session.searchPaging[item]?.next ?? 0) : 0
                    let key = g.server.needsAPIKey ? Keychain.read(Keychain.webOfScience) : nil
                    let r = try await SearchClient(webOfScienceKey: key).search(g.server, query: g.query, start: start, count: 25)
                    entries = (more ? session.externalEntries[item] ?? [] : []) + r.entries
                    session.searchPaging[item] = (start + r.entries.count, r.total)
                default: return
                }
                // External entries get keys so they can be cited and imported.
                let gen = Preferences.citeKeyGenerator
                var taken = Set<String>()
                for i in entries.indices where entries[i].citeKey.isEmpty {
                    entries[i].citeKey = gen.generate(for: entries[i], existingKeys: taken)
                    taken.insert(entries[i].citeKey)
                }
                session.externalEntries[item] = entries
            } catch {
                session.browserCheckHosts[item] = (error as? BrowserCheckError)?.host
                session.externalErrors[item] = error.localizedDescription
            }
        }
    }

    /// Adds a search group (e.g. from a bookmark), renaming it if the name is taken.
    func addSearchGroup(_ g: SearchGroup) {
        var group = g
        var n = 2
        while lib.searchGroups.contains(where: { $0.name == group.name }) { group.name = "\(g.name) \(n)"; n += 1 }
        mutate { $0.searchGroups.append(group) }
        session.sidebar = .search(group.name)
        refresh(.search(group.name))
    }

    func refreshAllExternal() {
        for g in lib.urlGroups { refresh(.url(g.name)) }
        for g in lib.scriptGroups { refresh(.script(g.name)) }
        for g in lib.searchGroups { refresh(.search(g.name)) }
    }

    /// BibDesk "Merge In External Publications": copy selected external entries into the library.
    func importSelectedExternal() {
        let entries = session.selection.compactMap { session.externalEntry($0) }
        guard !entries.isEmpty else { return }
        let fresh = entries.map { BibEntry(type: $0.type, citeKey: $0.citeKey, fields: $0.fields) }
        add(fresh)
    }

    // MARK: Export

    /// The exported file: text formats as one file, RTFD as a package, Word via
    /// the RTF export converted by AppKit (as BibDesk's doc template did).
    func exportFile(_ format: ExportFormat, selectionOnly: Bool) throws -> FileWrapper {
        let data = exportData(format, selectionOnly: selectionOnly)
        guard let type = format.richDocumentType else { return FileWrapper(regularFileWithContents: data) }
        let rich = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        let range = NSRange(location: 0, length: rich.length)
        if type == .rtfd { return try rich.fileWrapper(from: range, documentAttributes: [.documentType: type]) }
        return FileWrapper(regularFileWithContents: try rich.data(from: range, documentAttributes: [.documentType: type]))
    }

    func exportData(_ format: ExportFormat, selectionOnly: Bool) -> Data {
        exportData(format, entries: selectionOnly ? selectedEntries : lib.entries, wholeLibrary: !selectionOnly)
    }

    /// The export of `entries`; `wholeLibrary` writes BibTeX with macros, preamble and groups.
    func exportData(_ format: ExportFormat, entries: [BibEntry], wholeLibrary: Bool) -> Data {
        let m = lib.macroResolver
        let text: String
        switch format {
        case .bibtex:
            if !wholeLibrary { text = ReferenceExporter.bibTeX(entries, from: lib, options: Preferences.writerOptions) }
            else { text = BibWriter.write(lib, options: Preferences.writerOptions) }
        case .minimal: text = ReferenceExporter.minimalBibTeX(entries, options: Preferences.writerOptions)
        case .ris: text = ReferenceExporter.ris(entries, macros: m)
        case .refer: text = ReferenceExporter.refer(entries, macros: m)
        case .mods: text = ReferenceExporter.mods(entries, macros: m)
        case .cslJSON: text = ReferenceExporter.cslJSON(entries, macros: m)
        case .amsrefs: text = ReferenceExporter.amsrefs(entries, macros: m)
        case .html: text = TemplateLibrary.render(.html, entries: entries, library: lib, fileURL: fileURL)
        case .rss: text = TemplateLibrary.render(.rss, entries: entries, library: lib, fileURL: fileURL)
        case .text: text = TemplateLibrary.render(.text, entries: entries, library: lib, fileURL: fileURL)
        case .rtf, .rtfd, .doc, .docx: text = TemplateLibrary.render(.rtf, entries: entries, library: lib, fileURL: fileURL)
        case .custom(let url):
            text = TemplateLibrary.render(custom: url, entries: entries, library: lib, fileURL: fileURL)
        }
        return Data(text.utf8)
    }
}

enum ExportFormat: Hashable, Identifiable {
    case bibtex, minimal, ris, refer, mods, cslJSON, amsrefs, html, rss, text, rtf, rtfd, doc, docx
    case custom(URL)

    static let builtIn: [ExportFormat] = [.bibtex, .minimal, .ris, .refer, .mods, .cslJSON, .amsrefs, .html, .rss, .rtf, .rtfd, .docx, .doc, .text]

    /// Formatted documents made from the RTF export (BibDesk's doc / RTFD templates).
    var richDocumentType: NSAttributedString.DocumentType? {
        switch self {
        case .doc: return .docFormat
        case .docx: return .officeOpenXML
        case .rtfd: return .rtfd
        default: return nil
        }
    }

    var id: String { label }

    var label: String {
        switch self {
        case .bibtex: return "BibTeX"
        case .minimal: return "Minimal BibTeX"
        case .ris: return "RIS"
        case .refer: return "Refer / EndNote"
        case .mods: return "MODS XML"
        case .cslJSON: return "CSL-JSON"
        case .amsrefs: return "Amsrefs LaTeX"
        case .html: return "HTML"
        case .rss: return "RSS"
        case .text: return "Plain Text"
        case .rtf: return "Rich Text (RTF)"
        case .rtfd: return "Rich Text with Attachments (RTFD)"
        case .docx: return "Word (.docx)"
        case .doc: return "Word 97–2004 (.doc)"
        case .custom(let u): return "Template: " + u.deletingPathExtension().lastPathComponent
        }
    }

    var fileExtension: String {
        switch self {
        case .bibtex, .minimal: return "bib"
        case .ris: return "ris"
        case .refer: return "enw"
        case .mods: return "xml"
        case .cslJSON: return "json"
        case .amsrefs: return "tex"
        case .html: return "html"
        case .rss: return "rss"
        case .text: return "txt"
        case .rtf: return "rtf"
        case .rtfd: return "rtfd"
        case .docx: return "docx"
        case .doc: return "doc"
        case .custom(let u): return u.pathExtension.isEmpty ? "txt" : u.pathExtension
        }
    }
}

extension EnvironmentValues {
    @Entry var documentController: DocumentController? = nil
}

extension FocusedValues {
    @Entry var documentController: DocumentController?
    @Entry var visibleRows: [EntryRow]?
}
