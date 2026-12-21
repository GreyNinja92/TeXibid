import Foundation

/// Typesets entries with a BibTeX style, like BibDesk's TeX preview
/// (pdflatex → bibtex → pdflatex ×2 in a scratch folder).
public struct TeXPreview: Sendable {
    public var style: String
    public var texBinDirectory: URL
    public var template: String

    /// The page is cropped to the bibliography (preview package), so the PDF
    /// shows at a readable size instead of a mostly empty page.
    public static let defaultTemplate = #"""
    \documentclass[11pt]{article}
    \usepackage[utf8]{inputenc}
    \usepackage[T1]{fontenc}
    \usepackage{lmodern}
    \usepackage[paperwidth=4.6in,paperheight=40in,margin=0.15in]{geometry}
    \usepackage{url}
    \usepackage[active,tightpage]{preview}
    \PreviewEnvironment{thebibliography}
    \setlength\PreviewBorder{8pt}
    \pagestyle{empty}
    \renewcommand{\refname}{}
    <<Preamble>>
    \begin{document}
    \nocite{<<CiteKeys>>}
    \bibliographystyle{<<Style>>}
    \bibliography{<<File>>}
    \end{document}
    """#

    public static let commonStyles = ["plain", "unsrt", "alpha", "abbrv", "ieeetr", "acm", "apalike", "siam", "plainnat", "unsrtnat", "abbrvnat"]

    public init(style: String = "plain", texBinDirectory: URL = URL(fileURLWithPath: "/Library/TeX/texbin"), template: String = TeXPreview.defaultTemplate) {
        self.style = style
        self.texBinDirectory = texBinDirectory
        self.template = template
    }

    public var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: texBinDirectory.appendingPathComponent("pdflatex").path) &&
        FileManager.default.isExecutableFile(atPath: texBinDirectory.appendingPathComponent("bibtex").path)
    }

    public struct Output: Sendable {
        public var pdf: URL?
        /// The \bibitem list bibtex produced (BibDesk's "Copy As LaTeX").
        public var bbl: String
        public var log: String
    }

    public struct Failure: Error, LocalizedError, Sendable {
        public var log: String
        public var errorDescription: String? {
            let lines = log.split(separator: "\n").filter { $0.hasPrefix("!") || $0.contains("Warning--") || $0.contains("error message") }
            return lines.isEmpty ? "TeX failed. See the log for details." : lines.prefix(4).joined(separator: "\n")
        }
    }

    /// Runs the preview. `bibTeX` must contain the entries, their crossref parents and macros.
    public func run(citeKeys: [String], bibTeX: String, preamble: String? = nil, latex: Bool = true) async throws -> Output {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BibStudioPreview-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bib = dir.appendingPathComponent("preview.bib")
        try bibTeX.write(to: bib, atomically: true, encoding: .utf8)
        let tex = template
            .replacingOccurrences(of: "<<CiteKeys>>", with: citeKeys.joined(separator: ","))
            .replacingOccurrences(of: "<<File>>", with: "preview")
            .replacingOccurrences(of: "<<Style>>", with: style)
            .replacingOccurrences(of: "<<Preamble>>", with: preamble ?? "")
        try tex.write(to: dir.appendingPathComponent("preview.tex"), atomically: true, encoding: .utf8)

        var log = ""
        func step(_ tool: String, _ args: [String]) async throws -> Int32 {
            let (status, out) = try await Self.exec(texBinDirectory.appendingPathComponent(tool), args, cwd: dir)
            log += "$ \(tool) \(args.joined(separator: " "))\n\(out)\n"
            return status
        }
        let latexArgs = ["-interaction=nonstopmode", "-halt-on-error", "preview.tex"]
        if try await step("pdflatex", latexArgs) != 0 { throw Failure(log: log) }
        _ = try await step("bibtex", ["preview"])
        let bbl = (try? String(contentsOf: dir.appendingPathComponent("preview.bbl"), encoding: .utf8)) ?? ""
        if !latex { return Output(pdf: nil, bbl: bbl, log: log) }
        _ = try await step("pdflatex", latexArgs)
        if try await step("pdflatex", latexArgs) != 0 { throw Failure(log: log) }
        let pdf = dir.appendingPathComponent("preview.pdf")
        return Output(pdf: FileManager.default.fileExists(atPath: pdf.path) ? pdf : nil, bbl: bbl, log: log)
    }

    static func exec(_ tool: URL, _ args: [String], cwd: URL) async throws -> (Int32, String) {
        try await Task.detached {
            let p = Process()
            p.executableURL = tool
            p.arguments = args
            p.currentDirectoryURL = cwd
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = tool.deletingLastPathComponent().path + ":" + (env["PATH"] ?? "/usr/bin:/bin")
            p.environment = env
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            p.standardInput = FileHandle.nullDevice
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
}
