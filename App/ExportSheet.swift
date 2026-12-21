import SwiftUI
import AppKit
import BibCore
import UniformTypeIdentifiers

/// Export: pick a format from a gallery grouped by what it's for, see the first
/// few publications in it, then save or copy.
struct ExportSheet: View {
    let controller: DocumentController
    @Environment(\.dismiss) private var dismiss

    @AppStorage("ExportLastFormat") private var lastFormat = ExportFormat.bibtex.label
    @State private var format: ExportFormat = .bibtex
    @State private var selectionOnly = false
    @State private var showExporter = false
    @State private var exportDoc = ExportFile(wrapper: FileWrapper(regularFileWithContents: Data()))
    @State private var copied = false

    static let previewCount = 3

    var customFormats: [ExportFormat] { TemplateLibrary.customTemplates.map { .custom($0) } }
    var allFormats: [ExportFormat] { ExportFormat.builtIn + customFormats }

    var groups: [(title: String, formats: [ExportFormat])] {
        var g: [(String, [ExportFormat])] = [
            ("BibTeX & LaTeX", [.bibtex, .minimal, .amsrefs]),
            ("Other Reference Managers", [.ris, .cslJSON, .refer, .mods]),
            ("Documents", [.docx, .doc, .rtf, .rtfd, .html, .text]),
            ("Feeds", [.rss]),
        ]
        if !customFormats.isEmpty { g.append(("Your Templates", customFormats)) }
        return g
    }

    var entries: [BibEntry] { selectionOnly ? controller.selectedEntries : controller.lib.entries }

