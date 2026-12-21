import Foundation

/// A template engine compatible with BibDesk's template syntax:
///
/// - `<$key.path/>` inserts a value
/// - `<$key>…</$key>` repeats for each item of a collection (with `<?$key>` separating items)
/// - `<$key?>…<?$key?>…</$key?>` shows the first part when the value is non-empty, else the second
/// - `<$key=text?>` / `<$key~text?>` compare for equality / containment instead
/// - `<$key.@componentsJoinedByComma/>`, `@componentsJoinedByAnd`, `@componentsJoinedByCommaAndAnd`,
///   `@componentsJoinedByForwardSlash`, `@count`
/// - string transforms: `stringByRemovingTeX`, `stringByRemovingCurlyBraces`, `lowercaseString`,
///   `uppercaseString`, `capitalizedString`, `xmlString`, `stringByAddingPercentEscapes`, `lastPathComponent`
///
/// Tags that stand alone on a line remove that line, as in BibDesk.
public struct BibTemplate: Sendable {
    public enum Escaping: Sendable { case none, html, rtf, tex }

    indirect enum Node: Sendable {
        case text(String)
        case value(String)
        case loop(String, body: [Node], separator: [Node])
        case condition(String, op: Character?, operand: String, yes: [Node], no: [Node])
    }

    let nodes: [Node]
    public var escaping: Escaping

