import SwiftUI
import BibCore

struct ImportSheet: View {
    let initialText: String
    let onAdd: ([BibEntry]) -> Void

    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable, Identifiable {
        case identifiers = "DOI / arXiv", search = "Search Crossref", bibtex = "Paste BibTeX/RIS", freeText = "Free Text"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .identifiers
    @State private var text = ""
    @State private var query = ""
    @State private var hits: [CrossrefHit] = []
    @State private var chosen: Set<String> = []
    @State private var working = false
    @State private var status: String?
    @State private var failures: [String] = []

    var detectedIDs: [ReferenceIdentifier] { ReferenceIdentifier.detectAll(in: text) }
    var parsedBibTeX: (entries: [BibEntry], issues: [BibParseIssue]) {
        // Any structured format (BibTeX, RIS, MEDLINE, CSL-JSON…), not only BibTeX.
        if ReferenceFormat.detect(text) == .bibtex || ReferenceFormat.detect(text) == nil { return BibParser.parseEntries(text) }
        return (ReferenceImporter.parse(text), [])
    }
    @State private var freeTextResults: [BibEntry] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Mode", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch mode {
            case .identifiers: identifiersPane
            case .search: searchPane
            case .bibtex: bibtexPane
            case .freeText: freeTextPane
            }

            if !failures.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(failures, id: \.self) { Label($0, systemImage: "xmark.octagon.fill").foregroundStyle(.red).font(.caption) }
                }
            }

            HStack {
                if working { ProgressView().controlSize(.small) }
                if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(primaryTitle) { Task { await primary() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit || working)
            }
        }
        .padding(20)
        .frame(width: 620, height: 460)
        .onAppear {
            text = initialText
            if !initialText.isEmpty {
                if !ReferenceImporter.parse(initialText).isEmpty { mode = .bibtex }
                else if ReferenceIdentifier.detectAll(in: initialText).isEmpty {
                    if SmartCitationParser.isAvailable && initialText.count > 40 { mode = .freeText }
                    else { mode = .search; query = initialText; text = "" }
                }
            }
        }
    }

    // MARK: Panes

    var identifiersPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Paste DOIs, arXiv ids or links, one or many. Anything else in the text is ignored.")
                .font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(verbatim: "10.1093/comjnl/27.2.97\narXiv:1706.03762\nhttps://doi.org/…")
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false)
                    }
                }
                .border(.separator)
            let ids = detectedIDs
            Text(ids.isEmpty ? "No identifiers found" : "Found: " + ids.map(\.description).joined(separator: ", "))
                .font(.caption).foregroundStyle(ids.isEmpty ? .tertiary : .secondary).lineLimit(2)
        }
    }

    var searchPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Title, authors, year…", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await search() } }
                Button("Search") { Task { await search() } }.disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || working)
            }
            List(hits, selection: $chosen) { hit in
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.title).lineLimit(2)
                    Text([hit.authors, hit.venue, hit.year].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.vertical, 2)
            }
            .overlay {
                if hits.isEmpty && !working {
                    Text("Search Crossref’s 150M+ records, then select results to add.")
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    var bibtexPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .border(.separator)
            let parsed = parsedBibTeX
            if let issue = parsed.issues.first {
                Label(issue.description, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            } else {
                Text("\(parsed.entries.count) entr\(parsed.entries.count == 1 ? "y" : "ies") found")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    var freeTextPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Paste references in any style, e.g. a reference list from a paper. Apple’s on-device model turns them into BibTeX; nothing leaves your Mac.")
                .font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.body)
                .border(.separator)
            if !SmartCitationParser.isAvailable {
                Label(SmartCitationParser.unavailableReason, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            } else if !freeTextResults.isEmpty {
                Text("Found \(freeTextResults.count): " + freeTextResults.map { $0.title() }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    // MARK: Actions

    var primaryTitle: String {
        switch mode {
        case .identifiers: let n = detectedIDs.count; return n > 1 ? "Add \(n)" : "Add"
        case .search: return chosen.count > 1 ? "Add \(chosen.count)" : "Add"
        case .bibtex: let n = parsedBibTeX.entries.count; return n > 1 ? "Add \(n)" : "Add"
        case .freeText: return "Extract & Add"
        }
    }

    var canSubmit: Bool {
        switch mode {
        case .identifiers: return !detectedIDs.isEmpty
        case .search: return !chosen.isEmpty
        case .bibtex: return !parsedBibTeX.entries.isEmpty
        case .freeText: return SmartCitationParser.isAvailable && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    func primary() async {
        switch mode {
        case .identifiers: await fetch(detectedIDs)
        case .search: await fetch(hits.filter { chosen.contains($0.id) }.map { .doi($0.doi) })
        case .bibtex:
            onAdd(parsedBibTeX.entries)
            dismiss()
        case .freeText:
            working = true
            status = "Reading references on device…"
            failures = []
            defer { working = false; status = nil }
            do {
                var entries = try await SmartCitationParser.parse(text)
                // Where the model found a DOI, prefer the publisher's authoritative record.
                for i in entries.indices {
                    if let doi = entries[i].string("doi", macros: .none), let fetched = try? await ReferenceFetcher().fetch(.doi(doi)) { entries[i] = fetched }
                }
                freeTextResults = entries
                if entries.isEmpty { failures = ["No references found."] } else { onAdd(entries); dismiss() }
            } catch {
                failures = [error.localizedDescription]
            }
        }
    }

    func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        working = true
        status = "Searching…"
        failures = []
        defer { working = false }
        do {
            hits = try await ReferenceFetcher().searchCrossref(q)
            chosen = []
            status = "\(hits.count) results"
        } catch {
            status = nil
            failures = [error.localizedDescription]
        }
    }

    func fetch(_ ids: [ReferenceIdentifier]) async {
        working = true
        failures = []
        defer { working = false }
        let fetcher = ReferenceFetcher()
        var results: [(Int, Result<BibEntry, Error>)] = []
        status = "Fetching \(ids.count) reference\(ids.count == 1 ? "" : "s")…"
        await withTaskGroup(of: (Int, Result<BibEntry, Error>).self) { group in
            for (i, id) in ids.enumerated() {
                group.addTask {
                    do { return (i, .success(try await fetcher.fetch(id))) } catch { return (i, .failure(error)) }
                }
            }
            for await r in group { results.append(r) }
        }
        results.sort { $0.0 < $1.0 }
        var entries: [BibEntry] = []
        for (i, r) in results {
            switch r {
            case .success(let e): entries.append(e)
            case .failure(let err): failures.append("\(ids[i]): \(err.localizedDescription)")
            }
        }
        status = nil
        if !entries.isEmpty { onAdd(entries) }
        if failures.isEmpty { dismiss() } else if !entries.isEmpty { status = "Added \(entries.count); some failed" }
    }
}