    var body: some View {
        let count = entries.count
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                gallery
                    .frame(width: 320)
                Divider()
                preview(count: count)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack(spacing: 10) {
                Picker("Publications", selection: $selectionOnly) {
                    Text("All (\(controller.lib.entries.count))").tag(false)
                    Text("Selected (\(controller.session.selection.count))").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(controller.session.selection.isEmpty)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if format.richDocumentType == nil {
                    Button(copied ? "Copied" : "Copy") { copy() }
                        .help("Copy the export to the clipboard instead of saving a file")
                        .disabled(count == 0)
                }
                Button("Export \(count) Publication\(count == 1 ? "" : "s")…") { export() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(count == 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 900, height: 600)
        .onAppear {
            if let f = allFormats.first(where: { $0.label == lastFormat }) { format = f }
            selectionOnly = controller.session.selection.count > 1
        }
        .onChange(of: format) { lastFormat = format.label; copied = false }
        .onChange(of: selectionOnly) { copied = false }
        .fileExporter(isPresented: $showExporter, document: exportDoc, contentType: format.contentType,
                      defaultFilename: (controller.fileURL?.deletingPathExtension().lastPathComponent ?? "Bibliography") + "." + format.fileExtension) { _ in
            dismiss()
        }
    }

    // MARK: Gallery

    var gallery: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Export").font(.title3.weight(.semibold))
                    Spacer()
                    HelpLink(topic: "exporting")
                }
                .padding(.horizontal, 6)
                ForEach(groups, id: \.title) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                            .padding(.horizontal, 6)
                        ForEach(group.formats) { f in tile(f) }
                    }
                }
                if customFormats.isEmpty {
                    Text("Your own templates appear here: add them in Settings ▸ Templates.")
                        .font(.caption).foregroundStyle(.tertiary).padding(.horizontal, 6)
                }
            }
            .padding(14)
        }
        .background(.background.secondary)
    }

    func tile(_ f: ExportFormat) -> some View {
        let selected = f == format
        return Button { format = f } label: {
            HStack(spacing: 10) {
                Image(systemName: f.icon)
                    .font(.title3)
                    .foregroundStyle(selected ? Color.white : Color.accentColor)
                    .frame(width: 32, height: 32)
                    .background(selected ? Color.accentColor : Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(f.shortLabel).fontWeight(.medium)
                        Text(".\(f.fileExtension)").font(.caption.monospaced()).foregroundStyle(.tertiary)
                    }
                    Text(f.purpose).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(6)
            .background(selected ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
    }

    // MARK: Preview

    func preview(count: Int) -> some View {
        let sample = Array(entries.prefix(Self.previewCount))
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label(format.label, systemImage: format.icon).font(.headline)
                Spacer()
                if count > 0 {
                    Text(count > sample.count ? "Preview of the first \(sample.count) of \(count)" : "Preview")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            if sample.isEmpty {
                ContentUnavailableView("Nothing to Export", systemImage: "tray", description: Text("Select some publications, or export all of them."))
            } else {
                ScrollView {
                    previewBody(sample)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                .background(format.richDocumentType != nil || format == .rtf ? Color.white : Color.clear)
            }
        }
    }

    @ViewBuilder func previewBody(_ sample: [BibEntry]) -> some View {
        let data = controller.exportData(format, entries: sample, wholeLibrary: false)
        if format.isRich, let rich = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil),
           let attributed = try? AttributedString(rich, including: \.appKit) {
            Text(attributed).textSelection(.enabled).environment(\.colorScheme, .light)
        } else {
            Text(String(decoding: data, as: UTF8.self))
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    // MARK: Actions

    func export() {
        do {
            exportDoc = ExportFile(wrapper: try controller.exportFile(format, selectionOnly: selectionOnly))
            showExporter = true
        } catch {
            controller.session.errorMessage = "Couldn’t export as \(format.label): \(error.localizedDescription)"
        }
    }

    func copy() {
        let data = controller.exportData(format, selectionOnly: selectionOnly)
        Pasteboard.copy(String(decoding: data, as: UTF8.self))
        copied = true
    }
}

extension ExportFormat {
    var isRich: Bool { richDocumentType != nil || self == .rtf }

    var shortLabel: String {
        switch self {
        case .rtf: return "Rich Text"
        case .rtfd: return "Rich Text with Attachments"
        case .docx: return "Word"
        case .doc: return "Word 97–2004"
        case .custom(let u): return u.deletingPathExtension().lastPathComponent
        default: return label
        }
    }

    var purpose: String {
        switch self {
        case .bibtex: return "Everything, including macros and groups"
        case .minimal: return "Standard fields only, no BibDesk extras"
        case .amsrefs: return "For amsrefs in LaTeX documents"
        case .ris: return "Zotero, Mendeley, EndNote, Papers"
        case .cslJSON: return "Zotero, Pandoc and citeproc"
        case .refer: return "EndNote and Refer-based tools"
        case .mods: return "Library catalogues and archives"
        case .docx, .doc: return "A formatted reference list for Word"
        case .rtf: return "A formatted list for Pages or TextEdit"
        case .rtfd: return "Formatted list with attachments"
        case .html: return "A web page of the publications"
        case .text: return "A plain formatted reference list"
        case .rss: return "A feed of the publications"
        case .custom: return "Your template"
        }
    }

    var icon: String {
        switch self {
        case .bibtex: return "curlybraces"
        case .minimal: return "curlybraces.square"
        case .amsrefs: return "function"
        case .ris: return "arrow.left.arrow.right"
        case .cslJSON: return "chevron.left.forwardslash.chevron.right"
        case .refer: return "doc.text"
        case .mods: return "building.columns"
        case .docx, .doc: return "doc.richtext"
        case .rtf: return "textformat"
        case .rtfd: return "doc.on.doc"
        case .html: return "globe"
        case .text: return "text.alignleft"
        case .rss: return "dot.radiowaves.up.forward"
        case .custom: return "doc.badge.gearshape"
        }
    }
}


/// The file to export. The wrapper is built once and never changed afterwards.
struct ExportFile: FileDocument, @unchecked Sendable {
    static var readableContentTypes: [UTType] { [.data] }
    static var writableContentTypes: [UTType] { [.data, .package] }
    let wrapper: FileWrapper
    init(wrapper: FileWrapper) { self.wrapper = wrapper }
    init(configuration: ReadConfiguration) throws { wrapper = configuration.file }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { wrapper }
}

extension ExportFormat {
    var contentType: UTType {
        switch self {
        case .rtfd: return .rtfd
        case .doc: return UTType("com.microsoft.word.doc") ?? .data
        case .docx: return UTType("org.openxmlformats.wordprocessingml.document") ?? .data
        default: return UTType(filenameExtension: fileExtension) ?? .plainText
        }
    }
}