    public init(_ source: String, escaping: Escaping = .none) {
        self.escaping = escaping
        var src = source
        if escaping == .rtf {
            // RTF editors sometimes insert control words inside tags: <$\CocoaLigature0 authors\CocoaLigature1 .name/>
            let re = try! NSRegularExpression(pattern: #"<\??/?\$[^<>]*>"#)
            let ctl = try! NSRegularExpression(pattern: #"\\[A-Za-z]+-?\d* ?"#)
            let ns = src as NSString
            var out = ""
            var last = 0
            for m in re.matches(in: src, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let tag = ns.substring(with: m.range)
                out += ctl.stringByReplacingMatches(in: tag, range: NSRange(location: 0, length: (tag as NSString).length), withTemplate: "")
                last = m.range.location + m.range.length
            }
            out += ns.substring(from: last)
            src = out
        }
        var p = TemplateParser(Self.removeTagLines(src))
        nodes = p.parse(until: nil).nodes
    }

    /// Removes the newline after block tags that are alone on their line.
    static func removeTagLines(_ s: String) -> String {
        let re = try! NSRegularExpression(pattern: #"(?m)^[ \t]*(<\??/?\$[^<>]*\??>)[ \t]*\n"#)
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1")
    }

    public func render(_ root: TemplateObject) -> String {
        render(nodes, root)
    }

    func render(_ nodes: [Node], _ ctx: TemplateObject) -> String {
        var out = ""
        for n in nodes {
            switch n {
            case .text(let t): out += t
            case .value(let path):
                // Nested template output is already escaped.
                let v = ctx.resolve(path).stringValue
                out += path == "publicationsUsingTemplate" ? v : escape(v)
            case .loop(let path, let body, let sep):
                let items = ctx.resolve(path).items
                for (i, item) in items.enumerated() {
                    if i > 0 { out += render(sep, item) }
                    out += render(body, item)
                }
            case .condition(let path, let op, let operand, let yes, let no):
                let v = ctx.resolve(path)
                let ok: Bool
                switch op {
                case "=": ok = v.stringValue.caseInsensitiveCompare(operand) == .orderedSame
                case "~": ok = v.stringValue.localizedCaseInsensitiveContains(operand)
                default: ok = !v.isEmpty
                }
                out += render(ok ? yes : no, ctx)
            }
        }
        return out
    }

    func escape(_ s: String) -> String {
        switch escaping {
        case .none: return s
        case .html: return ReferenceExporter.xmlEscape(s)
        case .tex: return s
        case .rtf:
            var o = ""
            for u in s.unicodeScalars {
                switch u {
                case "\\": o += "\\\\"
                case "{": o += "\\{"
                case "}": o += "\\}"
                case "\n": o += "\\\n"
                default:
                    if u.value < 128 { o.unicodeScalars.append(u) } else if u.value < 0x10000 { o += "\\uc0\\u\(Int16(bitPattern: UInt16(u.value))) " } else { o += "?" }
                }
            }
            return o
        }
    }
}

private struct TemplateParser {
    let s: [Character]
    var i = 0
    init(_ source: String) { s = Array(source) }

    struct Result { var nodes: [BibTemplate.Node]; var terminator: String? }

    /// Parses until one of the terminators (`</$key>`, `<?$key>`, `<?$key?>`, `</$key?>`).
    mutating func parse(until terms: [String]?) -> Result {
        var nodes: [BibTemplate.Node] = []
        var text = ""
        func flush() { if !text.isEmpty { nodes.append(.text(text)); text = "" } }
        while i < s.count {
            if s[i] == "<", let tag = peekTag() {
                if let terms, terms.contains(tag.raw) {
                    i += tag.length
                    flush()
                    return Result(nodes: nodes, terminator: tag.raw)
                }
                switch tag.kind {
                case .value(let path):
                    i += tag.length; flush(); nodes.append(.value(path))
                case .open(let path):
                    i += tag.length; flush()
                    let body = parse(until: ["</$\(path)>", "<?$\(path)>"])
                    var sep: [BibTemplate.Node] = []
                    if body.terminator == "<?$\(path)>" { sep = parse(until: ["</$\(path)>"]).nodes }
                    nodes.append(.loop(path, body: body.nodes, separator: sep))
                case .condition(let path, let op, let operand, let raw):
                    i += tag.length; flush()
                    let yes = parse(until: ["</$\(path)?>", "<?$\(path)?>"])
                    var no: [BibTemplate.Node] = []
                    if yes.terminator == "<?$\(path)?>" { no = parse(until: ["</$\(path)?>"]).nodes }
                    _ = raw
                    nodes.append(.condition(path, op: op, operand: operand, yes: yes.nodes, no: no))
                case .other:
                    text.append(s[i]); i += 1
                }
            } else {
                text.append(s[i]); i += 1
            }
        }
        flush()
        return Result(nodes: nodes, terminator: nil)
    }

    enum Kind { case value(String), open(String), condition(String, Character?, String, String), other }

    func peekTag() -> (raw: String, kind: Kind, length: Int)? {
        guard i + 2 < s.count, s[i] == "<" else { return nil }
        var j = i + 1
        while j < s.count, s[j] != ">", s[j] != "<", j - i < 400 { j += 1 }
        guard j < s.count, s[j] == ">" else { return nil }
        let raw = String(s[i...j])
        let inner = String(s[(i + 1)..<j])
        let len = j - i + 1
        if inner.hasPrefix("$") && inner.hasSuffix("/") {
            return (raw, .value(String(inner.dropFirst().dropLast())), len)
        }
        if inner.hasPrefix("$") && inner.hasSuffix("?") {
            let body = String(inner.dropFirst().dropLast())
            if let r = body.firstIndex(where: { $0 == "=" || $0 == "~" }) {
                return (raw, .condition(String(body[..<r]), body[r], String(body[body.index(after: r)...]), raw), len)
            }
            return (raw, .condition(body, nil, "", raw), len)
        }
        if inner.hasPrefix("$") && !inner.contains(" ") {
            return (raw, .open(String(inner.dropFirst())), len)
        }
        if inner.hasPrefix("/$") || inner.hasPrefix("?$") { return (raw, .other, len) }
        return nil
    }
}

// MARK: - Template values

public indirect enum TemplateValue: Sendable {
    case string(String)
    case list([TemplateObject])
    case object(TemplateObject)
    case none

    var stringValue: String {
        switch self {
        case .string(let s): return s
        case .object(let o): return o.description
        case .list(let l): return l.map(\.description).joined(separator: ", ")
        case .none: return ""
        }
    }

    var items: [TemplateObject] {
        switch self {
        case .list(let l): return l
        case .object(let o): return [o]
        case .string(let s): return s.isEmpty ? [] : [.text(s)]
        case .none: return []
        }
    }

    var isEmpty: Bool {
        switch self {
        case .string(let s): return s.isEmpty
        case .list(let l): return l.isEmpty
        case .object: return false
        case .none: return true
        }
    }
}

/// Things a template can look into.
public enum TemplateObject: Sendable, CustomStringConvertible {
    case document(TemplateDocument)
    case publication(BibEntry, index: Int, doc: TemplateDocument)
    case person(BibName)
    case url(URL)
    case text(String)
    case field(name: String, value: String)
    case date(Date)

    public var description: String {
        switch self {
        case .document(let d): return d.fileName
        case .publication(let e, _, _): return e.citeKey
        case .person(let p): return p.displayName
        case .url(let u): return u.isFileURL ? u.path : u.absoluteString
        case .text(let t): return t
        case .field(let n, let v): return "\(n): \(v)"
        case .date(let d): return d.formatted(date: .long, time: .omitted)
        }
    }

    func resolve(_ path: String) -> TemplateValue {
        var parts = path.split(separator: ".").map(String.init)
        guard !parts.isEmpty else { return .object(self) }
        var value: TemplateValue = .object(self)
        while !parts.isEmpty {
            let key = parts.removeFirst()
            value = Self.step(value, key, rest: &parts)
        }
        return value
    }

    static func step(_ v: TemplateValue, _ key: String, rest: inout [String]) -> TemplateValue {
        // Collection operators
        if key.hasPrefix("@") {
            let items = v.items.map(\.description)
            switch key {
            case "@count": return .string(String(v.items.count))
            case "@componentsJoinedByComma": return .string(items.joined(separator: ", "))
            case "@componentsJoinedByAnd": return .string(items.joined(separator: " and "))
            case "@componentsJoinedByForwardSlash": return .string(items.joined(separator: "/"))
            case "@componentsJoinedByCommaAndAnd":
                switch items.count {
                case 0, 1: return .string(items.first ?? "")
                case 2: return .string(items.joined(separator: " and "))
                default: return .string(items.dropLast().joined(separator: ", ") + ", and " + items.last!)
                }
            case "@firstObject": return v.items.first.map { .object($0) } ?? .none
            case "@lastObject": return v.items.last.map { .object($0) } ?? .none
            default: return v
            }
        }
        // Map over lists: authors.lastName → list of last names
        if case .list(let l) = v {
            return .list(l.map { o -> TemplateObject in
                var r = rest
                let x = step(.object(o), key, rest: &r)
                return x.items.first ?? .text("")
            })
        }
        if case .string(let s) = v { return .string(stringTransform(s, key)) }
        guard case .object(let o) = v else { return .none }
        return o.value(forKey: key, rest: &rest)
    }

    static func stringTransform(_ s: String, _ key: String) -> String {
        switch key {
        case "stringByRemovingTeX", "stringByDeTeXifyingString": return TeX.toUnicode(s)
        case "stringByRemovingCurlyBraces": return s.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        case "lowercaseString": return s.lowercased()
        case "uppercaseString": return s.uppercased()
        case "capitalizedString": return s.capitalized
        case "xmlString", "stringByEscapingHTML": return ReferenceExporter.xmlEscape(s)
        case "stringByAddingPercentEscapes": return s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s
        case "lastPathComponent": return (s as NSString).lastPathComponent
        case "stringByDeletingPathExtension": return (s as NSString).deletingPathExtension
        case "stringByRemovingNewlines": return s.replacingOccurrences(of: "\n", with: " ")
        case "stringByTrimming", "trimmedString": return s.trimmingCharacters(in: .whitespacesAndNewlines)
        case "stringByAppendingCommaAndSpaceIfNotEmpty": return s.isEmpty ? s : s + ", "
        case "stringByAppendingCommaIfNotEmpty": return s.isEmpty ? s : s + ","
        case "stringByAppendingSpaceIfNotEmpty": return s.isEmpty ? s : s + " "
        case "stringByAppendingDoubleSpaceIfNotEmpty": return s.isEmpty ? s : s + "  "
        case "stringByAppendingFullStopIfNotEmpty": return s.isEmpty || s.hasSuffix(".") ? s : s + "."
        case "stringByAppendingColonAndSpaceIfNotEmpty": return s.isEmpty ? s : s + ": "
        case "stringByPrependingCommaAndSpaceIfNotEmpty": return s.isEmpty ? s : ", " + s
        case "stringByPrependingSpaceIfNotEmpty": return s.isEmpty ? s : " " + s
        case "parenthesizedStringIfNotEmpty": return s.isEmpty ? s : "(" + s + ")"
        case "stringByAbbreviatingWithTildeInPath": return (s as NSString).abbreviatingWithTildeInPath
        case "rssDescription": return s
        default: return s
        }
    }

    func value(forKey key: String, rest: inout [String]) -> TemplateValue {
        switch self {
        case .text(let t):
            return .string(Self.stringTransform(t, key))
        case .field(let n, let v):
            switch key {
            case "name": return .string(n)
            case "value": return .string(v)
            default: return .string(Self.stringTransform(v, key))
            }
        case .date(let d):
            switch key {
            case "rssDescription":
                let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
                return .string(f.string(from: d))
            case "standardDescription": return .string(BibSpecialFields.dateString(d))
            case "shortDescription": return .string(d.formatted(date: .abbreviated, time: .omitted))
            default: return .string(d.formatted(date: .long, time: .omitted))
            }
        case .url(let u):
            switch key {
            case "URL": return .object(self)
            case "path": return .string(u.isFileURL ? u.path : u.absoluteString)
            case "absoluteString": return .string(u.absoluteString)
            case "lastPathComponent": return .string(u.lastPathComponent)
            case "host": return .string(u.host ?? "")
            default: return .string(u.absoluteString)
            }
        case .person(let p):
            switch key {
            case "name": return .string(p.displayName)
            case "normalizedName": return .string(p.sortName)
            case "abbreviatedName": return .string([p.initials, p.lastName].filter { !$0.isEmpty }.joined(separator: " "))
            case "abbreviatedNormalizedName": return .string(p.abbreviated)
            case "lastName": return .string(p.lastName)
            case "firstName": return .string(p.firstName)
            case "vonPart": return .string(TeX.toUnicode(p.von))
            case "jrPart": return .string(TeX.toUnicode(p.jr))
            case "fullLastName": return .string(p.lastName)
            default: return .string(p.displayName)
            }
        case .document(let d):
            switch key {
            case "publications": return .list(d.entries.enumerated().map { .publication($1, index: $0 + 1, doc: d) })
            case "publicationsUsingTemplate":
                let t = d.itemTemplate.map { BibTemplate($0, escaping: d.escaping) }
                return .string(d.entries.enumerated().map { i, e in
                    let o = TemplateObject.publication(e, index: i + 1, doc: d)
                    return t.map { $0.render(o) } ?? e.formattedReference(macros: d.macros)
                }.joined())
            case "fileName": return .string(d.fileName)
            case "currentDate": return .object(.date(Date()))
            case "fileURL": return .string(d.fileURL?.absoluteString ?? "")
            case "documentInfo":
                guard !rest.isEmpty else { return .none }
                return .string(d.documentInfo[rest.removeFirst().lowercased()] ?? "")
            default: return .none
            }
        case .publication(let e, let index, let d):
            let m = d.macros
            switch key {
            case "citeKey": return .string(e.citeKey)
            case "pubType", "type": return .string(e.normalizedType)
            case "displayType": return .string(BibEntryType.label(for: e.type))
            case "itemIndex": return .string(String(index))
            case "title": return .string(e.title(macros: m))
            case "year": return .string(e.year(macros: m))
            case "container": return .string(e.venue(macros: m))
            case "fields":
                guard !rest.isEmpty else { return .none }
                let f = rest.removeFirst()
                return .string(Self.fieldValue(e, f, d))
            case "authors": return .list(e.names("author", macros: m).filter { !$0.isOthers }.map { .person($0) })
            case "editors": return .list(e.names("editor", macros: m).filter { !$0.isOthers }.map { .person($0) })
            case "authorsOrEditors": return .list(e.people(macros: m).filter { !$0.isOthers }.map { .person($0) })
            case "pubAuthorsForDisplay", "bibTeXAuthorStringNormalized":
                return .string(e.people(macros: m).map(\.displayName).joined(separator: ", "))
            case "keywords": return .list(e.keywords.map { .text($0) })
            case "localFiles", "existingLocalFiles":
                return .list(e.linkedFiles.compactMap { $0.resolvedURL(relativeTo: d.baseDirectory) ?? $0.relativePath.map { URL(fileURLWithPath: $0) } }.map { .url($0) })
            case "remoteURLs": return .list(e.linkedURLs.map { .url($0) })
            case "bibTeXString": return .string(BibWriter.write(e))
            case "RISString": return .string(ReferenceExporter.ris(e, macros: m))
            case "formattedReference": return .string(e.formattedReference(macros: m))
            case "dateAdded": return .string(e.dateAdded?.formatted(date: .abbreviated, time: .omitted) ?? "")
            case "dateModified": return .string(e.dateModified?.formatted(date: .abbreviated, time: .omitted) ?? "")
            case "rating": return .string(String(e.rating()))
            case "pubDate":
                let y = Int(e.year(macros: m).prefix(4)) ?? 1970
                let mo = e.string("month", macros: m).flatMap(FormatParser.monthNumber) ?? 1
                return .object(.date(DateComponents(calendar: .init(identifier: .gregorian), year: y, month: mo, day: 1).date ?? Date()))
            case "allFields":
                let r = d.resolve(e)
                var items = r.fields.filter { !BibSpecialFields.isManaged($0.name) }.map { TemplateObject.field(name: BibWriter.formatName($0.name, .capitalized), value: TeX.toUnicode($0.value.expanded(with: m))) }
                if rest.first == "@nonEmpty" { rest.removeFirst(); items = items.filter { if case .field(_, let v) = $0 { return !v.isEmpty } else { return true } } }
                return .list(items)
            default:
                // Unknown keys fall back to a field of that name (BibDesk's valueForUndefinedKey).
                return .string(Self.fieldValue(e, key, d))
            }
        }
    }

    static func fieldValue(_ e: BibEntry, _ field: String, _ d: TemplateDocument) -> String {
        let resolved = d.crossrefParents[e.id].map { _ in d.resolve(e) } ?? e
        switch field {
        case "Cite Key": return e.citeKey
        case "BibTeX Type": return e.normalizedType
        default:
            let raw = resolved.string(field, macros: d.macros) ?? ""
            // Rich output (HTML, RSS, RTF) gets readable Unicode, as BibDesk's exports do
            // ("Über", not "{\"U}ber"); plain-text and LaTeX templates keep the TeX.
            switch d.escaping {
            case .html, .rtf: return TeX.toUnicode(raw)
            case .none, .tex: return raw
            }
        }
    }
}

/// Document-level data for templates.
public struct TemplateDocument: Sendable {
    public var entries: [BibEntry]
    public var fileName: String
    public var macros: MacroResolver
    public var documentInfo: [String: String]
    public var baseDirectory: URL?
    public var fileURL: URL?
    public var itemTemplate: String?
    public var escaping: BibTemplate.Escaping
    var crossrefParents: [UUID: BibEntry]

    public init(entries: [BibEntry], library: BibLibrary, fileURL: URL?, itemTemplate: String? = nil, escaping: BibTemplate.Escaping = .none) {
        self.entries = entries
        self.fileName = fileURL?.lastPathComponent ?? "Untitled.bib"
        self.macros = library.macroResolver
        self.documentInfo = Dictionary(library.documentInfo.map { ($0.key, $0.value.expanded(with: .none)) }, uniquingKeysWith: { a, _ in a })
        self.baseDirectory = fileURL?.deletingLastPathComponent()
        self.fileURL = fileURL
        self.itemTemplate = itemTemplate
        self.escaping = escaping
        var parents: [UUID: BibEntry] = [:]
        for e in entries { if let p = library.crossrefParent(of: e) { parents[e.id] = p } }
        self.crossrefParents = parents
    }

    func resolve(_ e: BibEntry) -> BibEntry {
        guard let p = crossrefParents[e.id] else { return e }
        var r = e
        for f in p.fields where r.value(f.name)?.isEmpty ?? true { r.fields.append(f) }
        return r
    }
}
