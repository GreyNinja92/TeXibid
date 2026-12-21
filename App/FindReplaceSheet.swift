import SwiftUI
import BibCore

/// Find and Replace across the library, previewing every change as before → after
/// so you can untick the ones you don't want before applying.
struct FindReplaceSheet: View {
    let controller: DocumentController
    let index: LibraryIndex
    @Environment(\.dismiss) private var dismiss

    @State private var find = ""
    @State private var replace = ""
    @State private var field = SmartCondition.anyField
    @State private var mode: FindReplace.Mode = .substring
    @State private var action: FindReplace.Action = .replace
    @State private var caseSensitive = false
    @State private var selectionOnly = false
    @State private var excluded: Set<String> = []
    @FocusState private var findFocused: Bool

    var fr: FindReplace {
        var f = FindReplace(find: find, replace: replace, field: field, mode: mode, action: action, caseSensitive: caseSensitive)
        f.includeComplex = false
        return f
    }

    var regexError: String? {
        guard mode == .regex, !find.isEmpty else { return nil }
        do { _ = try NSRegularExpression(pattern: find); return nil } catch { return "Invalid regular expression" }
    }

    var isReady: Bool {
        switch action {
        case .replace: return !find.isEmpty || mode == .wholeField
        case .prepend, .append: return !replace.isEmpty
        case .overwriteOrAdd: return field != SmartCondition.anyField
        }
    }

    var changes: [FieldChange] {
        guard isReady, regexError == nil else { return [] }
        let ids = selectionOnly ? controller.session.selection : nil
        return fr.changes(in: controller.lib.entries.filter { ids?.contains($0.id) ?? true })
    }

