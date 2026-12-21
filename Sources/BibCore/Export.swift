import Foundation

/// Writers for other reference formats ("Copy As" / Export).
public enum ReferenceExporter {
    static let info = TypeInfo.shared

    // MARK: RIS

    public static func ris(_ entries: [BibEntry], macros: MacroResolver = .standard) -> String {
        // A blank line between records, as most reference managers write RIS.
        entries.map { ris($0, macros: macros) }.joined(separator: "\n")
    }

    public static func ris(_ e: BibEntry, macros: MacroResolver = .standard) -> String {
        var lines: [String] = []
        func line(_ tag: String, _ v: String) { lines.append("\(tag)  - \(v)") }
        line("TY", info.lookup("RISTypesForBibTeXTypes", key: e.normalizedType) ?? "GEN")
        for p in e.names("author", macros: macros) where !p.isOthers { line("AU", plainName(p)) }
        for p in e.names("editor", macros: macros) where !p.isOthers {
            line(info.lookup("RISTagsForBibTeXFieldNames", type: e.normalizedType, key: "Editor") ?? "ED", plainName(p))
        }
        for f in e.fields where !BibSpecialFields.isManaged(f.name) {
            let key = f.key
            if ["author", "editor", "keywords", "pages", "year", "month"].contains(key) { continue }
            let v = TeX.toUnicode(f.value.expanded(with: macros))
            if let tag = info.lookup("RISTagsForBibTeXFieldNames", type: e.normalizedType, key: BibWriter.formatName(key, .capitalized)) {
                line(tag, v)
            }
        }
        if let pages = e.string("pages", macros: macros) {
            let parts = TeX.toUnicode(pages).components(separatedBy: CharacterSet(charactersIn: "–-")).filter { !$0.isEmpty }
            if let sp = parts.first { line("SP", sp.trimmingCharacters(in: .whitespaces)) }
            if parts.count > 1, let ep = parts.last { line("EP", ep.trimmingCharacters(in: .whitespaces)) }
        }
        let y = e.year(macros: macros)
        if !y.isEmpty {
            let m = e.string("month", macros: macros).flatMap(FormatParser.monthNumber).map { String(format: "%02d", $0) } ?? ""
            line("PY", m.isEmpty ? y : "\(y)/\(m)//")
        }
        for k in e.keywords { line("KW", k) }
        line("ID", e.citeKey)
        line("ER", "")
        return lines.joined(separator: "\n") + "\n"
    }

