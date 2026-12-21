import AppKit
import SwiftUI
import BibCore

/// Open libraries, most recently active first, so Services (and anything else
/// outside a window) can find "the frontmost bibliography" as BibDesk does.
@MainActor
final class LibraryRegistry {
    static let shared = LibraryRegistry()

    private struct Entry {
        var controller: DocumentController
        weak var window: NSWindow?
        var lastActive: Date
    }
    private var entries: [ObjectIdentifier: Entry] = [:]

    /// Text waiting for the next new, empty library (New Document With Selection).
    var pendingNewDocumentText: String?

    func register(_ c: DocumentController, window: NSWindow? = nil, active: Bool = false) {
        let id = ObjectIdentifier(c.session)
        var e = entries[id] ?? Entry(controller: c, window: window, lastActive: active ? Date() : .distantPast)
        e.controller = c
        if let window { e.window = window }
        if active { e.lastActive = Date() }
        entries[id] = e
    }

    func unregister(_ session: Session) { entries[ObjectIdentifier(session)] = nil }

    var libraries: [(controller: DocumentController, window: NSWindow?)] {
        entries.values.sorted { $0.lastActive > $1.lastActive }.map { ($0.controller, $0.window) }
    }

    var frontmost: (controller: DocumentController, window: NSWindow?)? { libraries.first }
}

/// BibDesk's Services, under "BibStudio" in every app's Services menu.
/// Declared in Info.plist (NSServices); each method reads the selection from
/// the pasteboard and, for the "Complete…" ones, writes the result back.
@MainActor
final class ServiceProvider: NSObject {

