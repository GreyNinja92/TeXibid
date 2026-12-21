import Foundation

/// A file attached to an entry.
public struct LinkedFile: Hashable, Sendable, Identifiable {
    public enum Source: Hashable, Sendable {
        /// BibDesk `Bdsk-File-N` (base64 property list).
        case bibDesk(field: String)
        /// JabRef / biblatex `file = {Desc:path:Type;...}`.
        case jabRef(index: Int)
        /// A plain path field such as `pdf` or `local-url`.
        case pathField(String)
    }

    public var source: Source
    /// Path relative to the .bib file's folder (or absolute).
    public var relativePath: String?
    /// macOS bookmark data, used when the relative path no longer resolves.
    public var bookmark: Data?

    public var id: String {
        switch source {
        case .bibDesk(let f): return f
        case .jabRef(let i): return "file#\(i)"
        case .pathField(let f): return f
        }
    }

    public init(source: Source, relativePath: String?, bookmark: Data? = nil) {
        self.source = source
        self.relativePath = relativePath
        self.bookmark = bookmark
    }

    public var displayName: String {
        guard let p = relativePath else { return "Unresolved file" }
        return (p as NSString).lastPathComponent
    }

    /// Resolves the file on disk relative to the folder containing the .bib file.
    public func resolvedURL(relativeTo baseDirectory: URL?) -> URL? {
        if let p = relativePath {
            let expanded = (p as NSString).expandingTildeInPath
            let url: URL
            if expanded.hasPrefix("/") {
                url = URL(fileURLWithPath: expanded)
            } else if let base = baseDirectory {
                // appendingPathComponent works whether or not the base URL ends in "/".
                url = base.appendingPathComponent(expanded).standardizedFileURL
            } else {
                url = URL(fileURLWithPath: expanded)
            }
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }
}

public enum LinkedFileCodec {
    static let plistPrefix = "YnBsaXN0" // base64 of "bplist"

