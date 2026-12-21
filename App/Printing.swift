import AppKit
import BibCore

/// Prints publications as a formatted bibliography (BibDesk "Print…").
@MainActor
enum Printing {
    static func print(_ entries: [BibEntry], controller: DocumentController) {
        guard !entries.isEmpty else { return }
        let html = TemplateLibrary.render(.html, entries: entries, library: controller.lib, fileURL: controller.fileURL)
        guard let data = html.data(using: .utf8),
              let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil) else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.isVerticallyCentered = false
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        view.textStorage?.setAttributedString(attr)
        view.sizeToFit()
        let op = NSPrintOperation(view: view, printInfo: info)
        op.jobTitle = controller.fileURL?.deletingPathExtension().lastPathComponent ?? "Bibliography"
        op.runModal(for: NSApp.keyWindow ?? NSWindow(), delegate: nil, didRun: nil, contextInfo: nil)
    }
}
