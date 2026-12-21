import SwiftUI
import PDFKit
import BibCore

/// BibDesk's "Match Files": suggests which publication each file belongs to
/// (from a DOI or arXiv id in it, its title, author and year), and links the
/// files you accept.
struct FileMatchSheet: View {
    let files: [URL]
    let controller: DocumentController
    @Environment(\.dismiss) private var dismiss

    struct Row: Identifiable {
        let url: URL
        var candidates: [FileMatcher.Match]
        var choice: UUID?
        var accepted: Bool
        var id: URL { url }
    }

    @State private var rows: [Row] = []
    @State private var progress = 0
    @State private var running = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Match Files to Publications").font(.headline)
            Text("Suggestions come from a DOI or arXiv id in the file, or from its title, first author and year. Check the ones to link.")
                .font(.callout).foregroundStyle(.secondary)
            if running {
                ProgressView(value: Double(progress), total: Double(max(files.count, 1))) {
                    Text("Reading \(progress) of \(files.count) files…").font(.caption)
                }
                Spacer()
            } else if rows.isEmpty {
                ContentUnavailableView("No Files", systemImage: "doc")
            } else {
                List($rows) { $row in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Toggle("", isOn: $row.accepted).labelsHidden().disabled(row.choice == nil)
                        VStack(alignment: .leading, spacing: 3) {
                            Label(row.url.lastPathComponent, systemImage: "doc.richtext").lineLimit(1).truncationMode(.middle)
                            if row.candidates.isEmpty {
                                Text("No likely publication found").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Picker("Publication", selection: $row.choice) {
                                    ForEach(row.candidates, id: \.entryID) { m in
                                        Text(label(for: m)).tag(Optional(m.entryID))
                                    }
                                    Divider()
                                    Text("Don’t link").tag(UUID?.none)
                                }
                                .labelsHidden()
                                .onChange(of: row.choice) { _, c in row.accepted = c != nil }
                                if let m = row.candidates.first(where: { $0.entryID == row.choice }) {
                                    Text("Matched on \(m.reason) · \(Int((m.score * 100).rounded()))%")
                                        .font(.caption).foregroundStyle(m.score >= 0.75 ? Color.secondary : Color.orange)
                                }
                            }
                        }
                        Spacer()
                        Button { NSWorkspace.shared.open(row.url) } label: { Image(systemName: "eye") }
                            .buttonStyle(.borderless).help("Open the file")
                    }
                    .padding(.vertical, 2)
                }
                .frame(minHeight: 280)
            }
            HStack {
                if !running {
                    let n = rows.filter { $0.accepted && $0.choice != nil }.count
                    Text("\(rows.filter { !$0.candidates.isEmpty }.count) of \(rows.count) files have suggestions")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Link \(n) File\(n == 1 ? "" : "s")") { link(); dismiss() }
                        .keyboardShortcut(.defaultAction).disabled(n == 0)
                } else {
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(20)
        .frame(width: 680, height: 520)
        .task { await match() }
    }

    func label(for m: FileMatcher.Match) -> String {
        guard let row = controller.index.rowsByID[m.entryID] else { return "?" }
        let who = row.authors.isEmpty ? "" : " — \(row.authors)"
        return "\(row.citeKey): \(row.title)\(who)"
    }

    func match() async {
        let entries = controller.lib.entries
        let macros = controller.lib.macroResolver
        let matcher = FileMatcher(entries: entries, macros: macros)
        var texts: [(key: String, text: String, title: String?)] = []
        for (i, u) in files.enumerated() {
            let t = await Task.detached(priority: .userInitiated) { Self.text(of: u) }.value
            texts.append((u.path, t.text, t.title))
            progress = i + 1
        }
        let best = await Task.detached(priority: .userInitiated) { matcher.assign(texts) }.value
        let perFile = await Task.detached(priority: .userInitiated) {
            texts.map { matcher.matches(text: $0.text, title: $0.title) }
        }.value
        rows = zip(files, perFile).map { u, cands in
            var list = cands
            // The assignment (one file per publication) picks the default.
            let pick = best[u.path]
            if let pick, !list.contains(pick) { list.insert(pick, at: 0) }
            return Row(url: u, candidates: list, choice: pick?.entryID, accepted: (pick?.score ?? 0) >= 0.6)
        }
        running = false
    }

    func link() {
        let base = controller.baseDirectory
        for row in rows where row.accepted {
            guard let id = row.choice else { continue }
            controller.edit(id) { $0.attachFile(row.url, relativeTo: base) }
        }
        if Preferences.defaults.bool(forKey: Preferences.autoFileOnAttach) {
            controller.autoFile(ids: rows.filter(\.accepted).compactMap(\.choice))
        }
    }

    /// Text of a file's first pages and its title (PDF metadata, else the file name).
    nonisolated static func text(of url: URL) -> (text: String, title: String?) {
        let name = url.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        guard url.pathExtension.lowercased() == "pdf", let doc = PDFDocument(url: url) else {
            if let s = try? String(contentsOf: url, encoding: .utf8) { return (String(s.prefix(20_000)), name) }
            return ("", name)
        }
        var text = ""
        for i in 0..<min(doc.pageCount, 3) { text += (doc.page(at: i)?.string ?? "") + "\n" }
        let meta = doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        let title = [meta, name].compactMap { $0 }.joined(separator: "\n")
        return (text, title)
    }
}