    /// Decodes a `Bdsk-File-N` value.
    public static func decodeBibDesk(_ value: String) -> (relativePath: String?, bookmark: Data?) {
        var b64 = value.filter { !$0.isWhitespace }
        guard b64.hasPrefix(plistPrefix) else {
            // Older files stored a plain path.
            return (value, nil)
        }
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else { return (nil, nil) }

        // BibDesk writes either a plain binary plist dictionary or (optionally) an
        // NSKeyedArchiver archive of one. Try both, as BibDesk does.
        if let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
           dict["$archiver"] == nil {
            return (dict["relativePath"] as? String, (dict["bookmark"] as? Data) ?? (dict["aliasData"] as? Data))
        }
        if let dict = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSDictionary.self, NSString.self, NSData.self], from: data) as? [String: Any] {
            return (dict["relativePath"] as? String, (dict["bookmark"] as? Data) ?? (dict["aliasData"] as? Data))
        }
        return (nil, nil)
    }

    /// Encodes a `Bdsk-File-N` value the way BibDesk does (binary plist, base64).
    public static func encodeBibDesk(relativePath: String, fileURL: URL?) -> String {
        var dict: [String: Any] = ["relativePath": relativePath]
        if let url = fileURL, let bm = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            dict["bookmark"] = bm
        }
        let data = (try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)) ?? Data()
        return data.base64EncodedString()
    }

    /// Parses JabRef's `file` field: `Description:path:Type;...` with `\:` and `\;` escapes.
    public static func parseJabRef(_ value: String) -> [String] {
        var files: [String] = []
        var fieldParts: [String] = []
        var cur = ""
        var escape = false
        func endFile() {
            fieldParts.append(cur); cur = ""
            let path = fieldParts.count >= 2 ? fieldParts[1] : fieldParts[0]
            if !path.isEmpty { files.append(path) }
            fieldParts = []
        }
        for c in value {
            if escape { cur.append(c); escape = false; continue }
            switch c {
            case "\\": escape = true
            case ":":
                // Windows drive letters (C:\...) are part of the path.
                if cur.count == 1, cur.first!.isLetter, fieldParts.count == 1 { cur.append(c) }
                else { fieldParts.append(cur); cur = "" }
            case ";": endFile()
            default: cur.append(c)
            }
        }
        if !cur.isEmpty || !fieldParts.isEmpty { endFile() }
        return files
    }

    /// Makes a path relative to `base` if it lives under it, else returns it absolute.
    public static func relativePath(for url: URL, from base: URL?) -> String {
        guard let base else { return url.path }
        let basePath = base.standardizedFileURL.path
        let filePath = url.standardizedFileURL.path
        let baseComps = basePath.split(separator: "/")
        let fileComps = filePath.split(separator: "/")
        var common = 0
        while common < baseComps.count, common < fileComps.count, baseComps[common] == fileComps[common] { common += 1 }
        if common == 0 { return filePath }
        let ups = Array(repeating: "..", count: baseComps.count - common)
        return (ups + fileComps[common...].map(String.init)).joined(separator: "/")
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

extension BibEntry {
    /// All files attached to the entry, in field order.
    public var linkedFiles: [LinkedFile] {
        var result: [LinkedFile] = []
        let bdsk = fields.filter { $0.key.hasPrefix("bdsk-file-") }
            .sorted { (Int($0.key.dropFirst(10)) ?? 0) < (Int($1.key.dropFirst(10)) ?? 0) }
        for f in bdsk {
            let (rel, bm) = LinkedFileCodec.decodeBibDesk(f.value.expanded(with: .none))
            result.append(LinkedFile(source: .bibDesk(field: f.name), relativePath: rel, bookmark: bm))
        }
        if let file = string("file") {
            for (i, path) in LinkedFileCodec.parseJabRef(file).enumerated() {
                result.append(LinkedFile(source: .jabRef(index: i), relativePath: path))
            }
        }
        for name in ["pdf", "local-url"] {
            if let p = string(name) {
                let path = p.hasPrefix("file://") ? (URL(string: p)?.path ?? p) : p
                result.append(LinkedFile(source: .pathField(name), relativePath: path))
            }
        }
        return result
    }

    /// Web links: `url`, `doi`, `Bdsk-Url-N`, arXiv eprint.
    public var linkedURLs: [URL] {
        var urls: [URL] = []
        func add(_ s: String?) {
            guard let s, let u = URL(string: s.trimmingCharacters(in: .whitespaces)), u.scheme != nil, !urls.contains(u) else { return }
            urls.append(u)
        }
        add(string("url"))
        if let doi = string("doi") {
            let clean = doi.replacingOccurrences(of: #"^(https?://(dx\.)?doi\.org/|doi:)"#, with: "", options: [.regularExpression, .caseInsensitive])
            add("https://doi.org/" + (clean.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? clean))
        }
        for f in fields where f.key.hasPrefix("bdsk-url-") { add(f.value.expanded(with: .none)) }
        if let e = string("eprint"), (string("archiveprefix") ?? string("eprinttype") ?? "").lowercased() == "arxiv" {
            add("https://arxiv.org/abs/\(e)")
        }
        return urls
    }

    /// Attaches a file using BibDesk's `Bdsk-File-N` encoding.
    public mutating func attachFile(_ url: URL, relativeTo base: URL?) {
        let existing = fields.compactMap { f -> Int? in f.key.hasPrefix("bdsk-file-") ? Int(f.key.dropFirst(10)) : nil }
        let n = (existing.max() ?? 0) + 1
        let rel = LinkedFileCodec.relativePath(for: url, from: base)
        set("Bdsk-File-\(n)", string: LinkedFileCodec.encodeBibDesk(relativePath: rel, fileURL: url))
    }

    public mutating func removeLinkedFile(_ file: LinkedFile) {
        switch file.source {
        case .bibDesk(let field):
            set(field, nil)
            // Renumber remaining Bdsk-File-N fields so BibDesk sees a contiguous list.
            var n = 1
            for i in fields.indices where fields[i].key.hasPrefix("bdsk-file-") {
                fields[i].name = "Bdsk-File-\(n)"; n += 1
            }
        case .jabRef(let index):
            guard let raw = string("file") else { return }
            var items = raw.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
            if items.indices.contains(index) { items.remove(at: index) }
            set("file", string: items.isEmpty ? nil : items.joined(separator: ";"))
        case .pathField(let f):
            set(f, nil)
        }
    }
}

extension BibEntry {
    /// True if the entry has any BibDesk link fields (Bdsk-File-N / Bdsk-Url-N).
    public var hasBibDeskLinks: Bool {
        fields.contains { $0.key.hasPrefix("bdsk-file-") || $0.key.hasPrefix("bdsk-url-") }
    }

    /// Adds the `Bdsk-Url-N` / `Bdsk-File-N` fields BibDesk would create from
    /// `Url`, `Doi`, `Citeseerurl` and `Local-Url`, keeping the original fields.
    ///
    /// BibDesk performs this conversion itself when it opens an entry that has
    /// those fields but no link fields, and then shows a "These fields are being
    /// deprecated" alert. Writing the links up front lets BibDesk open the file
    /// silently. Like BibDesk, this does nothing if the entry already has links.
    @discardableResult
    public mutating func addBibDeskLinkFields(settings: FieldSettings = .standard, baseDirectory: URL? = nil) -> Bool {
        guard !hasBibDeskLinks else { return false }
        var changed = false
        for f in settings.localFileFields {
            guard let v = string(f, macros: .none), !v.isEmpty else { continue }
            let path = v.hasPrefix("file://") ? (URL(string: v)?.path ?? v) : (v as NSString).expandingTildeInPath
            let url = path.hasPrefix("/") ? URL(fileURLWithPath: path)
                : (baseDirectory?.appendingPathComponent(path) ?? URL(fileURLWithPath: path)).standardizedFileURL
            // BibDesk only converts files it can find.
            if FileManager.default.fileExists(atPath: url.path) { attachFile(url, relativeTo: baseDirectory); changed = true }
        }
        var urls: [String] = []
        for f in settings.remoteURLFields {
            guard var v = string(f, macros: .none)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { continue }
            if v.hasPrefix("\\url{") && v.hasSuffix("}") { v = String(v.dropFirst(5).dropLast()) }
            if f.lowercased() == "doi", !v.contains("://") {
                // Same resolution as BibDesk's -URLForField: the DOI from "10." onward on doi.org.
                guard let r = v.range(of: "10.") else { continue }
                let doi = String(v[r.lowerBound...])
                v = "https://doi.org/" + (doi.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? doi)
            }
            guard let u = URL(string: v), u.scheme != nil else { continue }
            if !urls.contains(where: { $0.caseInsensitiveCompare(u.absoluteString) == .orderedSame }) { urls.append(u.absoluteString) }
        }
        for (i, u) in urls.enumerated() { set("Bdsk-Url-\(i + 1)", string: u); changed = true }
        return changed
    }
}
