import SwiftUI
import BibCore

/// BibDesk's custom citations drawer: your own cite commands (\citet, \citep…).
/// Drag a command into your TeX editor to cite the selected publications with
/// it, or click it to copy.
struct CitationsDrawer: View {
    let controller: DocumentController
    @State private var commands: [Item] = (Preferences.defaults.stringArray(forKey: Preferences.customCiteCommands) ?? []).map(Item.init)
    @State private var selection: Item.ID?
    @State private var copied: Item.ID?

    struct Item: Identifiable, Hashable {
        var id = UUID()
        var command: String
        init(_ c: String) { command = c }
    }

    var keys: [String] { controller.selectedKeys }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Custom Citations").font(.headline)
            Text(keys.isEmpty ? "Select publications, then drag or click a command." : "Drag into your editor or click to copy.")
                .font(.caption).foregroundStyle(.secondary)
            List(selection: $selection) {
                ForEach($commands) { $item in
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("command", text: $item.command, prompt: Text("citet"))
                            .labelsHidden()
                            .font(.system(.body, design: .monospaced))
                            .onSubmit(save)
                        if !keys.isEmpty {
                            Text(copied == item.id ? "Copied" : Preferences.citation(for: keys, command: item.command))
                                .font(.caption).foregroundStyle(copied == item.id ? Color.green : Color.secondary)
                                .lineLimit(1).truncationMode(.tail)
                        }
                    }
                    .padding(.vertical, 2)
                    .tag(item.id)
                    .draggable(Preferences.citation(for: keys, command: item.command))
                    .contextMenu {
                        Button("Copy Cite Command") { copy(item) }.disabled(keys.isEmpty)
                        Button("Remove", role: .destructive) { commands.removeAll { $0.id == item.id }; save() }
                    }
                    .onTapGesture(count: 2) { copy(item) }
                }
                .onMove { commands.move(fromOffsets: $0, toOffset: $1); save() }
            }
            .listStyle(.inset)
            HStack {
                Button { commands.append(Item("citecommand")); save() } label: { Image(systemName: "plus") }
                Button { commands.removeAll { $0.id == selection }; save() } label: { Image(systemName: "minus") }
                    .disabled(selection == nil)
                Spacer()
                Button("Copy") { if let i = commands.first(where: { $0.id == selection }) { copy(i) } }
                    .disabled(selection == nil || keys.isEmpty)
            }
            .buttonStyle(.borderless)
        }
        .padding(10)
        .onChange(of: commands) { save() }
    }

    func copy(_ item: Item) {
        guard !keys.isEmpty else { return }
        Pasteboard.copy(Preferences.citation(for: keys, command: item.command))
        copied = item.id
        Task { try? await Task.sleep(for: .seconds(1.2)); if copied == item.id { copied = nil } }
    }

    func save() {
        Preferences.defaults.set(commands.map { $0.command.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                                 forKey: Preferences.customCiteCommands)
    }
}
