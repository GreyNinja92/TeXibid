import SwiftUI
import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers
import BibCore

// MARK: - People

/// An author or editor list as chips: click a name to edit it, drag to reorder,
/// type to add more (several at once: "A, B and C").
struct PeopleField: View {
    let text: String
    let placeholder: String
    let suggestions: () -> [String]
    let onCommit: (String) -> Void

    @State private var editing: Int?
    @State private var editDraft = ""
    @State private var addDraft = ""
    @State private var asText = false
    @State private var hovered: Int?
    @State private var dropTarget: Int?
    @State private var cachedSuggestions: [String] = []
    @FocusState private var addFocused: Bool

    var names: [String] { BibNameParser.splitNames(text) }

    var body: some View {
        if asText {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                CommitTextField(placeholder, value: text, axis: .vertical, suggestions: suggestions, listCompletion: true, onCommit: onCommit)
                Button { asText = false } label: { Image(systemName: "person.2") }
                    .buttonStyle(.borderless).help("Show as names")
            }
        } else {
            FlowLayout(spacing: 4) {
                ForEach(Array(names.enumerated()), id: \.offset) { i, raw in chip(i, raw) }
                addField
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func display(_ raw: String) -> String {
        guard let n = BibNameParser.parseList(raw).first else { return raw }
        if n.isOthers { return "et al." }
        let s = n.displayName
        return s.isEmpty ? raw : s
    }

    func chip(_ i: Int, _ raw: String) -> some View {
        HStack(spacing: 3) {
            Text(Self.display(raw)).lineLimit(1)
            if hovered == i {
                Button { remove(i) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.borderless)
                    .help("Remove \(Self.display(raw))")
            }
        }
        .font(.callout)
        .padding(.leading, 8)
        .padding(.trailing, hovered == i ? 4 : 8)
        .padding(.vertical, 2)
        .background(Capsule().fill(Color.accentColor.opacity(editing == i ? 0.3 : 0.13)))
        .overlay(alignment: .leading) {
            if dropTarget == i { Capsule().fill(Color.accentColor).frame(width: 2).offset(x: -3) }
        }
        .contentShape(Capsule())
        .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
        .onTapGesture { editDraft = raw; editing = i }
        .help("\(raw) — click to edit, drag to reorder")
        .popover(isPresented: Binding(get: { editing == i }, set: { if !$0 { editing = nil } }), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Name as written in BibTeX").font(.caption).foregroundStyle(.secondary)
                TextField("Last, First", text: $editDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { replace(i, with: editDraft) }
                HStack {
                    let parsed = BibNameParser.parseList(editDraft).first
                    if let parsed, !parsed.isOthers {
                        Text("First: \(parsed.firstName.isEmpty ? "—" : parsed.firstName)   Last: \(parsed.plainLastName)")
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Button("Remove", role: .destructive) { remove(i) }
                    Button("Done") { replace(i, with: editDraft) }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(12)
            .frame(width: 300)
        }
        .contextMenu {
            Button("Edit…") { editDraft = raw; editing = i }
            Button("Move Earlier") { move(i, to: i - 1) }.disabled(i == 0)
            Button("Move Later") { move(i, to: i + 1) }.disabled(i == names.count - 1)
            Button("Copy Name") { Pasteboard.copy(Self.display(raw)) }
            Divider()
            Button("Edit All as Text") { asText = true }
            Button("Remove", role: .destructive) { remove(i) }
        }
        .draggable("texibid-name:\(i)")
        .dropDestination(for: String.self) { items, _ in
            guard let s = items.first, s.hasPrefix("texibid-name:"), let from = Int(s.dropFirst("texibid-name:".count)) else { return false }
            move(from, to: i)
            return true
        } isTargeted: { dropTarget = $0 ? i : (dropTarget == i ? nil : dropTarget) }
    }

    var addField: some View {
        TextField("Add name", text: $addDraft, prompt: Text(names.isEmpty ? (placeholder.isEmpty ? "Add names" : placeholder) : "Add…"))
            .textFieldStyle(.plain)
            .labelsHidden()
            .frame(width: addDraft.isEmpty && !names.isEmpty ? 70 : 260, alignment: .leading)
            .focused($addFocused)
            .textInputSuggestions(addFocused ? matches : [], id: \.self) { Text($0).textInputCompletion($0) }
            .onSubmit(add)
            .onChange(of: addFocused) { _, f in
                if f { cachedSuggestions = suggestions() } else { add() }
            }
    }

    var matches: [String] {
        let t = BibQuery.foldUnicode(addDraft.trimmingCharacters(in: .whitespaces))
        guard t.count >= 2 else { return [] }
        let present = Set(names)
        return Array(cachedSuggestions.lazy.filter { BibQuery.foldUnicode($0).hasPrefix(t) && !present.contains($0) }.prefix(8))
    }

    func save(_ list: [String]) { onCommit(list.joined(separator: " and ")) }

    func add() {
        let new = TextAssignment.personNames(addDraft)
        addDraft = ""
        guard !new.isEmpty else { return }
        save(names + new)
    }

    func remove(_ i: Int) {
        editing = nil
        var list = names
        guard list.indices.contains(i) else { return }
        list.remove(at: i)
        save(list)
    }

    func replace(_ i: Int, with raw: String) {
        editing = nil
        var list = names
        guard list.indices.contains(i) else { return }
        let parts = BibNameParser.splitNames(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        list.replaceSubrange(i...i, with: parts)
        save(list)
    }

    func move(_ from: Int, to: Int) {
        var list = names
        guard list.indices.contains(from), list.indices.contains(to), from != to else { return }
        let n = list.remove(at: from)
        list.insert(n, at: to)
        save(list)
    }
}

// MARK: - File thumbnail

/// A file's first page (or its icon while that loads, or if the file is missing).
struct FileThumbnail: View {
    let url: URL?
    var size = CGSize(width: 80, height: 104)
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(.background)
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFit()
            } else if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit().padding(14)
            } else {
                Image(systemName: "questionmark.folder").font(.title).foregroundStyle(.red.opacity(0.8))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        .task(id: url) {
            image = nil
            guard let url else { return }
            image = await Self.thumbnail(url, size: size)
        }
    }

    nonisolated static func thumbnail(_ url: URL, size: CGSize) async -> CGImage? {
        let req = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: 2, representationTypes: .thumbnail)
        return await withCheckedContinuation { (cont: CheckedContinuation<CGImage?, Never>) in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { rep, _ in
                let img = rep?.cgImage
                cont.resume(returning: img)
            }
        }
    }
}
