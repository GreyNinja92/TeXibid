import SwiftUI
import BibCore

/// New Publication from Text (BibDesk's text import window): paste any text,
/// select a part of it, and send it to a field. Detect Fields fills the form
/// automatically; the BibTeX it will add is shown as you go.
struct TextImportSheet: View {
    let controller: DocumentController
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var selection: TextSelection?
    /// The last non-empty selection: clicking elsewhere clears the editor's own
    /// selection before a field button can read it.
    @State private var lastSelection = ""
    @State private var entry = BibEntry(type: "article", citeKey: "")
    @State private var detecting = false
    @State private var status: (text: String, isError: Bool)?
    @State private var added = 0
    @State private var showBibTeX = true

    // MARK: Fields

    var type: BibEntryType? { BibEntryType.named(entry.type) }
    var required: [String] { type?.required ?? ["author", "title", "year"] }
    var optional: [String] { (type?.optional ?? []).filter { !required.contains($0) } }
    var extras: [String] {
        ["doi", "url", "keywords", "abstract", "note"].filter { f in !required.contains(f) && !optional.contains(f) }
    }
    /// Fields reachable with ⌘1…⌘9, in the order shown.
    var shortcutFields: [String] { Array((required + optional + extras).prefix(9)) }

    var currentSelection: String {
        guard let selection, case .selection(let range) = selection.indices,
              range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex else { return "" }
        return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var activeSelection: String { currentSelection.isEmpty ? lastSelection : currentSelection }

    var previewEntry: BibEntry {
        var e = entry
        e.citeKey = Preferences.citeKeyGenerator.generate(for: e, existingKeys: controller.lib.citeKeys, macros: controller.lib.macroResolver)
        return e
    }

    var hasContent: Bool { entry.fields.contains { !$0.value.isEmpty } }

    // MARK: Body

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                textPane
                    .frame(minWidth: 380, maxWidth: .infinity)
                Divider()
                fieldsPane
                    .frame(width: 420)
            }
            Divider()
            footer
        }
        .frame(width: 960, height: 680)
        .onAppear {
            if text.isEmpty, let s = NSPasteboard.general.string(forType: .string), s.count < 20_000 { text = s }
        }
        .onChange(of: selection) { if !currentSelection.isEmpty { lastSelection = currentSelection; status = nil } }
        .onChange(of: text) { lastSelection = "" }
    }

    var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("New Publication from Text").font(.title3.weight(.semibold))
                Text("Select part of the text and send it to a field, or let BibStudio detect the fields.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            HelpLink(topic: "text-import")
            Picker("Type", selection: $entry.type) {
                ForEach(BibEntryType.all) { Text($0.label).tag($0.name) }
            }
            .fixedSize()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: Text

    var textPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text, selection: $selection)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                if text.isEmpty {
                    Text("Paste a reference, a citation list, an abstract page, or any text…")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))

            selectionBar

            HStack(spacing: 8) {
                Button {
                    if let s = NSPasteboard.general.string(forType: .string) { text = s }
                } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                Button { Task { await detect() } } label: {
                    if detecting { ProgressView().controlSize(.small) } else { Label("Detect Fields", systemImage: "sparkles") }
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || detecting)
                .help("Fill the form from BibTeX, RIS or similar in the text, a DOI or arXiv id, or Apple Intelligence")
                Spacer()
                Button("Clear Fields", role: .destructive) { entry.fields = []; status = nil }
                    .disabled(!hasContent)
            }
            .controlSize(.regular)
        }
        .padding(16)
    }

    var selectionBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.cursor").foregroundStyle(activeSelection.isEmpty ? Color.secondary : Color.accentColor)
            if activeSelection.isEmpty {
                Text("Select some text, then click \(Image(systemName: "text.insert")) beside a field, or press ⌘1–⌘9.")
                    .foregroundStyle(.secondary)
            } else {
                Text("“\(activeSelection)”").lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text("\(activeSelection.count) characters").font(.caption).foregroundStyle(.tertiary).monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(activeSelection.isEmpty ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(Color.accentColor.opacity(0.12)),
                    in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Fields

    var fieldsPane: some View {
        Form {
            Section("Required") { ForEach(required, id: \.self) { row($0, required: true) } }
            if !optional.isEmpty { Section("Optional") { ForEach(optional, id: \.self) { row($0, required: false) } } }
            if !extras.isEmpty { Section("More") { ForEach(extras, id: \.self) { row($0, required: false) } } }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    func binding(_ f: String) -> Binding<String> {
        Binding(get: { entry.string(f, macros: .none) ?? "" },
                set: { entry.set(f, string: $0.isEmpty ? nil : $0) })
    }

    @ViewBuilder func row(_ f: String, required: Bool) -> some View {
        let shortcut = shortcutFields.firstIndex(of: f).map { $0 + 1 }
        let multiline = f == "abstract" || f == "note"
        HStack(alignment: multiline ? .top : .firstTextBaseline, spacing: 8) {
            HStack(spacing: 4) {
                Text(FieldEditorRow.label(for: f)).fontWeight(required ? .medium : .regular).lineLimit(1)
                if let shortcut { Text("⌘\(shortcut)").font(.caption2).foregroundStyle(.tertiary) }
            }
            .frame(width: 112, alignment: .leading)
            TextField(FieldEditorRow.label(for: f), text: binding(f), prompt: Text(required ? "Required" : ""),
                      axis: multiline ? .vertical : .horizontal)
                .labelsHidden()
                .textFieldStyle(.plain)
                .multilineTextAlignment(.leading)
                .lineLimit(multiline ? 2...5 : 1...1)
                .frame(maxWidth: .infinity, alignment: .leading)
            assignButton(f, shortcut: shortcut)
        }
    }

    @ViewBuilder func assignButton(_ f: String, shortcut: Int?) -> some View {
        let b = Button { assign(f) } label: {
            Image(systemName: "text.insert")
                .font(.body.weight(.medium))
                .foregroundStyle(activeSelection.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.accentColor))
        }
        .buttonStyle(.borderless)
        .focusable(false)
        .accessibilityLabel("Use Selection for \(FieldEditorRow.label(for: f))")
        .help(activeSelection.isEmpty ? "Select text first" : "Use the selected text for \(FieldEditorRow.label(for: f))")
        if let shortcut, let key = Character("\(shortcut)").asKeyEquivalent {
            b.keyboardShortcut(key, modifiers: .command)
        } else {
            b
        }
    }

    // MARK: Footer

    var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            DisclosureGroup(isExpanded: $showBibTeX) {
                ScrollView {
                    Text(hasContent ? BibWriter.write(previewEntry) : "Nothing yet: fill in a field to see the BibTeX.")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(hasContent ? .primary : .secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: 96)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
            } label: {
                Text("BibTeX").font(.callout.weight(.medium))
            }
            HStack(spacing: 10) {
                if let status {
                    Label(status.text, systemImage: status.isError ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(.callout)
                        .foregroundStyle(status.isError ? Color.orange : Color.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button(added > 0 ? "Done" : "Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add & Next") { add(another: true) }
                    .disabled(!hasContent)
                    .help("Add this publication and start another from the same text")
                Button("Add") { add(another: false) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!hasContent)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: Actions

    func assign(_ f: String) {
        let s = activeSelection
        guard !s.isEmpty else {
            status = ("Select part of the text first, then send it to a field.", true)
            return
        }
        let person = Preferences.fields.kind(of: f) == .person
        guard let v = TextAssignment.value(s, for: f, existing: entry.string(f, macros: .none), isPerson: person) else { return }
        entry.set(f, string: v)
        status = nil
    }

    func add(another: Bool) {
        controller.add([entry], forceGenerateKeys: true)
        added += 1
        if another {
            entry = BibEntry(type: entry.type, citeKey: "")
            status = ("Added \(added) publication\(added == 1 ? "" : "s"). Select the next one’s details.", false)
        } else {
            dismiss()
        }
    }

    /// Fills empty fields from the text: a reference format, then a DOI or arXiv
    /// lookup, then Apple Intelligence.
    func detect() async {
        detecting = true
        defer { detecting = false }
        let source = activeSelection.isEmpty ? text : activeSelection
        var found: BibEntry?
        var how = ""
        if let e = ReferenceImporter.parse(source).first {
            found = e; how = "the reference in the text"
        } else if let id = ReferenceIdentifier.detectAll(in: source).first, let e = try? await ReferenceFetcher().fetch(id) {
            found = e; how = id.description
        } else if SmartCitationParser.isAvailable, let e = try? await SmartCitationParser.parse(source).first {
            found = e; how = "Apple Intelligence"
        }
        guard let found else {
            status = (SmartCitationParser.isAvailable ? "No reference found in the text." :
                        "No reference format, DOI or arXiv id found. \(SmartCitationParser.unavailableReason)", true)
            return
        }
        var filled = 0
        if !hasContent { entry.type = found.type }
        for field in found.fields where !BibSpecialFields.isManaged(field.name) && (entry.value(field.name)?.isEmpty ?? true) {
            entry.set(field.name, field.value)
            filled += 1
        }
        status = (filled == 0 ? "Nothing new found; your fields were kept." : "Filled \(filled) field\(filled == 1 ? "" : "s") from \(how). Check them before adding.", false)
    }
}

private extension Character {
    var asKeyEquivalent: KeyEquivalent? { KeyEquivalent(self) }
}
