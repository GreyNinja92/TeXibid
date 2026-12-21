import SwiftUI
import PDFKit
import BibCore

/// BibDesk "File Content Search": finds publications whose linked PDFs contain text.
struct FileContentSearchSheet: View {
    let controller: DocumentController
    @State private var query = ""
    @State private var results: [(id: UUID, key: String, title: String, hits: Int, snippet: String)] = []
    @State private var searching = false
    @State private var progress = 0.0
    @State private var task: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Search Linked Files").font(.headline)
            HStack {
                TextField("Text to find in PDFs", text: $query).textFieldStyle(.roundedBorder).onSubmit(start)
                Button(searching ? "Stop" : "Search") { searching ? task?.cancel() : start() }
                    .disabled(query.trimmingCharacters(in: .whitespaces).count < 2 && !searching)
            }
            if searching { ProgressView(value: progress) }
            List(results, id: \.id) { r in
                Button {
                    controller.session.sidebar = .all
                    controller.select([r.id])
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(r.key).font(.system(.body, design: .monospaced))
                            Text(r.title).lineLimit(1)
                            Spacer()
                            Text("\(r.hits) match\(r.hits == 1 ? "" : "es")").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(r.snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .buttonStyle(.plain)
            }
            .frame(minHeight: 260)
            HStack {
                Text(results.isEmpty ? "" : "\(results.count) publication\(results.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Select All Results") { controller.session.sidebar = .all; controller.select(results.map(\.id)) }.disabled(results.isEmpty)
                Button("Done") { task?.cancel(); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640, height: 480)
    }

    func start() {
        task?.cancel()
        results = []
        let q = query.trimmingCharacters(in: .whitespaces)
        let base = controller.baseDirectory
        let targets: [(UUID, String, String, [URL])] = controller.lib.entries.compactMap { e in
            let files = e.linkedFiles.compactMap { $0.resolvedURL(relativeTo: base) }.filter { $0.pathExtension.lowercased() == "pdf" }
            return files.isEmpty ? nil : (e.id, e.citeKey, e.title(), files)
        }
        searching = true
        progress = 0
        task = Task {
            defer { searching = false }
            for (n, t) in targets.enumerated() {
                if Task.isCancelled { return }
                let found = await Task.detached(priority: .userInitiated) { () -> (Int, String) in
                    var hits = 0, snippet = ""
                    for f in t.3 {
                        guard let doc = PDFDocument(url: f) else { continue }
                        let sel = doc.findString(q, withOptions: [.caseInsensitive, .diacriticInsensitive])
                        hits += sel.count
                        if snippet.isEmpty, let first = sel.first, let page = first.pages.first {
                            let ext = first.copy() as! PDFSelection
                            ext.extend(atStart: 60); ext.extend(atEnd: 80)
                            snippet = (ext.string ?? "").replacingOccurrences(of: "\n", with: " ")
                            _ = page
                        }
                    }
                    return (hits, snippet)
                }.value
                if found.0 > 0 { results.append((t.0, t.1, t.2, found.0, found.1)); results.sort { $0.hits > $1.hits } }
                progress = Double(n + 1) / Double(max(targets.count, 1))
            }
        }
    }
}