    private func text(_ pb: NSPasteboard) -> String? {
        pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Matching publications across open libraries (front library first).
    private func publications(_ query: ServiceQuery) -> [(entry: BibEntry, controller: DocumentController)] {
        LibraryRegistry.shared.libraries.flatMap { lib in
            query.publications(in: lib.controller.lib.entries, macros: lib.controller.index.macros).map { ($0, lib.controller) }
        }
    }

    private func fail(_ error: AutoreleasingUnsafeMutablePointer<NSString?>, _ message: String) {
        error.pointee = message as NSString
    }

    private func noLibrary(_ error: AutoreleasingUnsafeMutablePointer<NSString?>) -> Bool {
        if LibraryRegistry.shared.libraries.isEmpty { fail(error, "Open a library in BibStudio first."); return true }
        return false
    }

    /// Complete Cite Key: "knu" → "Knuth:1984, Knuth:1997" (unchanged if nothing matches).
    @objc func completeCiteKey(_ pb: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let s = text(pb), !s.isEmpty else { return fail(error, "Select part of a cite key first.") }
        let keys = Array(Set(publications(.citeKey(s)).map(\.entry.citeKey))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        pb.clearContents()
        pb.setString(keys.isEmpty ? s : keys.joined(separator: ", "), forType: .string)
    }

    /// Complete Citation: a title (or author=… & year=…) → \cite{…} in your cite format.
    @objc func completeCitation(_ pb: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard !noLibrary(error), let s = text(pb) else { return }
        let found = publications(ServiceQuery(s))
        guard !found.isEmpty else { return fail(error, "No publication in your open libraries matches “\(s)”.") }
        pb.clearContents()
        pb.setString(Preferences.citation(for: found.map(\.entry.citeKey)), forType: .string)
    }

    /// Complete Text Bibliography: the matches as plain-text references.
    @objc func completeTextBibliography(_ pb: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard !noLibrary(error), let s = text(pb) else { return }
        let found = publications(ServiceQuery(s))
        guard let c = found.first?.controller else { return fail(error, "No publication in your open libraries matches “\(s)”.") }
        let out = TemplateLibrary.render(.text, entries: found.map(\.entry), library: c.lib, fileURL: c.fileURL)
        pb.clearContents()
        pb.setString(out.trimmingCharacters(in: .whitespacesAndNewlines), forType: .string)
    }

    /// Complete Rich Text Bibliography: the matches as formatted references.
    @objc func completeRichBibliography(_ pb: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard !noLibrary(error), let s = text(pb) else { return }
        let found = publications(ServiceQuery(s))
        guard let c = found.first?.controller else { return fail(error, "No publication in your open libraries matches “\(s)”.") }
        guard let rich = TemplateLibrary.richReferences(found.map(\.entry), library: c.lib, fileURL: c.fileURL) else {
            return fail(error, "Couldn’t format the references.")
        }
        pb.clearContents()
        pb.writeObjects([rich])
    }

    /// Show Reference With Cite Key: selects the publication in its library window.
    @objc func showReference(_ pb: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard !noLibrary(error), let s = text(pb) else { return }
        let found = publications(.citeKey(s))
        guard let first = found.first else { return fail(error, "No publication has the cite key “\(s)”.") }
        let c = first.controller
        let ids = found.filter { $0.controller.session === c.session }.map(\.entry.id)
        c.session.sidebar = .all
        c.session.searchText = ""
        c.session.selection = Set(exactFirst(ids, key: s, in: c))
        bringToFront(c)
    }

    private func exactFirst(_ ids: [UUID], key: String, in c: DocumentController) -> [UUID] {
        // An exact cite key selects just that publication; otherwise every match.
        if let exact = ids.first(where: { c.lib.entry(id: $0)?.citeKey.lowercased() == key.lowercased() }) { return [exact] }
        return ids
    }

    /// Add to Bibliography: imports the selected text (BibTeX, RIS, DOIs, …) or files
    /// into the front library, or a new one if none is open.
    @objc func addToBibliography(_ pb: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let files = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let s = text(pb) ?? ""
        guard !files.isEmpty || !s.isEmpty else { return fail(error, "Select references or files first.") }
        guard let front = LibraryRegistry.shared.frontmost else {
            if !s.isEmpty { newDocument(with: s) } else { fail(error, "Open a library in BibStudio first.") }
            return
        }
        let c = front.controller
        if !files.isEmpty { files.forEach { c.importFile($0) } } else { c.pasteText(s) }
        bringToFront(c)
    }

    /// New Document With Selection: a new, untitled library from the selected text.
    @objc func newDocumentWithSelection(_ pb: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let s = text(pb), !s.isEmpty else { return fail(error, "Select some references first.") }
        guard !ReferenceImporter.parse(s).isEmpty || !ReferenceIdentifier.detectAll(in: s).isEmpty else {
            return fail(error, "No references (BibTeX, RIS, DOIs…) found in the selection.")
        }
        newDocument(with: s)
    }

    private func newDocument(with s: String) {
        LibraryRegistry.shared.pendingNewDocumentText = s
        NSApp.activate()
        NSDocumentController.shared.newDocument(nil)
    }

    /// Open URL in BibStudio Web Group: shows the page in the front library's Web group.
    @objc func openURLInWebGroup(_ pb: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let url = (pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL])?.first
            ?? text(pb).flatMap { URL(string: $0) }.flatMap { $0.scheme == nil ? URL(string: "https://" + $0.absoluteString) : $0 }
        guard let url, url.scheme?.hasPrefix("http") == true else { return fail(error, "Select a web address first.") }
        guard let front = LibraryRegistry.shared.frontmost else { return fail(error, "Open a library in BibStudio first.") }
        front.controller.session.pendingWebURL = url
        front.controller.session.sidebar = .web
        bringToFront(front.controller)
    }

    private func bringToFront(_ c: DocumentController) {
        NSApp.activate()
        LibraryRegistry.shared.libraries.first { $0.controller.session === c.session }?.window?.makeKeyAndOrderFront(nil)
    }
}

/// Installs the Services provider at launch.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor private let services = ServiceProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            NSApp.servicesProvider = services
            NSUpdateDynamicServices()
        }
        BibNetwork.browserSessionProvider = { host in await WebSession.browserSession(for: host) }
    }
}

/// Finds the NSWindow a SwiftUI view lives in.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { if let w = v.window { onWindow(w) } }
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async { if let w = v.window { onWindow(w) } }
    }
}

/// Keeps the library registry current for one window: which window it is,
/// when it was last active, and taking the New Document With Selection text.
struct RegisterLibrary: ViewModifier {
    let controller: DocumentController
    let isNewAndEmpty: Bool
    @Environment(\.controlActiveState) private var activeState
    @State private var window: NSWindow?

    func body(content: Content) -> some View {
        content
            .background(WindowReader { w in
                guard window !== w else { return }
                window = w
                LibraryRegistry.shared.register(controller, window: w, active: w.isKeyWindow)
            })
            .onChange(of: activeState) { _, s in LibraryRegistry.shared.register(controller, window: window, active: s == .key) }
            .onChange(of: controller.fileURL) { LibraryRegistry.shared.register(controller, window: window) }
            .onDisappear { LibraryRegistry.shared.unregister(controller.session) }
            .task {
                LibraryRegistry.shared.register(controller, window: window, active: true)
                if isNewAndEmpty, let pending = LibraryRegistry.shared.pendingNewDocumentText {
                    LibraryRegistry.shared.pendingNewDocumentText = nil
                    controller.pasteText(pending)
                }
            }
    }
}
