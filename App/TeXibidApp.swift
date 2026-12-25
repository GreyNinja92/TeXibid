import SwiftUI
import UniformTypeIdentifiers
import BibCore

@main
struct TeXibidApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        FormerName.bringOver()
        Preferences.registerDefaults()
    }

    var body: some Scene {
        DocumentGroup(newDocument: BibDocument()) { file in
            ContentView(document: file.$document, fileURL: file.fileURL)
                .frame(minWidth: 960, minHeight: 540)
                .modifier(LaunchUpdateCheck())
        }
        .defaultSize(width: 1320, height: 820)
        .commands { LibraryCommands() }

        Settings {
            SettingsView()
        }

        Window("TeXibid Help", id: HelpCenter.windowID) {
            HelpView()
        }
        .defaultSize(width: 980, height: 700)

        Window("Software Update", id: Updater.windowID) {
            UpdateView()
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)
    }
}

/// The menu bar, modelled on BibDesk's MainMenu.
struct LibraryCommands: Commands {
    @FocusedValue(\.documentController) private var c
    @FocusedValue(\.visibleRows) private var rows
    @Environment(\.newDocument) private var newDocument

    var hasSel: Bool { c?.hasSelection ?? false }
    var lib: Bool { c != nil && !(c?.session.isExternalSelected ?? false) }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            CheckForUpdatesButton()
        }
        CommandGroup(replacing: .help) {
            HelpCommands()
        }

        // File
        CommandGroup(after: .newItem) {
            Divider()
            Button("New Publication") { c?.newPublication() }
                .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(c == nil)
            Button("New Publication with Crossref") { if let p = c?.selectedLibraryEntries.first { c?.newPublication(crossref: p) } }
                .disabled(!hasSel || !lib)
            Menu("New Publications From") {
                Button("DOI, arXiv or Search…") { c?.session.sheet = .importReferences(initialText: "") }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Clipboard") { if let s = NSPasteboard.general.string(forType: .string) { c?.pasteText(s) } }
                Button("File…") { pickFiles { urls in urls.forEach { c?.importFile($0) } } }
                Button("Web Page…") { askURL { c?.importFromWeb($0) } }
                Button("Text…") { c?.session.sheet = .textImport }
            }
            .disabled(c == nil)
        }
        CommandGroup(after: .newItem) {
            Button("Open Using Filter…") { OpenUsingFilter.run(newDocument: newDocument) }
        }
        CommandGroup(replacing: .importExport) {
            Button("Export…") { c?.session.sheet = .export }
                .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(c == nil)
        }
        CommandGroup(replacing: .printItem) {
            Button("Print…") { if let c { Printing.print(c.lib.entries, controller: c) } }
                .keyboardShortcut("p").disabled(c == nil)
            Button("Print Selection…") { if let c { Printing.print(c.selectedEntries, controller: c) } }
                .disabled(!hasSel)
        }

        // Edit
        CommandGroup(after: .pasteboard) {
            Divider()
            Menu("Copy As") {
                ForEach(DocumentController.CopyFormat.allCases) { f in
                    Button(f.rawValue) { c?.copy(f) }
                }
            }
            .disabled(!hasSel)
            Button("Copy BibTeX") { c?.copy(.bibtex) }
                .keyboardShortcut("c", modifiers: [.command, .option]).disabled(!hasSel)
            Button("Paste and Merge") { if let s = NSPasteboard.general.string(forType: .string) { c?.pasteAndMerge(s) } }
                .keyboardShortcut("v", modifiers: [.command, .option]).disabled(c == nil)
            Divider()
            Button("Select None") { c?.session.selection = [] }.disabled(!hasSel)
            Button("Invert Selection") { c?.invertSelection(visible: rows ?? []) }
                .keyboardShortcut("i", modifiers: [.command, .option]).disabled(c == nil)
        }
        CommandGroup(after: .textEditing) {
            Button("Find") { c?.session.searchFocused = true }
                .keyboardShortcut("f").disabled(c == nil)
            Button("Find and Replace…") { c?.session.sheet = .findReplace }
                .keyboardShortcut("f", modifiers: [.command, .option]).disabled(!lib)
            Button("Search Linked Files…") { c?.session.sheet = .fileContentSearch }
                .keyboardShortcut("f", modifiers: [.command, .shift, .option]).disabled(c == nil)
        }

        // View
        CommandMenu("View Options") {
            if let c { Menu("Columns") { ColumnsMenu(index: c.index) } }
            Toggle("Sort Field Groups by Count", isOn: Binding(
                get: { Preferences.defaults.bool(forKey: Preferences.groupSortByCount) },
                set: { Preferences.defaults.set($0, forKey: Preferences.groupSortByCount) }))
            Divider()
            // BibDesk's "Union / Intersection of Selected Groups" (⌘-click several groups).
            Picker("Selected Groups", selection: Binding(
                get: { c?.session.intersectGroups ?? Preferences.defaults.bool(forKey: Preferences.intersectGroups) },
                set: { if let c { c.session.intersectGroups = $0 } else { Preferences.defaults.set($0, forKey: Preferences.intersectGroups) } })) {
                Text("Show Publications in Any Selected Group").tag(false)
                Text("Show Publications in All Selected Groups").tag(true)
            }
            .pickerStyle(.inline)
        }

        // Database (BibDesk's "Database" menu)
        CommandMenu("Library") {
            Button("Document Info…") { c?.session.sheet = .documentInfo }.disabled(c == nil)
            Button("Macros & Preamble…") { c?.session.sheet = .macros }.disabled(c == nil)
            // BibDesk's document encoding: what the file is saved in.
            Menu("Text Encoding") {
                ForEach(TextEncodings.choices, id: \.rawValue) { e in
                    Toggle(TextEncodings.name(e), isOn: Binding(get: { c?.encoding == e }, set: { if $0 { c?.setEncoding(e) } }))
                }
            }
            .disabled(c == nil)
            Menu("Reopen Using Encoding") {
                ForEach(TextEncodings.choices, id: \.rawValue) { e in
                    Button(TextEncodings.name(e)) { if let c, confirmReopen(c, e) { c.reopen(using: e) } }
                }
            }
            .disabled(c?.fileURL == nil)
            Button("Convert File and URL Fields") { c?.convertFileAndURLFields() }.disabled(c == nil)
            Divider()
            Button("New Smart Group…") { c?.session.sheet = .smartGroup(existing: nil) }.disabled(c == nil)
            Button("New Static Group") { c?.newStaticGroup(withSelection: false) }.disabled(c == nil)
            Button("New Static Group with Selection") { c?.newStaticGroup(withSelection: true) }.disabled(!hasSel || !lib)
            Button("New Field Group with Selection…") {
                guard let c else { return }
                askText("Field group", fields: ["Field", "Value"], defaults: [Preferences.defaults.string(forKey: Preferences.groupField) ?? "Keywords", ""]) { v in
                    c.addSelection(toField: v[0], value: v[1])
                }
            }
            .disabled(!hasSel || !lib)
            Button("New External File Group…") { c?.session.sheet = .urlGroup(existing: nil) }.disabled(c == nil)
            Button("New Script Group…") { c?.session.sheet = .scriptGroup(existing: nil) }.disabled(c == nil)
            Button("New Search Group…") { c?.session.sheet = .searchGroup(existing: nil) }.disabled(c == nil)
            Button("Refresh All External Groups") { c?.refreshAllExternal() }
                .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(c == nil)
            Button("Merge In External Publications") { c?.importSelectedExternal() }.disabled(!(c?.session.isExternalSelected ?? false) || !hasSel)
            Divider()
            Button("Select Duplicates") { c?.selectDuplicates() }.disabled(c == nil)
            Button("Select Possible Duplicates") { c?.selectPossibleDuplicates() }.disabled(c == nil)
            Button("Select Incomplete Publications") { c?.selectIncomplete() }.disabled(c == nil)
            Button("Select Publications from .aux File…") { pickFiles(types: ["aux"]) { urls in if let u = urls.first { c?.selectFromAux(u) } } }.disabled(c == nil)
            Button("Select Crossrefs") { c?.selectCrossrefs() }.disabled(!hasSel || !lib)
            Button("Sort Publications for Crossrefs") { c?.mutate { $0.sortForCrossrefs() } }.disabled(c == nil)
            Divider()
            Button("Parse Errors…") { c?.session.sheet = .errors }.disabled(c == nil)
            Button("Orphaned Files…") { c?.session.sheet = .orphanedFiles }.disabled(c == nil)
            Button("Match Files to Publications…") {
                pickFiles { urls in if !urls.isEmpty { c?.session.sheet = .matchFiles(urls) } }
            }
            .disabled(!lib)
        }

        // Publication
        CommandMenu("Publication") {
            Button("Open Files or URL") { c?.openFiles() }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(!hasSel)
            Button("Show Files in Finder") { c?.revealFiles() }.keyboardShortcut("r", modifiers: [.command, .option]).disabled(!hasSel)
            Button("Open URLs in Browser") { c?.openURLs() }.disabled(!hasSel)
            Button("Download URLs") { c?.downloadURLs() }.disabled(!hasSel || !lib)
            Button("AutoFile Files") { c?.autoFile() }.disabled(!hasSel || !lib)
            Divider()
            Button("Copy Citation") { c?.copy(.cite) }.keyboardShortcut("c", modifiers: [.command, .shift]).disabled(!hasSel)
            Button("Send to LyX") { c?.sendToLyX() }.disabled(!hasSel)
            Divider()
            Button("Generate Cite Key") { c?.generateCiteKeys() }.keyboardShortcut("k").disabled(!hasSel || !lib)
            Button("Select Parent Publication") { c?.selectParent() }.keyboardShortcut("p", modifiers: [.command, .option]).disabled(!hasSel || !lib)
            Button("Duplicate Title to Booktitle") { c?.duplicateTitleToBooktitle() }.disabled(!hasSel || !lib)
            Button("Duplicate") { c?.duplicate() }.keyboardShortcut("d").disabled(!hasSel || !lib)
            Divider()
            Button("Add Field…") { c?.session.sheet = .fieldOperation(.add) }.disabled(!hasSel || !lib)
            Button("Remove Field…") { c?.session.sheet = .fieldOperation(.remove) }.disabled(!hasSel || !lib)
            Button("Change Field Name…") { c?.session.sheet = .fieldOperation(.rename) }.disabled(c == nil)
            Divider()
            Button("Remove from Group") { c?.requestRemoveFromCurrentGroup() }
                .disabled(!hasSel || !(c?.canRemoveFromCurrentGroup ?? false))
            Button("Delete…") { c?.session.confirmDelete = true }
                .keyboardShortcut(.delete, modifiers: .command).disabled(!hasSel || !lib)
        }
    }

    // MARK: Small panels

    func confirmReopen(_ c: DocumentController, _ e: String.Encoding) -> Bool {
        let a = NSAlert()
        a.messageText = "Reopen “\(c.fileURL?.lastPathComponent ?? "")” as \(TextEncodings.name(e))?"
        a.informativeText = "The file is read again from disk, so changes since it was last saved are replaced (⌘Z brings them back). Use this when accented letters look wrong."
        a.addButton(withTitle: "Reopen")
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    func pickFiles(types: [String]? = nil, _ done: @escaping ([URL]) -> Void) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        if let types { p.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) } }
        if p.runModal() == .OK { done(p.urls) }
    }

    func askURL(_ done: @escaping (URL) -> Void) {
        let clip = NSPasteboard.general.string(forType: .string) ?? ""
        askText("Import from Web Page", fields: ["URL"], defaults: [clip.hasPrefix("http") ? clip : ""]) { v in
            if let u = URL(string: v[0].trimmingCharacters(in: .whitespaces)), u.scheme != nil { done(u) }
        }
    }

    func askText(_ title: String, fields: [String], defaults: [String], _ done: @escaping ([String]) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let stack = NSStackView()
        stack.orientation = .vertical
        let tfs = zip(fields, defaults).map { name, value -> NSTextField in
            let tf = NSTextField(string: value)
            tf.placeholderString = name
            tf.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
            stack.addArrangedSubview(tf)
            return tf
        }
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: CGFloat(fields.count) * 30)
        alert.accessoryView = stack
        if alert.runModal() == .alertFirstButtonReturn { done(tfs.map(\.stringValue)) }
    }
}
