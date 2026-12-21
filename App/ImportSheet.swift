import SwiftUI
import BibCore

/// Add References: one box for DOIs, arXiv ids, links, BibTeX/RIS and Crossref
/// searches. It works out what was pasted and previews every reference before
/// it is added, marking the ones already in the library.
struct ImportSheet: View {
    let initialText: String
    var existing: [BibEntry] = []
    let onAdd: ([BibEntry]) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var inputFocused: Bool

    enum Source: String, CaseIterable, Identifiable {
        case identifiers = "DOIs & arXiv IDs", structured = "BibTeX, RIS & More", search = "Crossref Search", freeText = "Reference Text"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .identifiers: return "number"
            case .structured: return "curlybraces"
            case .search: return "magnifyingglass"
            case .freeText: return "sparkles"
            }
        }
    }

    /// One reference in the list: looked up, parsed, or a search result.
    struct Candidate: Identifiable {
        let id: String
        var badge: String
        var entry: BibEntry?
        var hit: CrossrefHit?
        var loading = false
        var error: String?
        var duplicate = false
        var isSearchHit: Bool { hit != nil }
        var defaultIncluded: Bool { entry != nil && !duplicate }
    }

    enum Lookup { case ready(BibEntry), failed(String) }

    @State private var text = ""
    @State private var forced: Source?
    @State private var lookups: [String: Lookup] = [:]
    @State private var inFlight: Set<String> = []
    @State private var hits: [CrossrefHit] = []
    @State private var hitsQuery = ""
    @State private var extracted: [BibEntry] = []
    @State private var extractedFrom = ""
    @State private var toggled: Set<String> = []
    @State private var working = false
    @State private var message: (text: String, isError: Bool)?

    // MARK: Library lookups

    var existingDOIs: Set<String> {
        Set(existing.compactMap { $0.string("doi", macros: .none) }.map(BibQuery.normalizedDOI))
    }
    var existingTitles: Set<String> { Set(existing.map { Self.titleKey($0.title()) }.filter { !$0.isEmpty }) }
    static func titleKey(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    // MARK: Detection

    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var detectedIDs: [ReferenceIdentifier] { ReferenceIdentifier.detectAll(in: text) }
    var parsed: [BibEntry] { trimmed.isEmpty ? [] : ReferenceImporter.parse(text) }

    var detected: Source? {
        if trimmed.isEmpty { return nil }
        if !parsed.isEmpty { return .structured }
        if !detectedIDs.isEmpty { return .identifiers }
        if trimmed.contains("\n") || trimmed.count > 140 { return SmartCitationParser.isAvailable ? .freeText : .search }
        return .search
    }
    var source: Source? { trimmed.isEmpty ? nil : (forced ?? detected) }

    var candidates: [Candidate] {
        let dois = existingDOIs, titles = existingTitles
        func dup(_ e: BibEntry) -> Bool {
            if let d = e.string("doi", macros: .none), dois.contains(BibQuery.normalizedDOI(d)) { return true }
            let t = Self.titleKey(e.title())
            return !t.isEmpty && titles.contains(t)
        }
        switch source {
        case nil: return []
        case .identifiers:
            return detectedIDs.map { id in
                let key = id.description
                var c = Candidate(id: key, badge: key)
                switch lookups[key] {
                case .ready(let e): c.entry = e; c.duplicate = dup(e)
                case .failed(let err): c.error = err
                case nil: c.loading = true
                }
                if case .doi(let d) = id, dois.contains(BibQuery.normalizedDOI(d)) { c.duplicate = true }
                return c
            }
        case .structured:
            return parsed.enumerated().map { i, e in
                Candidate(id: "parsed-\(i)", badge: e.citeKey.isEmpty ? e.type : e.citeKey, entry: e, duplicate: dup(e))
            }
        case .freeText:
            guard extractedFrom == text else { return [] }
            return extracted.enumerated().map { i, e in
                Candidate(id: "text-\(i)", badge: e.string("doi", macros: .none).map { "DOI \($0)" } ?? "Apple Intelligence", entry: e, duplicate: dup(e))
            }
        case .search:
            return hits.map { h in
                Candidate(id: h.doi, badge: "DOI \(h.doi)", hit: h, duplicate: dois.contains(BibQuery.normalizedDOI(h.doi)))
            }
        }
    }

    func isIncluded(_ c: Candidate) -> Bool {
        let base = c.isSearchHit ? false : c.defaultIncluded
        let canInclude = c.entry != nil || c.hit != nil
        return canInclude && (base != toggled.contains(c.id))
    }

    var chosen: [Candidate] { candidates.filter(isIncluded) }

    // MARK: Body

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add References").font(.title3.weight(.semibold))
                        Text("Paste DOIs, arXiv IDs, links or BibTeX, or search Crossref by title and author.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    HelpLink(topic: "adding-references")
                }
                inputBox
                sourceBar
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider()
            results
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: 720, height: 580)
        .onAppear {
            text = initialText
            inputFocused = true
        }
        .onChange(of: text) { toggled = []; message = nil }
        .onChange(of: forced) { toggled = []; message = nil }
        .task(id: "\(source?.rawValue ?? "")|\(text)") { await refresh() }
    }

    var inputBox: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: source?.icon ?? "plus.magnifyingglass")
                .font(.title3)
                .foregroundStyle(source == nil ? .secondary : Color.accentColor)
                .frame(width: 22)
                .padding(.top, 1)
                .contentTransition(.symbolEffect(.replace))
            TextField("References", text: $text,
                      prompt: Text("10.1093/comjnl/27.2.97, arXiv:1706.03762, @article{…} or a title"),
                      axis: .vertical)
                .textFieldStyle(.plain)
                .font(.title3)
                .lineLimit(1...7)
                .labelsHidden()
                .focused($inputFocused)
                .onSubmit { submit() }
            if !text.isEmpty {
                Button { text = ""; inputFocused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Clear")
                .help("Clear")
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(inputFocused ? Color.accentColor.opacity(0.7) : Color(nsColor: .separatorColor), lineWidth: inputFocused ? 2 : 1))
    }

    var sourceBar: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Read As", selection: $forced) {
                    Text("Automatic").tag(Source?.none)
                    Divider()
                    ForEach(Source.allCases) { s in Label(s.rawValue, systemImage: s.icon).tag(Source?.some(s)) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(sourceSummary)
            }
            .menuStyle(.button)
            .buttonStyle(.accessoryBar)
            .fixedSize()
            .disabled(trimmed.isEmpty)
            .help("Choose how the text is read")
            Spacer()
            Button {
                if let s = NSPasteboard.general.string(forType: .string) { text = s }
            } label: { Label("Paste", systemImage: "doc.on.clipboard") }
            .buttonStyle(.accessoryBar)
        }
        .font(.callout)
    }

    var sourceSummary: String {
        guard let source else { return "Waiting for input" }
        let auto = forced == nil ? "" : " (chosen)"
        switch source {
        case .identifiers: let n = detectedIDs.count; return "\(n) identifier\(n == 1 ? "" : "s")" + auto
        case .structured: let n = parsed.count; return "\(n) \(ReferenceFormat.detect(text)?.rawValue ?? "BibTeX") entr\(n == 1 ? "y" : "ies")" + auto
        case .search: return "Search Crossref" + auto
        case .freeText: return "Reference text · Apple Intelligence" + auto
        }
    }

    // MARK: Results

    @ViewBuilder var results: some View {
        let list = candidates
        if source == nil {
            emptyState
        } else if source == .freeText && list.isEmpty {
            freeTextPrompt
        } else if list.isEmpty {
            VStack(spacing: 8) {
                if working || (source == .search && hitsQuery != trimmed) {
                    ProgressView().controlSize(.small)
                    Text(source == .search ? "Searching Crossref…" : "Reading…").foregroundStyle(.secondary)
                } else {
                    Image(systemName: "questionmark.text.page").font(.largeTitle).foregroundStyle(.tertiary)
                    Text(source == .search ? "No matches on Crossref." : "Nothing found in this text.").foregroundStyle(.secondary)
                    if source == .search { Text("Try fewer words, or the first author’s surname and a year.").font(.callout).foregroundStyle(.tertiary) }
                }
            }
        } else {
            List {
                ForEach(list) { c in
                    row(c)
                        .listRowSeparator(.visible)
                        .contentShape(Rectangle())
                        .onTapGesture { toggle(c) }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .animation(.default, value: list.map(\.id))
        }
    }

    func row(_ c: Candidate) -> some View {
        let included = isIncluded(c)
        let title = c.entry.map { $0.title() } ?? c.hit?.title ?? c.badge
        return HStack(alignment: .top, spacing: 10) {
            Toggle("Include", isOn: Binding(get: { included }, set: { _ in toggle(c) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(c.entry == nil && c.hit == nil)
                .padding(.top, 1)
            Image(systemName: c.entry.map { SidebarView.icon(forType: $0.type) } ?? (c.hit != nil ? "doc.text" : "number"))
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                if c.loading {
                    Text("Looking up \(c.badge)…").foregroundStyle(.secondary)
                    Text("Authors and venue").font(.callout).redacted(reason: .placeholder)
                } else if let error = c.error {
                    Text(c.badge).fontWeight(.medium)
                    Text(error).font(.callout).foregroundStyle(.red).lineLimit(2)
                } else {
                    Text(title.isEmpty ? "Untitled" : title).fontWeight(.medium).lineLimit(2)
                    let meta = byline(c)
                    if !meta.isEmpty { Text(meta).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                }
                HStack(spacing: 6) {
                    Text(c.badge)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(.quaternary.opacity(0.6), in: Capsule())
                    if c.duplicate {
                        Label("In Library", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                }
            }
            Spacer(minLength: 8)
            if c.loading {
                ProgressView().controlSize(.small)
            } else if c.error != nil {
                Button("Retry") { retry(c.id) }.controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        .opacity(c.error != nil || (!included && c.duplicate) ? 0.75 : 1)
    }

    func byline(_ c: Candidate) -> String {
        if let h = c.hit { return [h.authors, h.venue, h.year].filter { !$0.isEmpty }.joined(separator: " · ") }
        guard let e = c.entry else { return "" }
        let people = e.people().map { TeX.toUnicode($0.lastName) }.filter { !$0.isEmpty }
        let authors = people.count > 3 ? people[0] + " et al." : people.joined(separator: ", ")
        let venue = ["journal", "booktitle", "publisher", "school", "institution", "howpublished"]
            .lazy.compactMap { e.string($0, macros: .standard) }.first.map(TeX.toUnicode)
            ?? (e.string("eprint", macros: .none) != nil ? "arXiv" : "")
        return [authors, venue, e.year()].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var emptyState: some View {
        VStack(spacing: 18) {
            Text("What you can add").font(.headline).foregroundStyle(.secondary)
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    tile("number", "DOI or link", "10.1093/comjnl/27.2.97")
                    tile("atom", "arXiv ID", "arXiv:1706.03762")
                }
                GridRow {
                    tile("curlybraces", "BibTeX, RIS, MEDLINE…", "@book{lamport94, …}",
                         example: "@book{lamport94,\n  author = {Leslie Lamport},\n  title = {{\\LaTeX}: A Document Preparation System},\n  publisher = {Addison-Wesley},\n  year = {1994}\n}")
                    tile("magnifyingglass", "Crossref search", "Literate programming Knuth")
                }
            }
            Text("Paste a whole reference list to add every DOI and arXiv ID in it at once.")
                .font(.callout).foregroundStyle(.tertiary)
        }
        .padding(24)
    }

    func tile(_ icon: String, _ title: String, _ detail: String, example: String? = nil) -> some View {
        let value = example ?? detail
        return Button {
            text = value
            inputFocused = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.title2).foregroundStyle(Color.accentColor).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium).foregroundStyle(.primary)
                    Text(detail).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(width: 290, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help("Try an example")
    }

    var freeTextPrompt: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles").font(.largeTitle).foregroundStyle(Color.accentColor)
            Text("No DOIs or BibTeX here: read it as references?").font(.headline)
            Text("Apple Intelligence turns formatted references into BibTeX on your Mac; nothing is sent anywhere. Where it finds a DOI, the publisher’s record is used.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
            if SmartCitationParser.isAvailable {
                Button { Task { await extract() } } label: {
                    if working { ProgressView().controlSize(.small) } else { Text("Read References") }
                }
                .controlSize(.large)
                .disabled(working)
            } else {
                Label(SmartCitationParser.unavailableReason, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                Button("Search Crossref Instead") { forced = .search }
            }
        }
        .padding(24)
    }

    // MARK: Footer

    var footer: some View {
        let list = candidates
        let n = chosen.count
        let dups = list.filter(\.duplicate).count
        let failed = list.filter { $0.error != nil }.count
        return HStack(spacing: 10) {
            if let message {
                Label(message.text, systemImage: message.isError ? "exclamationmark.triangle.fill" : "info.circle")
                    .foregroundStyle(message.isError ? Color.orange : Color.secondary)
                    .lineLimit(2)
            } else if !list.isEmpty {
                Text([
                    source == .search ? "\(n) selected" : "\(n) of \(list.count) selected",
                    dups > 0 ? "\(dups) already in library" : nil,
                    failed > 0 ? "\(failed) not found" : nil,
                ].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button { Task { await add() } } label: {
                if working && source == .search { ProgressView().controlSize(.small) }
                else { Text(n > 1 ? "Add \(n) References" : "Add Reference") }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(n == 0 || working)
        }
        .font(.callout)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: Actions

    func toggle(_ c: Candidate) {
        guard c.entry != nil || c.hit != nil else { return }
        if toggled.contains(c.id) { toggled.remove(c.id) } else { toggled.insert(c.id) }
    }

    func submit() {
        if source == .search, hitsQuery != trimmed { Task { await search(trimmed) } }
        else if source == .freeText, candidates.isEmpty { Task { await extract() } }
        else if !chosen.isEmpty { Task { await add() } }
    }

    func retry(_ key: String) {
        lookups[key] = nil
        Task { await lookUp(detectedIDs.filter { $0.description == key }) }
    }

    /// Runs whenever the text or the chosen reading changes (debounced).
    func refresh() async {
        switch source {
        case .identifiers:
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await lookUp(detectedIDs.filter { lookups[$0.description] == nil && !inFlight.contains($0.description) })
        case .search:
            let q = trimmed
            guard q.count >= 3, q != hitsQuery else { return }
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            await search(q)
        default:
            break
        }
    }

    func lookUp(_ ids: [ReferenceIdentifier]) async {
        guard !ids.isEmpty else { return }
        let fetcher = ReferenceFetcher()
        for id in ids { inFlight.insert(id.description) }
        await withTaskGroup(of: (String, Lookup?).self) { group in
            for id in ids {
                group.addTask {
                    do { return (id.description, .ready(try await fetcher.fetch(id))) }
                    catch {
                        if Task.isCancelled { return (id.description, nil) }
                        return (id.description, .failed(error.localizedDescription))
                    }
                }
            }
            for await (key, result) in group {
                inFlight.remove(key)
                if let result { lookups[key] = result }
            }
        }
    }

    func search(_ q: String) async {
        working = true
        defer { working = false }
        do {
            let found = try await ReferenceFetcher().searchCrossref(q)
            guard !Task.isCancelled, trimmed == q else { return }
            hits = found
            hitsQuery = q
            toggled = []
        } catch {
            guard !Task.isCancelled else { return }
            hits = []
            hitsQuery = q
            message = (error.localizedDescription, true)
        }
    }

    func extract() async {
        working = true
        defer { working = false }
        let source = text
        do {
            var entries = try await SmartCitationParser.parse(source)
            // Where the model found a DOI, prefer the publisher's authoritative record.
            for i in entries.indices {
                if let doi = entries[i].string("doi", macros: .none), let fetched = try? await ReferenceFetcher().fetch(.doi(doi)) { entries[i] = fetched }
            }
            extracted = entries
            extractedFrom = source
            if entries.isEmpty { message = ("No references found in the text.", true) }
        } catch {
            message = (error.localizedDescription, true)
        }
    }

    func add() async {
        let picked = chosen
        var entries = picked.compactMap(\.entry)
        let toFetch = picked.compactMap(\.hit)
        if !toFetch.isEmpty {
            working = true
            defer { working = false }
            let fetcher = ReferenceFetcher()
            var failures = 0
            for hit in toFetch {
                if let e = try? await fetcher.fetch(.doi(hit.doi)) { entries.append(e) } else { failures += 1 }
            }
            if failures > 0 {
                if !entries.isEmpty { onAdd(entries) }
                message = ("Added \(entries.count); \(failures) could not be fetched from Crossref.", true)
                return
            }
        }
        guard !entries.isEmpty else { return }
        onAdd(entries)
        dismiss()
    }
}