    static func plainName(_ p: BibName) -> String {
        [p.lastName, TeX.toUnicode(p.jr), p.firstName].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    // MARK: Refer / EndNote

    public static func refer(_ entries: [BibEntry], macros: MacroResolver = .standard) -> String {
        entries.map { e -> String in
            var lines = ["%0 " + (info.lookup("ReferTypesForBibTeXTypes", key: e.normalizedType) ?? "Generic")]
            for p in e.names("author", macros: macros) where !p.isOthers { lines.append("%A " + plainName(p)) }
            for p in e.names("editor", macros: macros) where !p.isOthers { lines.append("%E " + plainName(p)) }
            for f in e.fields where !BibSpecialFields.isManaged(f.name) && !["author", "editor"].contains(f.key) {
                let name = BibWriter.formatName(f.key, .capitalized)
                if let tag = info.lookup("ReferTagsForBibTeXFieldNames", key: name) {
                    lines.append("%\(tag) " + TeX.toUnicode(f.value.expanded(with: macros)))
                }
            }
            if !e.year(macros: macros).isEmpty, !lines.contains(where: { $0.hasPrefix("%D ") }) { lines.append("%D " + e.year(macros: macros)) }
            lines.append("%F " + e.citeKey)
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
    }

    // MARK: CSL-JSON

    public static func cslJSON(_ entries: [BibEntry], macros: MacroResolver = .standard) -> String {
        let reverse = Dictionary(CSLJSON.typeMap.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        let items: [[String: Any]] = entries.map { e in
            var d: [String: Any] = ["id": e.citeKey, "citation-key": e.citeKey, "type": reverse[e.normalizedType] ?? (e.normalizedType == "phdthesis" || e.normalizedType == "mastersthesis" ? "thesis" : "document")]
            func names(_ f: String) -> [[String: String]] {
                e.names(f, macros: macros).filter { !$0.isOthers }.map { p in
                    var n: [String: String] = ["family": TeX.toUnicode(p.last)]
                    if !p.first.isEmpty { n["given"] = p.firstName }
                    if !p.von.isEmpty { n["non-dropping-particle"] = TeX.toUnicode(p.von) }
                    if !p.jr.isEmpty { n["suffix"] = TeX.toUnicode(p.jr) }
                    return n
                }
            }
            let a = names("author"); if !a.isEmpty { d["author"] = a }
            let ed = names("editor"); if !ed.isEmpty { d["editor"] = ed }
            let map: [String: String] = ["title": "title", "volume": "volume", "number": "issue", "pages": "page", "publisher": "publisher",
                                         "address": "publisher-place", "doi": "DOI", "url": "URL", "isbn": "ISBN", "issn": "ISSN",
                                         "abstract": "abstract", "note": "note", "edition": "edition", "series": "collection-title",
                                         "journal": "container-title", "booktitle": "container-title", "keywords": "keyword", "language": "language"]
            for (f, k) in map {
                guard let v = e.string(f, macros: macros) else { continue }
                d[k] = TeX.toUnicode(v)
            }
            let y = e.year(macros: macros)
            if let yi = Int(y.prefix(4)) {
                var parts: [Int] = [yi]
                if let m = e.string("month", macros: macros).flatMap(FormatParser.monthNumber) { parts.append(m) }
                d["issued"] = ["date-parts": [parts]]
            }
            return d
        }
        let data = (try? JSONSerialization.data(withJSONObject: items, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    // MARK: MODS

    public static func mods(_ entries: [BibEntry], macros: MacroResolver = .standard) -> String {
        var out = #"<?xml version="1.0" encoding="UTF-8"?>"# + "\n" + #"<modsCollection xmlns="http://www.loc.gov/mods/v3">"# + "\n"
        let genres = modsGenres()
        for e in entries {
            func x(_ s: String) -> String { xmlEscape(TeX.toUnicode(s)) }
            out += "<mods ID=\"\(xmlEscape(e.citeKey))\">\n"
            out += "  <titleInfo><title>\(x(e.string("title", macros: macros) ?? ""))</title></titleInfo>\n"
            for (f, role) in [("author", "author"), ("editor", "editor")] {
                for p in e.names(f, macros: macros) where !p.isOthers {
                    out += "  <name type=\"personal\">"
                    if !p.first.isEmpty { out += "<namePart type=\"given\">\(xmlEscape(p.firstName))</namePart>" }
                    out += "<namePart type=\"family\">\(xmlEscape(p.lastName))</namePart>"
                    out += "<role><roleTerm authority=\"marcrelator\" type=\"text\">\(role)</roleTerm></role></name>\n"
                }
            }
            let g = genres[e.normalizedType]
            for s in g?["self"] ?? [] { out += "  <genre>\(s)</genre>\n" }
            out += "  <originInfo>"
            if !e.year(macros: macros).isEmpty { out += "<dateIssued>\(x(e.year(macros: macros)))</dateIssued>" }
            if let p = e.string("publisher", macros: macros) { out += "<publisher>\(x(p))</publisher>" }
            if let a = e.string("address", macros: macros) { out += "<place><placeTerm type=\"text\">\(x(a))</placeTerm></place>" }
            out += "</originInfo>\n"
            if let host = e.string("journal", macros: macros) ?? e.string("booktitle", macros: macros) {
                out += "  <relatedItem type=\"host\"><titleInfo><title>\(x(host))</title></titleInfo>"
                for s in g?["host"] ?? [] { out += "<genre>\(s)</genre>" }
                out += "<part>"
                if let v = e.string("volume", macros: macros) { out += "<detail type=\"volume\"><number>\(x(v))</number></detail>" }
                if let n = e.string("number", macros: macros) { out += "<detail type=\"issue\"><number>\(x(n))</number></detail>" }
                if let pg = e.string("pages", macros: macros) {
                    let parts = TeX.toUnicode(pg).components(separatedBy: CharacterSet(charactersIn: "–-")).filter { !$0.isEmpty }
                    out += "<extent unit=\"page\"><start>\(xmlEscape(parts.first ?? ""))</start>"
                    if parts.count > 1 { out += "<end>\(xmlEscape(parts.last!))</end>" }
                    out += "</extent>"
                }
                out += "</part></relatedItem>\n"
            }
            for (f, t) in [("doi", "doi"), ("isbn", "isbn"), ("issn", "issn"), ("url", "uri")] {
                if let v = e.string(f, macros: macros) { out += "  <identifier type=\"\(t)\">\(x(v))</identifier>\n" }
            }
            if let a = e.string("abstract", macros: macros) { out += "  <abstract>\(x(a))</abstract>\n" }
            for k in e.keywords { out += "  <subject><topic>\(xmlEscape(k))</topic></subject>\n" }
            out += "</mods>\n"
        }
        return out + "</modsCollection>\n"
    }

    static func modsGenres() -> [String: [String: [String]]] {
        guard let url = Bundle.module.url(forResource: "TypeInfo", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let g = root["MODSGenresForBibTeXType"] as? [String: [String: [String]]] else { return [:] }
        return g
    }

    public static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: amsrefs

    public static func amsrefs(_ entries: [BibEntry], macros: MacroResolver = .standard) -> String {
        entries.map { e in
            var lines = ["\\bib{\(e.citeKey)}{\(e.normalizedType == "inproceedings" ? "article" : e.normalizedType)}{"]
            for p in e.names("author", macros: macros) where !p.isOthers {
                lines.append("  author={\([p.von, p.last].filter { !$0.isEmpty }.joined(separator: " ")), \(p.first)},")
            }
            for p in e.names("editor", macros: macros) where !p.isOthers {
                lines.append("  editor={\([p.von, p.last].filter { !$0.isEmpty }.joined(separator: " ")), \(p.first)},")
            }
            let map = ["title": "title", "journal": "journal", "booktitle": "booktitle", "volume": "volume", "number": "number",
                       "pages": "pages", "year": "date", "publisher": "publisher", "address": "address", "doi": "doi", "url": "eprint", "note": "note"]
            for f in e.fields where !BibSpecialFields.isManaged(f.name) {
                if let k = map[f.key] { lines.append("  \(k)={\(f.value.expanded(with: macros))},") }
            }
            return lines.joined(separator: "\n") + "\n}"
        }.joined(separator: "\n\n") + "\n"
    }

    // MARK: Minimal BibTeX

    /// Only the standard fields for each type: no Bdsk-*, dates, abstracts or local paths.
    public static func minimalBibTeX(_ entries: [BibEntry], options: BibWriterOptions = .init()) -> String {
        var o = options
        o.preserveUnmodified = false
        return entries.map { e in
            var m = e
            let allowed = Set((BibEntryType.named(e.type).map { $0.required + $0.optional } ?? []) + ["crossref", "doi", "url"])
            m.fields = e.fields.filter { allowed.contains($0.key) || (BibEntryType.named(e.type) == nil && !BibSpecialFields.isManaged($0.name)) }
            return BibWriter.write(m, options: o)
        }.joined(separator: "\n\n") + "\n"
    }

    /// Full BibTeX for entries plus the macros and crossref parents they need.
    public static func bibTeX(_ entries: [BibEntry], from library: BibLibrary, includeParents: Bool = true, options: BibWriterOptions = .init()) -> String {
        var list = entries
        if includeParents {
            let keys = Set(entries.map { $0.citeKey.lowercased() })
            for e in entries {
                if let p = library.crossrefParent(of: e), !keys.contains(p.citeKey.lowercased()), !list.contains(where: { $0.id == p.id }) { list.append(p) }
            }
        }
        let used = Set(list.flatMap { $0.fields.flatMap { $0.value.macroNames.map { $0.lowercased() } } })
        var out = ""
        for m in library.stringMacros where used.contains(m.name.lowercased()) {
            out += "@string{\(m.name) = \(m.value.bibTeXExpression)}\n"
        }
        if !out.isEmpty { out += "\n" }
        out += list.map { BibWriter.write($0, options: options) }.joined(separator: "\n\n")
        return out + "\n"
    }
}
