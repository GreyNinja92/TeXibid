import SwiftUI
import BibCore

/// BibDesk's File ▸ Open Using Filter…: runs a shell command with a file on
/// standard input and opens what it prints (BibTeX, or any format BibStudio
/// imports) as a new, untitled library.
@MainActor
enum OpenUsingFilter {
    static func run(newDocument: NewDocumentAction) {
        let panel = NSOpenPanel()
        panel.message = "Choose a file to open through a filter"
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let command = askCommand(for: url) else { return }
        remember(command)
        Task {
            do {
                let data = try Data(contentsOf: url)
                let output = try await ShellFilter.run(command: command, input: data, directory: url.deletingLastPathComponent())
                guard let doc = document(from: output) else {
                    alert("The filter produced no references.", detail: output.isEmpty ? "Its output was empty." : String(output.prefix(300)))
                    return
                }
                newDocument(doc)
            } catch {
                alert("Couldn’t open \(url.lastPathComponent) using the filter.", detail: error.localizedDescription)
            }
        }
    }

    /// The filter's output as a library: BibTeX is kept whole (macros, groups);
    /// other formats are imported as publications.
    static func document(from output: String) -> BibDocument? {
        if ReferenceFormat.detect(output) == .bibtex || output.contains("@") && ReferenceFormat.detect(output) == nil {
            let r = BibParser.parse(output)
            if !r.library.entries.isEmpty {
                var d = BibDocument(library: r.library)
                d.parseIssues = r.issues
                return d
            }
        }
        let entries = ReferenceImporter.parse(output)
        guard !entries.isEmpty else { return nil }
        var lib = BibLibrary()
        lib.addPublications(entries)
        return BibDocument(library: lib)
    }

    static func askCommand(for url: URL) -> String? {
        let alert = NSAlert()
        alert.messageText = "Open “\(url.lastPathComponent)” Using Filter"
        alert.informativeText = "The command gets the file on standard input and should print BibTeX (or RIS, MEDLINE, CSL-JSON…) on standard output. It runs in the file’s folder, e.g. iconv -f latin1 -t utf-8."
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        let box = NSComboBox(frame: NSRect(x: 0, y: 0, width: 380, height: 26))
        box.addItems(withObjectValues: history)
        box.stringValue = history.first ?? ""
        box.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        box.completes = true
        alert.accessoryView = box
        alert.window.initialFirstResponder = box
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let c = box.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? nil : c
    }

    static var history: [String] { Preferences.defaults.stringArray(forKey: Preferences.filterCommands) ?? [] }

    static func remember(_ command: String) {
        Preferences.defaults.set(Array(([command] + history.filter { $0 != command }).prefix(15)), forKey: Preferences.filterCommands)
    }

    static func alert(_ message: String, detail: String) {
        let a = NSAlert()
        a.messageText = message
        a.informativeText = detail
        a.runModal()
    }
}
