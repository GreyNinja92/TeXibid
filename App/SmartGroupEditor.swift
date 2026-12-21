import SwiftUI
import BibCore

/// New / Edit Smart Group: rules on top, the publications they match underneath,
/// updating as you edit. New groups can start from a suggestion.
struct SmartGroupEditor: View {
    let existing: SmartGroup?
    let controller: DocumentController
    let index: LibraryIndex
    @Environment(\.dismiss) private var dismiss
    @State private var group = SmartGroup(name: "")
    @FocusState private var nameFocused: Bool

    var keys: [String] {
        var seen = Set<String>()
        return ([SmartCondition.anyField, "Author", "Editor", "Title", "Year", "Journal", "Booktitle", "Keywords", "Abstract", "Note",
                 SmartCondition.citeKeyKey, SmartCondition.typeKey, BibSpecialFields.dateAdded, BibSpecialFields.dateModified,
                 SmartCondition.localFileKey, SmartCondition.remoteURLKey, "Rating", "Read"] + index.allFieldNames)
            .filter { seen.insert($0.lowercased()).inserted }
    }

    var matches: [BibEntry] {
        let ctx = SmartContext(macros: index.macros, settings: index.settings, staticGroups: index.staticGroups, sessionStart: controller.session.sessionStart)
        return controller.lib.entries.filter { group.matches($0, context: ctx) }
    }

    var trimmedName: String { group.name.trimmingCharacters(in: .whitespaces) }
    var nameTaken: Bool {
        controller.lib.smartGroups.contains { $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame && $0.name != existing?.name }
    }

    var body: some View {
        let found = matches
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if existing == nil { suggestions }
                    rules
                }
                .padding(20)
            }
            .frame(height: 280)
            Divider()
            results(found)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                if nameTaken {
                    Label("Another smart group has this name", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.callout)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(existing == nil ? "Create Smart Group" : "Save") {
                    var g = group
                    g.name = trimmedName
                    controller.saveSmartGroup(g, replacing: existing)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedName.isEmpty || nameTaken)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 780, height: 660)
        .onAppear {
            if let existing { group = existing } else { nameFocused = true }
        }
    }

    // MARK: Header

    var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "gearshape.2.fill")
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Color.purple.gradient, in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: $group.name, prompt: Text("Smart Group Name"))
                    .textFieldStyle(.plain)
                    .font(.title3.weight(.semibold))
                    .focused($nameFocused)
                Text("Smart groups keep themselves up to date as publications change.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            HelpLink(topic: "groups")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    // MARK: Rules

    var suggestions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Start from").font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            FlowLayout(spacing: 6) {
                ForEach(SmartGroup.suggestions, id: \.group.name) { s in
                    Button {
                        let keepName = !trimmedName.isEmpty && !SmartGroup.suggestions.contains { $0.group.name == trimmedName }
                        let name = keepName ? group.name : s.group.name
                        group = s.group
                        group.name = name
                    } label: {
                        Label(s.group.name, systemImage: s.icon)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Capsule().fill(.quaternary.opacity(0.7)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    var rules: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Include publications matching")
                Picker("Match", selection: $group.conjunction) {
                    Text("All").tag(SmartGroup.Conjunction.and)
                    Text("Any").tag(SmartGroup.Conjunction.or)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(group.conditions.count < 2)
                Text(group.conditions.count < 2 ? "of this condition:" : "of these conditions:")
            }
            .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                ForEach($group.conditions) { $c in
                    ConditionRow(condition: $c, keys: keys, canRemove: group.conditions.count > 1) {
                        group.conditions.removeAll { $0.id == c.id }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
                }
            }
            Button { group.conditions.append(SmartCondition()) } label: {
                Label("Add Condition", systemImage: "plus.circle.fill")
            }
            .buttonStyle(.borderless)
        }
    }

    // MARK: Results

    func results(_ found: [BibEntry]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("\(found.count) matching publication\(found.count == 1 ? "" : "s")").font(.headline).monospacedDigit()
                Text("of \(controller.lib.entries.count)").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            if found.isEmpty {
                ContentUnavailableView("No Matches", systemImage: "line.3.horizontal.decrease.circle",
                                       description: Text("Nothing in the library matches these conditions yet."))
            } else {
                List(found.prefix(500)) { e in
                    HStack(spacing: 10) {
                        Image(systemName: SidebarView.icon(forType: e.normalizedType)).foregroundStyle(.secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.title().isEmpty ? "Untitled" : e.title()).lineLimit(1)
                            Text([e.people().prefix(3).map { TeX.toUnicode($0.lastName) }.joined(separator: ", "), e.year()]
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text(e.citeKey).font(.caption.monospaced()).foregroundStyle(.tertiary)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
    }
}
