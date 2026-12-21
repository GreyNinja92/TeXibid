import SwiftUI
import UniformTypeIdentifiers
import BibCore

extension UTType {
    /// The same UTI BibDesk declares for .bib files.
    static let bibtex = UTType(importedAs: "org.tug.tex.bibtex", conformingTo: .plainText)
}

struct BibDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.bibtex, .plainText] }
    static var writableContentTypes: [UTType] { [.bibtex] }

    var library: BibLibrary
    /// Problems found while reading; the affected text is kept verbatim.
    var parseIssues: [BibParseIssue] = []
    /// Identifies this document to the Save Document hook (not saved in the file).
    var hookToken = UUID()
    /// The file's text encoding: detected when read, kept when saved (Library ▸ Text Encoding).
    var encoding: String.Encoding = Preferences.newDocumentEncoding

    init(library: BibLibrary = BibLibrary()) {
        self.library = library
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let decoded = TextEncodings.decode(data, fallback: Preferences.openFallbackEncoding)
        let result = BibParser.parse(decoded.text)
        library = result.library
        parseIssues = result.issues
        encoding = decoded.encoding
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        var lib = library
        let d = UserDefaults.standard
        if d.bool(forKey: Preferences.autoSortCrossrefs), lib.needsCrossrefSort { lib.sortForCrossrefs() }
        if d.bool(forKey: Preferences.convertToTeXOnSave) {
            // Only edited entries are converted, so untouched entries stay byte-identical.
            for e in lib.entries where e.rawSource == nil {
                var c = e
                for i in c.fields.indices {
                    c.fields[i].value = BibValue(parts: c.fields[i].value.parts.map { p in
                        if case .literal(let s) = p { return .literal(TeXConverter.toTeX(s)) } else { return p }
                    })
                }
                if c != e { lib.replaceEntry(c) }
            }
        }
        let text = BibWriter.write(lib, options: Preferences.fileWriterOptions(encoding: encoding))
        // Characters the encoding can't hold are written as TeX; others stop the save with an explanation.
        let data = try TextEncodings.encode(text, as: encoding)
        SaveHooks.willWrite(hookToken)
        return FileWrapper(regularFileWithContents: data)
    }
}
