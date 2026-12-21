import Foundation
import Synchronization
import BibCore

/// Runs the user's script hooks (Settings ▸ Script Hooks) for document events.
extension DocumentController {
    static func hookScript(_ event: ScriptHookEvent) -> URL? { Preferences.scriptHookPaths[event] }

    /// Runs a hook in the background. Publications are passed by id so the
    /// script's output is applied to them as they are when it finishes.
    func hook(_ event: ScriptHookEvent, entries: [BibEntry], field: String? = nil, old: [String] = [], new: [String] = []) {
        guard Self.hookScript(event) != nil else { return }
        Task { await runHook(event, entries: entries, field: field, old: old, new: new) }
    }

    /// Runs a hook and waits for it (BibDesk's "Will …" hooks run before the action).
    func runHook(_ event: ScriptHookEvent, entries: [BibEntry], field: String? = nil, old: [String] = [], new: [String] = []) async {
        guard let script = Self.hookScript(event) else { return }
        let ids = entries.map(\.id)
        let bib = entries.map { BibWriter.write($0, options: Preferences.writerOptions) }.joined(separator: "\n\n")
        let ctx = ScriptHookContext(event: event, documentPath: fileURL?.path, citeKeys: entries.map(\.citeKey),
                                    field: field, oldValues: old, newValues: new, bibTeX: bib)
        let result: ScriptHookResult
        do { result = try await ScriptHookRunner.run(script: script, context: ctx) } catch {
            session.errorMessage = "The “\(event.rawValue)” script hook couldn’t run: \(error.localizedDescription)"
            return
        }
        if result.timedOut {
            session.errorMessage = "The “\(event.rawValue)” script hook was stopped after 30 seconds."
            return
        }
        if result.status != 0 {
            let detail = result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400)
            session.errorMessage = "The “\(event.rawValue)” script hook failed (exit \(result.status))." + (detail.isEmpty ? "" : "\n\n\(detail)")
            return
        }
        guard event.canUpdatePublications else { return }
        let current = ids.compactMap { lib.entry(id: $0) }
        let updates = ScriptHookRunner.updates(from: result.entries, for: current)
        guard !updates.isEmpty else { return }
        withoutHooks {
            for u in updates { edit(u.id) { $0.citeKey = u.citeKey; $0.fields = u.fields } }
        }
    }

    /// Edits made by hooks themselves (or by actions with their own hooks) don't fire field hooks.
    func withoutHooks(_ body: () -> Void) {
        session.hooksSuspended += 1
        defer { session.hooksSuspended -= 1 }
        body()
    }

    /// After a document change: fires Change Field, Add File or URL and Remove
    /// File or URL for publications that were edited (not added or deleted).
    func fireEditHooks(before: BibLibrary, after: BibLibrary) {
        guard session.hooksSuspended == 0 else { return }
        let paths = Preferences.scriptHookPaths
        let wantFields = paths[.changeField] != nil, wantAdd = paths[.addFile] != nil, wantRemove = paths[.removeFile] != nil
        guard wantFields || wantAdd || wantRemove else { return }

        var byField: [String: (entries: [BibEntry], old: [String], new: [String])] = [:]
        var added: (entries: [BibEntry], values: [String]) = ([], [])
        var removed: (entries: [BibEntry], values: [String]) = ([], [])
        let base = baseDirectory
        for e in after.entries {
            guard let b = before.entry(id: e.id), b != e else { continue }
            if wantFields {
                if b.citeKey != e.citeKey { byField["Cite Key", default: ([], [], [])].entries.append(e); byField["Cite Key"]!.old.append(b.citeKey); byField["Cite Key"]!.new.append(e.citeKey) }
                var keys = [String]()
                var seen = Set<String>()
                for f in b.fields + e.fields where !BibSpecialFields.isManaged(f.name) && seen.insert(f.key).inserted { keys.append(f.name) }
                for name in keys {
                    let o = b.value(name)?.expanded(with: .none) ?? "", n = e.value(name)?.expanded(with: .none) ?? ""
                    guard o != n else { continue }
                    let label = BibWriter.formatName(name, .capitalized)
                    byField[label, default: ([], [], [])].entries.append(e)
                    byField[label]!.old.append(o)
                    byField[label]!.new.append(n)
                }
            }
            if wantAdd || wantRemove {
                let oldLinks = Set(Self.links(of: b, base: base)), newLinks = Set(Self.links(of: e, base: base))
                let plus = newLinks.subtracting(oldLinks), minus = oldLinks.subtracting(newLinks)
                if !plus.isEmpty { added.entries.append(e); added.values += plus.sorted() }
                if !minus.isEmpty { removed.entries.append(e); removed.values += minus.sorted() }
            }
        }
        for (field, change) in byField.sorted(by: { $0.key < $1.key }) {
            hook(.changeField, entries: change.entries, field: field, old: change.old, new: change.new)
        }
        if wantAdd, !added.entries.isEmpty { hook(.addFile, entries: added.entries, new: added.values) }
        if wantRemove, !removed.entries.isEmpty { hook(.removeFile, entries: removed.entries, old: removed.values) }
    }

    /// Linked file paths and Bdsk-Url URLs of a publication.
    static func links(of e: BibEntry, base: URL?) -> [String] {
        e.linkedFiles.compactMap { $0.resolvedURL(relativeTo: base)?.path }
            + e.fields.filter { $0.key.hasPrefix("bdsk-url-") }.map { $0.value.expanded(with: .none) }
    }
}

/// The Save Document hook runs once the document is on disk. SwiftUI's
/// FileDocument doesn't say when that is, so `fileWrapper` marks the document
/// as being saved, and a file presenter on the document's file runs the hook
/// when the coordinated write lands.
enum SaveHooks {
    private static let pending = Mutex<Set<UUID>>([])

    static func willWrite(_ token: UUID) {
        guard Preferences.scriptHookPaths[.saveDocument] != nil else { return }
        _ = pending.withLock { $0.insert(token) }
    }

    /// True once per save.
    static func takePending(_ token: UUID) -> Bool {
        pending.withLock { $0.remove(token) != nil }
    }

    static func run(path: String) {
        guard let script = Preferences.scriptHookPaths[.saveDocument] else { return }
        Task.detached(priority: .utility) {
            _ = try? await ScriptHookRunner.run(script: script, context: ScriptHookContext(event: .saveDocument, documentPath: path))
        }
    }
}

final class SaveHookWatcher: NSObject, NSFilePresenter, @unchecked Sendable {
    let token: UUID
    private let lock = NSLock()
    private var url: URL?
    let presentedItemOperationQueue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        return q
    }()

    var presentedItemURL: URL? { lock.withLock { url } }

    init(token: UUID, url: URL) {
        self.token = token
        self.url = url
        super.init()
        NSFileCoordinator.addFilePresenter(self)
    }

    func stop() { NSFileCoordinator.removeFilePresenter(self) }

    func presentedItemDidChange() {
        guard let path = presentedItemURL?.path, SaveHooks.takePending(token) else { return }
        SaveHooks.run(path: path)
    }

    func presentedItemDidMove(to newURL: URL) { lock.withLock { url = newURL } }
}