    var body: some View {
        let all = changes
        let chosen = all.filter { !excluded.contains($0.id) }
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Find and Replace").font(.title3.weight(.semibold))
                    HelpLink(topic: "find-replace")
                    Spacer()
                    Picker("Action", selection: $action) {
                        Label("Replace", systemImage: "arrow.left.arrow.right").tag(FindReplace.Action.replace)
                        Label("Add Prefix", systemImage: "text.insert").tag(FindReplace.Action.prepend)
                        Label("Add Suffix", systemImage: "text.append").tag(FindReplace.Action.append)
                        Label("Set Field", systemImage: "square.and.pencil").tag(FindReplace.Action.overwriteOrAdd)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                inputs
                options
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)
            Divider()
            preview(all)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 10) {
                if !all.isEmpty {
                    let pubs = Set(chosen.map(\.entryID)).count
                    Text("\(chosen.count) of \(all.count) change\(all.count == 1 ? "" : "s") selected, in \(pubs) publication\(pubs == 1 ? "" : "s")")
                        .foregroundStyle(.secondary).monospacedDigit()
                    Button(excluded.isEmpty ? "Deselect All" : "Select All") {
                        excluded = excluded.isEmpty ? Set(all.map(\.id)) : []
                    }
                    .buttonStyle(.link)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(chosen.count > 1 ? "Apply \(chosen.count) Changes" : "Apply Change") { apply(chosen) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty)
            }
            .font(.callout)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 780, height: 600)
        .onAppear { findFocused = true }
        .onChange(of: find) { excluded = [] }
        .onChange(of: replace) { excluded = [] }
        .onChange(of: field) { excluded = [] }
        .onChange(of: mode) { excluded = [] }
        .onChange(of: action) { excluded = [] }
    }

    // MARK: Inputs

    var findPrompt: String {
        switch action {
        case .replace: return mode == .regex ? "Regular expression" : "Find"
        default: return "Only where the field contains (optional)"
        }
    }
    var replacePrompt: String {
        switch action {
        case .replace: return mode == .regex ? "Replace with ($1 for groups)" : "Replace with"
        case .prepend: return "Prefix to add"
        case .append: return "Suffix to add"
        case .overwriteOrAdd: return "New value"
        }
    }

    var inputs: some View {
        VStack(spacing: 0) {
            inputRow(icon: "magnifyingglass", prompt: findPrompt, text: $find, focused: true)
            Divider().padding(.leading, 40)
            inputRow(icon: action == .replace ? "arrow.turn.down.right" : "pencil", prompt: replacePrompt, text: $replace, focused: false)
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .overlay(alignment: .trailing) {
            if action == .replace {
                Button { swap(&find, &replace) } label: { Image(systemName: "arrow.up.arrow.down") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Swap Find and Replace")
                    .help("Swap Find and Replace")
                    .padding(.trailing, 10)
            }
        }
    }

    func inputRow(icon: String, prompt: String, text: Binding<String>, focused: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 20)
            TextField(prompt, text: text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .font(mode == .regex ? .system(.body, design: .monospaced) : .body)
                .focused($findFocused, isFocusable: focused)
                .labelsHidden()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .padding(.trailing, 28)
    }

    var options: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Field", selection: $field) {
                    Text(SmartCondition.anyField).tag(SmartCondition.anyField)
                    Text(SmartCondition.citeKeyKey).tag(SmartCondition.citeKeyKey)
                    Divider()
                    ForEach(index.allFieldNames, id: \.self) { Text(FieldEditorRow.label(for: $0)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label(field == SmartCondition.anyField || field == SmartCondition.citeKeyKey ? field : FieldEditorRow.label(for: field),
                      systemImage: "line.3.horizontal.decrease")
            }
            .fixedSize()

            Menu {
                Picker("Match", selection: $mode) {
                    Text("Contains").tag(FindReplace.Mode.substring)
                    Text("Starts With").tag(FindReplace.Mode.startsWith)
                    Text("Ends With").tag(FindReplace.Mode.endsWith)
                    Text("Whole Field").tag(FindReplace.Mode.wholeField)
                    Divider()
                    Text("Regular Expression").tag(FindReplace.Mode.regex)
                }
                .pickerStyle(.inline)
            } label: {
                Text(modeLabel)
            }
            .fixedSize()

            Toggle(isOn: $caseSensitive) { Text("Aa").fontWeight(.semibold) }
                .toggleStyle(.button)
                .help("Match case")

            if let regexError {
                Label(regexError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption)
            }
            Spacer()
            Picker("Scope", selection: $selectionOnly) {
                Text("All Publications").tag(false)
                Text("Selected (\(controller.session.selection.count))").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(controller.session.selection.isEmpty)
        }
        .menuStyle(.button)
        .buttonStyle(.accessoryBar)
        .controlSize(.regular)
        .font(.callout)
    }

    var modeLabel: String {
        switch mode {
        case .substring: return "Contains"
        case .startsWith: return "Starts With"
        case .endsWith: return "Ends With"
        case .wholeField: return "Whole Field"
        case .regex: return "Regular Expression"
        }
    }

    // MARK: Preview

    @ViewBuilder func preview(_ all: [FieldChange]) -> some View {
        if !isReady {
            ContentUnavailableView {
                Label("Preview", systemImage: "eye")
            } description: {
                Text(action == .overwriteOrAdd ? "Choose a field to set." : "Type what to find; every change shows here before anything is modified.")
            }
        } else if all.isEmpty {
            ContentUnavailableView("No Matches", systemImage: "magnifyingglass",
                                   description: Text(regexError ?? "Nothing in \(selectionOnly ? "the selection" : "the library") matches."))
        } else {
            let groups = Dictionary(grouping: all, by: \.entryID)
            let order = all.map(\.entryID).reduce(into: [UUID]()) { if $0.last != $1 { $0.append($1) } }
            List {
                ForEach(order, id: \.self) { id in
                    let list = groups[id] ?? []
                    Section {
                        ForEach(list) { c in changeRow(c) }
                    } header: {
                        HStack(spacing: 6) {
                            Text(list.first?.citeKey ?? "").font(.callout.monospaced())
                            Text(controller.lib.entry(id: id)?.title() ?? "").foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
    }

    func changeRow(_ c: FieldChange) -> some View {
        let on = !excluded.contains(c.id)
        let (old, new) = Self.highlight(old: c.old, new: c.new)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Toggle("Apply", isOn: Binding(get: { on }, set: { v in if v { excluded.remove(c.id) } else { excluded.insert(c.id) } }))
                .toggleStyle(.checkbox)
                .labelsHidden()
            Text(c.field == SmartCondition.citeKeyKey ? "Cite Key" : FieldEditorRow.label(for: c.field))
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
                .lineLimit(1)
            VStack(alignment: .leading, spacing: 3) {
                if c.isAddition {
                    Text("Added").font(.caption).foregroundStyle(.tertiary)
                } else {
                    Text(old).strikethrough(on, color: .red.opacity(0.6)).lineLimit(3)
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "arrow.turn.down.right").font(.caption).foregroundStyle(.tertiary)
                    Text(new).lineLimit(3)
                }
            }
            .opacity(on ? 1 : 0.45)
            .textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }

    /// Marks the part that differs: the old text's in red, the new text's in green.
    static func highlight(old: String, new: String) -> (AttributedString, AttributedString) {
        let o = Array(old), n = Array(new)
        var p = 0
        while p < o.count, p < n.count, o[p] == n[p] { p += 1 }
        var s = 0
        while s < o.count - p, s < n.count - p, o[o.count - 1 - s] == n[n.count - 1 - s] { s += 1 }
        // Widen to whole words, so "Information" → "Info." marks the word, not "rmation".
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber }
        while p > 0, isWord(o[p - 1]) { p -= 1 }
        while s > 0, isWord(o[o.count - s]), isWord(n[n.count - s]) { s -= 1 }
        func build(_ chars: [Character], color: Color) -> AttributedString {
            var a = AttributedString(String(chars[..<p]))
            var mid = AttributedString(String(chars[p..<(chars.count - s)]))
            mid.backgroundColor = color.opacity(0.28)
            a += mid
            a += AttributedString(String(chars[(chars.count - s)...]))
            return a
        }
        return (build(o, color: .red), build(n, color: .green))
    }

    func apply(_ chosen: [FieldChange]) {
        var result = (entries: 0, fields: 0)
        controller.mutate { result = $0.apply(chosen) }
        controller.session.infoMessage = "Changed \(result.fields) field\(result.fields == 1 ? "" : "s") in \(result.entries) publication\(result.entries == 1 ? "" : "s"). Undo with ⌘Z."
        dismiss()
    }
}

private extension View {
    /// Binds focus only for the field that should take it on appear.
    @ViewBuilder func focused(_ state: FocusState<Bool>.Binding, isFocusable: Bool) -> some View {
        if isFocusable { focused(state) } else { self }
    }
}
