import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Reference formats BibStudio can read, matching BibDesk's string parsers.
public enum ReferenceFormat: String, CaseIterable, Sendable {
    case bibtex = "BibTeX"
    case ris = "RIS"
    case medline = "PubMed (MEDLINE)"
    case refer = "Refer / EndNote"
    case webOfScience = "Web of Science"
    case pubmedXML = "PubMed XML"
    case mods = "MODS XML"
    case dublinCore = "Dublin Core XML"
    case marcXML = "MARC XML"
    case cslJSON = "CSL-JSON"
    case html = "Web Page (HTML)"

    /// Guesses the format of some text, like BibDesk's -contentStringType.
    public static func detect(_ text: String) -> ReferenceFormat? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        let head = String(t.prefix(4000))
        func has(_ pattern: String) -> Bool { head.range(of: pattern, options: .regularExpression) != nil }
        if has(#"(?m)^\s*@[A-Za-z]+\s*[{(]"#) { return .bibtex }
        if has(#"(?m)^TY  - "#) { return .ris }
        if has(#"(?m)^PMID- ?\d"#) { return .medline }
        if has(#"(?m)^PT [JBSP]\s*$"#) || has(#"(?m)^FN (ISI|Thomson|Clarivate)"#) { return .webOfScience }
        if has(#"(?m)^%[0A-Z] "#) { return .refer }
        if head.contains("<PubmedArticle") || head.contains("<PubmedArticleSet") { return .pubmedXML }
        if head.contains("<mods") || head.contains("<modsCollection") { return .mods }
        if head.contains("<record") && (head.contains("marc") || head.contains("<datafield")) { return .marcXML }
        if head.contains("<oai_dc:dc") || head.contains("<dc:title") || head.contains("<srw_dc:dc") { return .dublinCore }
        if head.lowercased().contains("<html") || head.lowercased().contains("<meta ") { return .html }
        if (t.hasPrefix("[") || t.hasPrefix("{")) && t.contains("\"type\"") && (t.contains("\"title\"") || t.contains("\"author\"")) { return .cslJSON }
        return nil
    }
}

public enum ReferenceImporter {

    /// Parses text in any supported format into entries (cite keys left empty
    /// for non-BibTeX formats so the caller generates them).
    public static func parse(_ text: String, format: ReferenceFormat? = nil, baseURL: URL? = nil) -> [BibEntry] {
        switch format ?? ReferenceFormat.detect(text) {
        case .bibtex: return BibParser.parseEntries(text).entries
        case .ris: return TaggedParsers.ris(text)
        case .medline: return TaggedParsers.medline(text)
        case .refer: return TaggedParsers.refer(text)
        case .webOfScience: return TaggedParsers.webOfScience(text)
        case .pubmedXML: return XMLFormats.pubmed(text)
        case .mods: return XMLFormats.mods(text)
        case .dublinCore: return XMLFormats.dublinCore(text)
        case .marcXML: return XMLFormats.marc(text)
        case .cslJSON: return CSLJSON.parse(text)
        case .html: return WebPageMetadata.entries(fromHTML: text, url: baseURL)
        case nil: return []
        }
    }
}

// MARK: - Helpers

struct EntryBuilder {
    var type: String
    var fields: [(String, String)] = []
    var authors: [String] = []
    var editors: [String] = []
    var keywords: [String] = []

    init(type: String) { self.type = type }

    mutating func add(_ name: String, _ value: String) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        let n = name.lowercased()
        switch n {
        case "author": authors.append(v)
        case "editor": editors.append(v)
        case "keywords": keywords.append(contentsOf: v.components(separatedBy: CharacterSet(charactersIn: ";")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        default:
            if let i = fields.firstIndex(where: { $0.0 == n }) {
                // Repeated tags (e.g. multiple notes or abstracts) are joined.
                if !fields[i].1.contains(v) { fields[i].1 += (n == "abstract" || n == "annote" || n == "note" ? "\n\n" : "; ") + v }
            } else {
                fields.append((n, v))
            }
        }
    }

    mutating func setIfMissing(_ name: String, _ value: String?) {
        guard let value, !value.isEmpty, !fields.contains(where: { $0.0 == name }) else { return }
        fields.append((name, value))
    }

    func build() -> BibEntry {
        var e = BibEntry(type: type, citeKey: "")
        if !authors.isEmpty { e.fields.append(BibField(name: "author", value: BibValue(authors.joined(separator: " and ")))) }
        if !editors.isEmpty { e.fields.append(BibField(name: "editor", value: BibValue(editors.joined(separator: " and ")))) }
        for (n, v) in fields { e.fields.append(BibField(name: n, value: BibValue(Self.escapeForBibTeX(v)))) }
        if !keywords.isEmpty {
            var seen = Set<String>()
            let kw = keywords.filter { seen.insert($0.lowercased()).inserted }
            e.fields.append(BibField(name: "keywords", value: BibValue(kw.joined(separator: ", "))))
        }
        return e
    }

    /// Makes plain text safe inside braces: balances braces and escapes TeX specials.
    static func escapeForBibTeX(_ s: String) -> String {
        var out = ""
        var depth = 0
        for c in s {
            switch c {
            case "{": depth += 1; out.append(c)
            case "}": if depth > 0 { depth -= 1; out.append(c) } else { out += "\\}" }
            case "%": out += "\\%"
            case "&": out += "\\&"
            case "#": out += "\\#"
            default: out.append(c)
            }
        }
        if depth > 0 { out += String(repeating: "}", count: depth) }
        return out
    }
}

/// Splits "1999/05/12/" or "1999 May 12" into year and month.
func splitDate(_ s: String) -> (year: String?, month: String?) {
    let year = s.range(of: #"(?<!\d)\d{4}(?!\d)"#, options: .regularExpression).map { String(s[$0]) }
    var month: String? = nil
    let parts = s.split(whereSeparator: { "/- ".contains($0) })
    if parts.count > 1 {
        let m = String(parts[1])
        if let n = Int(m), (1...12).contains(n) {
            month = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"][n - 1]
        } else if let n = FormatParser.monthNumber(m) {
            month = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"][n - 1]
        }
    }
    return (year, month)
}

extension BibEntry {
    /// Sets `month` as a macro (jan, feb…) the way BibDesk writes it.
    mutating func setMonthMacro(_ m: String?) {
        guard let m, !m.isEmpty else { return }
        set("month", BibValue(parts: [.macro(m)]))
    }
}

// MARK: - Tagged text formats

enum TaggedParsers {
    /// Splits tagged records. `tag(line)` returns (tag, value) for a tag line,
    /// nil for a continuation line.
    static func records(_ text: String, endTag: String?, startTag: String?, tag: (Substring) -> (String, String)?) -> [[(String, String)]] {
        var recs: [[(String, String)]] = []
        var cur: [(String, String)] = []
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            if let (t, v) = tag(raw) {
                if let startTag, t == startTag, !cur.isEmpty { recs.append(cur); cur = [] }
                if let endTag, t == endTag { if !cur.isEmpty { recs.append(cur) }; cur = []; continue }
                cur.append((t, v))
            } else if !cur.isEmpty {
                let cont = raw.trimmingCharacters(in: .whitespaces)
                if cont.isEmpty { continue }
                cur[cur.count - 1].1 += " " + cont
            }
        }
        if !cur.isEmpty { recs.append(cur) }
        return recs
    }

    static let info = TypeInfo.shared

    // RIS: "TY  - JOUR"
    static func ris(_ text: String) -> [BibEntry] {
        let recs = records(text, endTag: "ER", startTag: "TY") { line in
            guard line.count >= 5, line.dropFirst(2).hasPrefix("  -") else { return nil }
            let tag = String(line.prefix(2))
            guard tag.allSatisfy({ $0.isUppercase || $0.isNumber }) else { return nil }
            return (tag, String(line.dropFirst(6)))
        }
        return recs.map { rec in
            let risType = rec.first { $0.0 == "TY" }?.1.trimmingCharacters(in: .whitespaces) ?? "GEN"
            let type = info.lookup("BibTeXTypesForRISTypes", key: risType) ?? "misc"
            var b = EntryBuilder(type: type)
            var sp: String?, ep: String?
            for (tag, value) in rec where tag != "TY" {
                switch tag {
                case "SP": sp = value
                case "EP": ep = value
                case "PY", "Y1", "DA":
                    let (y, m) = splitDate(value)
                    if let y { b.setIfMissing("year", y) }
                    if let m { b.setIfMissing("__month", m) }
                case "UR", "L1", "L2", "L3", "L4":
                    let field = tag == "UR" ? "url" : (tag == "L1" || tag == "L4" ? "local-url" : "url")
                    b.add(field, value)
                case "DO":
                    b.add("doi", value.replacingOccurrences(of: #"^https?://(dx\.)?doi\.org/"#, with: "", options: .regularExpression))
                default:
                    if let f = info.lookup("BibTeXFieldNamesForRISTags", type: type, key: tag) { b.add(f, value) }
                    else { b.add(tag, value) }
                }
            }
            if let sp { b.add("pages", ep.map { "\(sp)--\($0)" } ?? sp) }
            return finish(b)
        }
    }

    // PubMed MEDLINE: "PMID- 123", "FAU - Smith, John"
    static func medline(_ text: String) -> [BibEntry] {
        let recs = records(text, endTag: nil, startTag: "PMID") { line in
            guard line.count >= 6, line.dropFirst(4).hasPrefix("- ") else { return nil }
            let tag = line.prefix(4).trimmingCharacters(in: .whitespaces)
            guard !tag.isEmpty, tag.allSatisfy({ $0.isUppercase || $0.isNumber }) else { return nil }
            return (tag, String(line.dropFirst(6)))
        }
        return recs.map { rec in
            let pt = rec.filter { $0.0 == "PT" }.map(\.1)
            let type = pt.lazy.compactMap { info.lookup("BibTeXTypesForPubMedTypes", key: $0) }.first ?? "article"
            var b = EntryBuilder(type: type)
            let fau = rec.filter { $0.0 == "FAU" }.map(\.1)
            let au = rec.filter { $0.0 == "AU" }.map(\.1)
            let cn = rec.filter { $0.0 == "CN" }.map { "{\($0.1)}" }
            for a in (fau.isEmpty ? au : fau) + cn { b.add("author", a) }
            for (tag, value) in rec {
                switch tag {
                case "FAU", "AU", "CN", "PT": continue
                case "PMID": b.add("pmid", value)
                case "PMC": b.add("pmcid", value)
                case "DP":
                    let (y, m) = splitDate(value)
                    if let y { b.setIfMissing("year", y) }
                    if let m { b.setIfMissing("__month", m) }
                case "AID", "LID":
                    if value.hasSuffix("[doi]") { b.setIfMissing("doi", value.replacingOccurrences(of: " [doi]", with: "")) }
                case "JT": b.setIfMissing("journal", value)
                case "MH": b.add("keywords", value.replacingOccurrences(of: "*", with: ""))
                case "PG":
                    b.add("pages", value.replacingOccurrences(of: "-", with: "--"))
                default:
                    if let f = info.lookup("BibTeXFieldNamesForPubMedTags", key: tag) {
                        // Prefer the full journal title (JT) over the abbreviation (TA).
                        if f == "Journal" && tag == "TA" { b.add("journal-abbrev", value) } else { b.add(f, value) }
                    }
                }
            }
            if let pmid = rec.first(where: { $0.0 == "PMID" })?.1 { b.add("url", "https://pubmed.ncbi.nlm.nih.gov/\(pmid.trimmingCharacters(in: .whitespaces))/") }
            if !b.fields.contains(where: { $0.0 == "journal" }), let ta = b.fields.first(where: { $0.0 == "journal-abbrev" })?.1 {
                b.add("journal", ta)
            }
            return finish(b)
        }
    }

    // Refer / EndNote: "%A Smith, J."
    static func refer(_ text: String) -> [BibEntry] {
        // Records are separated by blank lines.
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        return blocks.compactMap { block -> BibEntry? in
            let recs = records(block, endTag: nil, startTag: nil) { line in
                guard line.count >= 3, line.first == "%", line.dropFirst(2).first == " " || line.count == 2 else { return nil }
                return (String(line.dropFirst().prefix(1)), String(line.dropFirst(3)))
            }
            guard let rec = recs.first, !rec.isEmpty else { return nil }
            let referType = rec.first { $0.0 == "0" }?.1 ?? "Generic"
            var b = EntryBuilder(type: info.lookup("BibTeXTypesForReferTypes", key: referType) ?? "misc")
            for (tag, value) in rec where tag != "0" {
                switch tag {
                case "D", "8":
                    let (y, m) = splitDate(value)
                    if let y { b.setIfMissing("year", y) }
                    if let m { b.setIfMissing("__month", m) }
                case "P": b.add("pages", value.replacingOccurrences(of: #"(\d)\s*-\s*(\d)"#, with: "$1--$2", options: .regularExpression))
                case "K": for k in value.components(separatedBy: CharacterSet(charactersIn: "\n;,")) { b.add("keywords", k) }
                default:
                    if let f = info.lookup("BibTeXFieldNamesForReferTags", key: tag) { b.add(f, value) }
                }
            }
            return finish(b)
        }
    }

    // Web of Science / ISI: "PT J", "AU Smith, J", "ER"
    static func webOfScience(_ text: String) -> [BibEntry] {
        var recs: [[(String, String)]] = []
        var cur: [(String, String)] = []
        var lastTag = ""
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("ER") { if !cur.isEmpty { recs.append(cur) }; cur = []; continue }
            if line.hasPrefix("EF") || line.hasPrefix("FN ") || line.hasPrefix("VR ") { continue }
            if line.count >= 3, line.prefix(2).allSatisfy({ $0.isUppercase || $0.isNumber }), line.dropFirst(2).first == " " {
                lastTag = String(line.prefix(2))
                cur.append((lastTag, String(line.dropFirst(3))))
            } else if line.hasPrefix("   "), !cur.isEmpty {
                // Continuation: authors/keywords are one per line; others are wrapped text.
                let v = line.trimmingCharacters(in: .whitespaces)
                if ["AU", "AF", "ED", "CR", "C1"].contains(lastTag) { cur.append((lastTag, v)) } else { cur[cur.count - 1].1 += " " + v }
            }
        }
        if !cur.isEmpty { recs.append(cur) }
        return recs.map { rec in
            let dt = rec.first { $0.0 == "DT" }?.1 ?? "Article"
            var type = info.lookup("BibTeXTypesForWebOfScienceTypes", key: dt) ?? "article"
            if rec.first(where: { $0.0 == "PT" })?.1 == "B" { type = "book" }
            if rec.first(where: { $0.0 == "PT" })?.1 == "S", rec.contains(where: { $0.0 == "SE" }) { type = "inproceedings" }
            var b = EntryBuilder(type: type)
            let af = rec.filter { $0.0 == "AF" }.map(\.1)
            for a in af.isEmpty ? rec.filter({ $0.0 == "AU" }).map(\.1) : af { b.add("author", a) }
            var bp: String?, ep: String?
            for (tag, value) in rec {
                switch tag {
                case "AU", "AF", "PT", "DT", "CR", "C1", "NR", "TC", "Z9": continue
                case "BP": bp = value
                case "EP": ep = value
                case "DE", "ID": for k in value.components(separatedBy: ";") { b.add("keywords", k) }
                case "PD":
                    if let m = splitDate("x " + value).month { b.setIfMissing("__month", m) }
                default:
                    if let f = info.lookup("BibTeXFieldNamesForWebOfScienceTags", key: tag) { b.add(f, value) }
                }
            }
            if let bp { b.add("pages", ep.map { "\(bp)--\($0)" } ?? bp) }
            return finish(b)
        }
    }

    /// Converts the temporary `__month` and title-casing quirks.
    static func finish(_ builder: EntryBuilder) -> BibEntry {
        var b = builder
        let month = b.fields.first { $0.0 == "__month" }?.1
        b.fields.removeAll { $0.0 == "__month" }
        var e = b.build()
        e.setMonthMacro(month)
        return e
    }
}

// MARK: - XML formats

/// A tiny DOM built with XMLParser (enough for bibliographic records).
final class XMLNode {
    let name: String
    var attributes: [String: String]
    var children: [XMLNode] = []
    var text = ""
    /// Text and child elements in document order (for mixed content like <i> in titles).
    var ordered: [Any] = []
    weak var parent: XMLNode?

    init(name: String, attributes: [String: String] = [:]) { self.name = name; self.attributes = attributes }

    /// Local name without namespace prefix.
    var local: String { name.split(separator: ":").last.map(String.init) ?? name }

    func all(_ local: String) -> [XMLNode] {
        var out: [XMLNode] = []
        for c in children {
            if c.local == local { out.append(c) }
            out += c.all(local)
        }
        return out
    }
    func child(_ local: String) -> XMLNode? { children.first { $0.local == local } }
    func children(_ local: String) -> [XMLNode] { children.filter { $0.local == local } }
    func first(_ local: String) -> XMLNode? { all(local).first }
    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// All text below this node.
    var deepText: String {
        let parts = ordered.map { item -> String in
            if let s = item as? String { return s }
            return (item as? XMLNode)?.deepText ?? ""
        }
        return parts.joined().replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parse(_ string: String) -> XMLNode? {
        guard let data = string.data(using: .utf8) else { return nil }
        let delegate = Builder()
        let p = XMLParser(data: data)
        p.delegate = delegate
        p.shouldProcessNamespaces = false
        _ = p.parse()
        return delegate.root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLNode?
        var stack: [XMLNode] = []
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            let n = XMLNode(name: name, attributes: attributes)
            n.parent = stack.last
            stack.last?.children.append(n)
            stack.last?.ordered.append(n)
            if root == nil { root = n }
            stack.append(n)
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { stack.removeLast() }
        func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.text += string; stack.last?.ordered.append(string) }
        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            let s = String(decoding: data, as: UTF8.self)
            stack.last?.text += s; stack.last?.ordered.append(s)
        }
    }
}

enum XMLFormats {
    static let info = TypeInfo.shared

    static func pubmed(_ text: String) -> [BibEntry] {
        guard let root = XMLNode.parse(text) else { return [] }
        return root.all("PubmedArticle").map { art in
            var b = EntryBuilder(type: "article")
            let article = art.first("Article")
            if let t = article?.first("ArticleTitle")?.deepText { b.add("title", t.hasSuffix(".") ? String(t.dropLast()) : t) }
            for a in article?.first("AuthorList")?.children("Author") ?? [] {
                if let last = a.child("LastName")?.trimmed {
                    let first = a.child("ForeName")?.trimmed ?? a.child("Initials")?.trimmed ?? ""
                    b.add("author", first.isEmpty ? last : "\(last), \(first)")
                } else if let c = a.child("CollectiveName")?.trimmed { b.add("author", "{\(c)}") }
            }
            if let j = article?.first("Journal") {
                b.add("journal", j.child("Title")?.trimmed ?? "")
                b.add("issn", j.child("ISSN")?.trimmed ?? "")
                if let ji = j.child("JournalIssue") {
                    b.add("volume", ji.child("Volume")?.trimmed ?? "")
                    b.add("number", ji.child("Issue")?.trimmed ?? "")
                    if let pd = ji.child("PubDate") {
                        b.add("year", pd.child("Year")?.trimmed ?? splitDate(pd.child("MedlineDate")?.trimmed ?? "").year ?? "")
                        if let m = pd.child("Month")?.trimmed { b.add("__month", splitDate("x " + m).month ?? "") }
                    }
                }
                b.add("journal-abbrev", j.child("ISOAbbreviation")?.trimmed ?? "")
            }
            if let pg = article?.first("MedlinePgn")?.trimmed { b.add("pages", pg.replacingOccurrences(of: "-", with: "--")) }
            let abstract = article?.first("Abstract")?.children("AbstractText").map { t -> String in
                if let l = t.attributes["Label"] { return "\(l): \(t.deepText)" }
                return t.deepText
            }.joined(separator: "\n\n")
            b.add("abstract", abstract ?? "")
            for id in art.all("ArticleId") {
                switch id.attributes["IdType"] {
                case "doi": b.setIfMissing("doi", id.trimmed)
                case "pubmed": b.setIfMissing("pmid", id.trimmed)
                case "pmc": b.setIfMissing("pmcid", id.trimmed)
                default: break
                }
            }
            if let pmid = art.first("PMID")?.trimmed { b.setIfMissing("pmid", pmid); b.add("url", "https://pubmed.ncbi.nlm.nih.gov/\(pmid)/") }
            for k in art.all("Keyword") { b.add("keywords", k.deepText) }
            for m in art.all("DescriptorName") { b.add("keywords", m.deepText) }
            return TaggedParsers.finish(b)
        }
    }

    static func mods(_ text: String) -> [BibEntry] {
        guard let root = XMLNode.parse(text) else { return [] }
        let records = root.local == "mods" ? [root] : root.all("mods")
        return records.map { m in
            let genres = m.children("genre").map(\.trimmed) + (m.child("relatedItem")?.children("genre").map(\.trimmed) ?? [])
            let type = genres.lazy.compactMap { info.lookup("BibTeXTypesForMODSGenres", key: $0) }.first
                ?? (m.child("relatedItem")?.attributes["type"] == "host" ? "article" : "book")
            var b = EntryBuilder(type: type)
            if let ti = m.child("titleInfo") {
                var t = ti.child("title")?.trimmed ?? ""
                if let st = ti.child("subTitle")?.trimmed { t += ": " + st }
                b.add("title", t)
            }
            func addNames(_ node: XMLNode, defaultRole: String) {
                for n in node.children("name") {
                    let family = n.children("namePart").first { $0.attributes["type"] == "family" }?.trimmed
                    let given = n.children("namePart").filter { $0.attributes["type"] == "given" }.map(\.trimmed).joined(separator: " ")
                    let plain = n.children("namePart").first { $0.attributes["type"] == nil }?.trimmed
                    let name = family.map { given.isEmpty ? $0 : "\($0), \(given)" } ?? plain ?? ""
                    let role = n.first("roleTerm")?.trimmed.lowercased() ?? defaultRole
                    b.add(role.hasPrefix("ed") ? "editor" : "author", name)
                }
            }
            addNames(m, defaultRole: "author")
            if let oi = m.child("originInfo") ?? m.child("relatedItem")?.child("originInfo") {
                let date = oi.child("dateIssued")?.trimmed ?? oi.child("copyrightDate")?.trimmed ?? ""
                let (y, mo) = splitDate(date)
                b.add("year", y ?? ""); if let mo { b.add("__month", mo) }
                b.add("publisher", oi.child("publisher")?.trimmed ?? "")
                b.add("address", oi.first("placeTerm")?.trimmed ?? "")
                b.add("edition", oi.child("edition")?.trimmed ?? "")
            }
            if let host = m.children("relatedItem").first(where: { $0.attributes["type"] == "host" }) {
                let hostTitle = host.first("title")?.trimmed ?? ""
                b.add(type == "article" ? "journal" : "booktitle", hostTitle)
                addNames(host, defaultRole: "editor")
                if let part = host.child("part") ?? m.child("part") {
                    for d in part.children("detail") {
                        let v = d.child("number")?.trimmed ?? ""
                        switch d.attributes["type"] {
                        case "volume": b.add("volume", v)
                        case "issue", "number": b.add("number", v)
                        case "chapter": b.add("chapter", v)
                        default: break
                        }
                    }
                    if let ext = part.child("extent") {
                        let s = ext.child("start")?.trimmed, e = ext.child("end")?.trimmed
                        if let s { b.add("pages", e.map { "\(s)--\($0)" } ?? s) }
                    }
                    if let d = part.child("date")?.trimmed { b.setIfMissing("year", splitDate(d).year) }
                }
            }
            for id in m.children("identifier") {
                let t = id.attributes["type"]?.lowercased() ?? ""
                if ["doi", "isbn", "issn"].contains(t) { b.add(t, id.trimmed) }
                if t == "uri" { b.add("url", id.trimmed) }
            }
            if let u = m.first("url")?.trimmed { b.setIfMissing("url", u) }
            b.add("abstract", m.child("abstract")?.deepText ?? "")
            b.add("note", m.children("note").map(\.deepText).joined(separator: "\n"))
            for s in m.children("subject") { for t in s.children("topic") { b.add("keywords", t.trimmed) } }
            return TaggedParsers.finish(b)
        }
    }

    static func dublinCore(_ text: String) -> [BibEntry] {
        guard let root = XMLNode.parse(text) else { return [] }
        let records: [XMLNode] = {
            let r = root.all("dc")
            return r.isEmpty ? [root] : r
        }()
        return records.map { r in
            let dcType = r.children("type").map(\.trimmed).first ?? "Other"
            var b = EntryBuilder(type: info.lookup("BibTeXTypesForDublinCoreTypes", key: dcType) ?? "misc")
            for c in r.children {
                let v = c.deepText
                switch c.local {
                case "identifier":
                    if let doi = ReferenceIdentifier.detectAll(in: v).first, case .doi(let d) = doi { b.setIfMissing("doi", d) }
                    else if v.hasPrefix("http") { b.setIfMissing("url", v) }
                case "date":
                    let (y, m) = splitDate(v); b.setIfMissing("year", y); if let m { b.setIfMissing("__month", m) }
                case "type": continue
                default:
                    if let f = info.lookup("BibTeXFieldNamesForDublinCoreTerms", key: "DC." + c.local) { b.add(f, v) }
                }
            }
            return TaggedParsers.finish(b)
        }
    }

    static func marc(_ text: String) -> [BibEntry] {
        guard let root = XMLNode.parse(text) else { return [] }
        let table = info.typedTables["BibTeXFieldNamesForMARCTags"] ?? [:]
        let records = root.local == "record" ? [root] : root.all("record")
        return records.map { rec in
            // Leader position 7: 'a'/'b' part of serial → article, 'm' monograph → book.
            let leader = rec.child("leader")?.trimmed ?? ""
            let biblevel = leader.count > 7 ? leader[leader.index(leader.startIndex, offsetBy: 7)] : "m"
            var b = EntryBuilder(type: biblevel == "a" || biblevel == "b" ? "article" : "book")
            for df in rec.children("datafield") {
                guard let tag = df.attributes["tag"], let map = table[tag] else { continue }
                var collected: [String: String] = [:]
                for sf in df.children("subfield") {
                    guard let code = sf.attributes["code"], let field = map[code] else { continue }
                    var v = sf.trimmed
                    // Strip ISBD punctuation MARC puts at the end of subfields.
                    while let last = v.last, " /:;,.".contains(last) { v.removeLast() }
                    collected[field, default: ""] += collected[field] == nil ? v : ": " + v
                }
                for (f, v) in collected {
                    if f == "Year" || f == "Date" { b.setIfMissing("year", splitDate(v).year) } else { b.add(f, v) }
                }
            }
            return TaggedParsers.finish(b)
        }
    }
}

// MARK: - CSL-JSON

public enum CSLJSON {
    static let typeMap: [String: String] = [
        "article-journal": "article", "article-magazine": "article", "article-newspaper": "article", "article": "article",
        "book": "book", "chapter": "incollection", "paper-conference": "inproceedings", "thesis": "phdthesis",
        "report": "techreport", "webpage": "online", "manuscript": "unpublished", "dataset": "dataset", "software": "software",
        "patent": "patent", "entry-encyclopedia": "incollection", "post-weblog": "online",
    ]

    public static func parse(_ text: String) -> [BibEntry] {
        guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { return [] }
        let items: [[String: Any]] = (json as? [[String: Any]]) ?? ((json as? [String: Any]).map { [$0] } ?? [])
        return items.map { item in
            var b = EntryBuilder(type: typeMap[item["type"] as? String ?? ""] ?? "misc")
            func names(_ key: String) -> [String] {
                (item[key] as? [[String: Any]] ?? []).map { n in
                    if let lit = n["literal"] as? String { return "{\(lit)}" }
                    let fam = [n["non-dropping-particle"] as? String, n["family"] as? String].compactMap { $0 }.joined(separator: " ")
                    let given = n["given"] as? String ?? ""
                    return given.isEmpty ? fam : "\(fam), \(given)"
                }
            }
            names("author").forEach { b.add("author", $0) }
            names("editor").forEach { b.add("editor", $0) }
            let map: [String: String] = ["title": "title", "volume": "volume", "issue": "number", "page": "pages", "publisher": "publisher",
                                         "publisher-place": "address", "DOI": "doi", "URL": "url", "ISBN": "isbn", "ISSN": "issn",
                                         "abstract": "abstract", "note": "note", "edition": "edition", "collection-title": "series", "language": "language"]
            for (k, f) in map {
                if let v = item[k] as? String { b.add(f, f == "pages" ? v.replacingOccurrences(of: #"(\d)\s*[-–]\s*(\d)"#, with: "$1--$2", options: .regularExpression) : v) }
                else if let v = item[k] as? Int { b.add(f, String(v)) }
            }
            if let ct = item["container-title"] as? String { b.add(b.type == "article" ? "journal" : "booktitle", ct) }
            if let kw = item["keyword"] as? String { for k in kw.split(separator: ",") { b.add("keywords", String(k)) } }
            if let issued = item["issued"] as? [String: Any], let dp = (issued["date-parts"] as? [[Any]])?.first {
                if let y = dp.first { b.add("year", "\(y)") }
                if dp.count > 1, let m = Int("\(dp[1])"), (1...12).contains(m) {
                    b.add("__month", ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"][m - 1])
                }
            }
            var e = TaggedParsers.finish(b)
            if let id = item["citation-key"] as? String ?? item["id"] as? String, !id.isEmpty, !id.contains(" ") { e.citeKey = id }
            return e
        }
    }
}

// MARK: - Web pages (Highwire/Dublin Core meta tags, COinS)

public enum WebPageMetadata {
    /// Reads citation metadata publishers embed in article pages: `citation_*`
    /// (Google Scholar/Highwire), `dc.*` / `DC.*`, `prism.*`, and COinS spans.
    /// This covers the sites BibDesk had individual parsers for (ACM, IEEE,
    /// Springer, ScienceDirect, JSTOR, SIAM, arXiv, …).
    public static func entries(fromHTML html: String, url: URL?) -> [BibEntry] {
        var meta: [(String, String)] = []
        let metaRe = try! NSRegularExpression(pattern: #"<meta\s+[^>]*>"#, options: [.caseInsensitive])
        let attrRe = try! NSRegularExpression(pattern: #"(name|property|content)\s*=\s*("([^"]*)"|'([^']*)')"#, options: [.caseInsensitive])
        let ns = html as NSString
        for m in metaRe.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: m.range)
            var name: String?, content: String?
            for a in attrRe.matches(in: tag, range: NSRange(location: 0, length: (tag as NSString).length)) {
                let key = (tag as NSString).substring(with: a.range(at: 1)).lowercased()
                let r = a.range(at: 3).location != NSNotFound ? a.range(at: 3) : a.range(at: 4)
                let v = (tag as NSString).substring(with: r)
                if key == "content" { content = v } else { name = v }
            }
            if let name, let content, !content.isEmpty { meta.append((name.lowercased(), decodeEntities(content))) }
        }
        func values(_ keys: String...) -> [String] { meta.filter { keys.contains($0.0) }.map(\.1) }
        func value(_ keys: String...) -> String? { meta.first { keys.contains($0.0) }?.1 }

        if value("citation_title", "dc.title", "prism.title") != nil {
            let isConf = value("citation_conference_title", "citation_conference") != nil
            let isBook = value("citation_book_title", "citation_inbook_title") != nil
            let type = isConf ? "inproceedings" : isBook ? "incollection" : value("citation_journal_title") != nil ? "article"
                : value("citation_dissertation_institution") != nil ? "phdthesis" : value("citation_technical_report_institution") != nil ? "techreport" : "misc"
            var b = EntryBuilder(type: type)
            b.add("title", value("citation_title", "dc.title", "prism.title") ?? "")
            var authors = values("citation_author")
            if authors.isEmpty { authors = values("dc.creator", "dc.contributor") }
            for a in authors { b.add("author", a) }
            b.add("journal", value("citation_journal_title", "prism.publicationname") ?? "")
            b.add("booktitle", value("citation_conference_title", "citation_book_title", "citation_inbook_title") ?? "")
            b.add("volume", value("citation_volume", "prism.volume") ?? "")
            b.add("number", value("citation_issue", "prism.number") ?? "")
            if let fp = value("citation_firstpage", "prism.startingpage") {
                b.add("pages", value("citation_lastpage", "prism.endingpage").map { "\(fp)--\($0)" } ?? fp)
            }
            let date = value("citation_publication_date", "citation_date", "citation_online_date", "dc.date", "prism.publicationdate") ?? ""
            let (y, m) = splitDate(date)
            b.add("year", y ?? value("citation_year") ?? "")
            if let m { b.add("__month", m) }
            b.add("publisher", value("citation_publisher", "dc.publisher") ?? "")
            b.add("doi", (value("citation_doi", "dc.identifier", "prism.doi") ?? "").replacingOccurrences(of: #"^(doi:|https?://(dx\.)?doi\.org/)"#, with: "", options: [.regularExpression, .caseInsensitive]))
            b.add("isbn", value("citation_isbn") ?? "")
            b.add("issn", value("citation_issn", "prism.issn") ?? "")
            b.add("abstract", value("citation_abstract", "dc.description", "description") ?? "")
            b.add("school", value("citation_dissertation_institution") ?? "")
            b.add("institution", value("citation_technical_report_institution") ?? "")
            b.add("number", value("citation_technical_report_number") ?? "")
            for k in values("citation_keywords", "keywords", "dc.subject") { for kw in k.components(separatedBy: CharacterSet(charactersIn: ";,")) { b.add("keywords", kw) } }
            if let arxiv = value("citation_arxiv_id") { b.add("eprint", arxiv); b.add("archiveprefix", "arXiv") }
            b.add("url", value("citation_abstract_html_url", "citation_public_url", "og:url") ?? url?.absoluteString ?? "")
            if let pdf = value("citation_pdf_url") { b.add("bdsk-url-2", pdf) }
            if b.fields.first(where: { $0.0 == "doi" })?.1.hasPrefix("10.") == false { b.fields.removeAll { $0.0 == "doi" } }
            return [TaggedParsers.finish(b)]
        }

        // COinS: <span class="Z3988" title="ctx_ver=Z39.88-2004&rft.atitle=...">
        let coinsRe = try! NSRegularExpression(pattern: #"class\s*=\s*"Z3988"\s+title\s*=\s*"([^"]+)"|title\s*=\s*"([^"]+)"\s+class\s*=\s*"Z3988""#, options: [.caseInsensitive])
        var result: [BibEntry] = []
        for m in coinsRe.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let r = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
            if let e = coins(decodeEntities(ns.substring(with: r))) { result.append(e) }
        }
        return result
    }

    /// Parses an OpenURL ContextObject (COinS) key/value string.
    public static func coins(_ kev: String) -> BibEntry? {
        var pairs: [(String, String)] = []
        for item in kev.split(separator: "&") {
            let kv = item.split(separator: "=", maxSplits: 1).map { String($0).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String($0) }
            if kv.count == 2 { pairs.append((kv[0], kv[1])) }
        }
        func v(_ k: String) -> String? { pairs.first { $0.0 == k }?.1 }
        guard v("rft.atitle") ?? v("rft.title") ?? v("rft.btitle") != nil else { return nil }
        let genre = v("rft.genre") ?? ""
        let type = genre == "proceeding" || genre == "conference" ? "inproceedings" : genre == "book" ? "book" : genre == "bookitem" ? "incollection" : v("rft.jtitle") != nil ? "article" : "misc"
        var b = EntryBuilder(type: type)
        b.add("title", v("rft.atitle") ?? v("rft.btitle") ?? v("rft.title") ?? "")
        let aus = pairs.filter { $0.0 == "rft.au" }.map(\.1)
        if aus.isEmpty, let last = v("rft.aulast") { b.add("author", [last, v("rft.aufirst")].compactMap { $0 }.joined(separator: ", ")) }
        for a in aus { b.add("author", a) }
        b.add("journal", v("rft.jtitle") ?? "")
        if type != "article" { b.add("booktitle", v("rft.btitle") ?? "") }
        b.add("volume", v("rft.volume") ?? ""); b.add("number", v("rft.issue") ?? "")
        if let sp = v("rft.spage") { b.add("pages", v("rft.epage").map { "\(sp)--\($0)" } ?? sp) } else { b.add("pages", v("rft.pages") ?? "") }
        b.add("year", splitDate(v("rft.date") ?? "").year ?? "")
        b.add("publisher", v("rft.pub") ?? ""); b.add("isbn", v("rft.isbn") ?? ""); b.add("issn", v("rft.issn") ?? "")
        for id in pairs.filter({ $0.0 == "rft_id" }).map(\.1) {
            if id.hasPrefix("info:doi/") { b.add("doi", String(id.dropFirst(9))) } else if id.hasPrefix("http") { b.add("url", id) }
        }
        return TaggedParsers.finish(b)
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
        let named = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&nbsp;": " "]
        for (k, v) in named { out = out.replacingOccurrences(of: k, with: v) }
        let re = try! NSRegularExpression(pattern: #"&#(x?)([0-9A-Fa-f]+);"#)
        for m in re.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
            let ns = out as NSString
            let hex = ns.substring(with: m.range(at: 1)) == "x"
            if let code = UInt32(ns.substring(with: m.range(at: 2)), radix: hex ? 16 : 10), let scalar = UnicodeScalar(code) {
                out = ns.replacingCharacters(in: m.range, with: String(Character(scalar)))
            }
        }
        return out
    }
}
