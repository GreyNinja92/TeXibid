import Foundation

/// Remote catalogues for BibDesk-style search groups.
public struct SearchServerInfo: Hashable, Sendable, Codable, Identifiable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case entrez = "Entrez (PubMed)"
        case arxiv = "arXiv"
        case crossref = "Crossref"
        case dblp = "DBLP"
        case sru = "SRU (Z39.50 over HTTP)"
        case webOfScience = "Web of Science"
    }

    public var name: String
    public var kind: Kind
    /// Entrez database (pubmed, …), SRU base URL, or Web of Science database (WOS, WOK, MEDLINE…).
    public var database: String
    /// SRU record schema (marcxml, mods, dc).
    public var recordSchema: String

    public var id: String { name }

    public init(name: String, kind: Kind, database: String = "", recordSchema: String = "marcxml") {
        self.name = name; self.kind = kind; self.database = database; self.recordSchema = recordSchema
    }

    /// Defaults matching BibDesk's SearchGroupServers.plist where the service still exists,
    /// plus arXiv and Crossref.
    public static let defaults: [SearchServerInfo] = [
        .init(name: "PubMed", kind: .entrez, database: "pubmed"),
        .init(name: "arXiv", kind: .arxiv),
        .init(name: "Crossref", kind: .crossref),
        .init(name: "DBLP", kind: .dblp),
        .init(name: "Library of Congress", kind: .sru, database: "http://lx2.loc.gov:210/LCDB", recordSchema: "marcxml"),
        .init(name: "Web of Science", kind: .webOfScience, database: "WOS"),
    ]

    /// Whether searching needs the user's own API key (kept out of library files).
    public var needsAPIKey: Bool { kind == .webOfScience }
}

public struct SearchResults: Sendable {
    public var entries: [BibEntry]
    public var total: Int
}

public struct SearchClient: Sendable {
    public var session: URLSession
    /// Clarivate Web of Science Starter API key (Settings ▸ Search).
    public var webOfScienceKey: String?
    public init(session: URLSession = BibNetwork.session, webOfScienceKey: String? = nil) {
        self.session = session
        self.webOfScienceKey = webOfScienceKey
    }

    static let userAgent = "BibStudio/0.2 (macOS reference manager)"

    func get(_ url: URL) async throws -> String {
        try await BibNetwork.text(url, session: session)
    }

    public func search(_ server: SearchServerInfo, query: String, start: Int = 0, count: Int = 25) async throws -> SearchResults {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return SearchResults(entries: [], total: 0) }
        switch server.kind {
        case .entrez: return try await entrez(server.database.isEmpty ? "pubmed" : server.database, q, start, count)
        case .arxiv: return try await arxiv(q, start, count)
        case .crossref: return try await crossref(q, start, count)
        case .dblp: return try await dblp(q, start, count)
        case .sru: return try await sru(server, q, start, count)
        case .webOfScience: return try await webOfScience(server, q, start, count)
        }
    }

    // MARK: Web of Science (Clarivate Starter API)

    static let wosEndpoint = "https://api.clarivate.com/apis/wos-starter/v1/documents"

    /// Plain words search the topic (title, abstract, keywords); text with a
    /// field tag (TI=, AU=, PY=, DO=, TS=, SO=…) is passed through as written.
    static func webOfScienceQuery(_ q: String) -> String {
        if q.range(of: #"\b[A-Z]{2,4}\s*="#, options: .regularExpression) != nil { return q }
        return "TS=(\(q))"
    }

    func webOfScience(_ server: SearchServerInfo, _ q: String, _ start: Int, _ count: Int) async throws -> SearchResults {
        guard let key = webOfScienceKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            throw ImportError("Searching Web of Science needs your API key. Add it in Settings ▸ Search.")
        }
        let limit = min(max(count, 1), 50)
        var c = URLComponents(string: Self.wosEndpoint)!
        c.queryItems = [.init(name: "q", value: Self.webOfScienceQuery(q)),
                        .init(name: "db", value: server.database.isEmpty ? "WOS" : server.database),
                        .init(name: "limit", value: String(limit)),
                        .init(name: "page", value: String(start / limit + 1))]
        var request = BibNetwork.request(c.url!, accept: "application/json")
        request.setValue(key, forHTTPHeaderField: "X-ApiKey")
        let (data, resp) = try await session.data(for: request)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            throw ImportError(Self.webOfScienceError(status: h.statusCode, body: data))
        }
        return Self.webOfScienceResults(data)
    }

    static func webOfScienceError(status: Int, body: Data) -> String {
        let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        let detail = ((json?["error"] as? [String: Any])?["details"] as? String) ?? (json?["error_description"] as? String)
        switch status {
        case 401, 403: return "Web of Science didn’t accept the API key (\(status)). Check it in Settings ▸ Search."
        case 429: return "This API key has reached its Web of Science request limit (the free trial allows 50 a day). Try again later."
        case 400: return "Web of Science couldn’t read the search" + (detail.map { ": \($0)" } ?? ".") + " Use field tags such as TI=, AU=, PY=, or plain words."
        default: return "Web of Science returned \(status)" + (detail.map { ": \($0)" } ?? ".")
        }
    }

    static let monthAbbreviations = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// Converts a Starter API document list to entries, with BibDesk's Wok-Uid and
    /// Times-Cited fields.
    static func webOfScienceResults(_ data: Data) -> SearchResults {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let hits = json?["hits"] as? [[String: Any]] ?? []
        let total = (json?["metadata"] as? [String: Any])?["total"] as? Int ?? hits.count
        return SearchResults(entries: hits.map(entry(fromWebOfScience:)), total: total)
    }

    static func entry(fromWebOfScience hit: [String: Any]) -> BibEntry {
        let types = ((hit["types"] as? [String] ?? []) + (hit["sourceTypes"] as? [String] ?? [])).map { $0.lowercased() }
        let source = hit["source"] as? [String: Any] ?? [:]
        func has(_ t: String) -> Bool { types.contains { $0.contains(t) } }
        let type: String
        if has("proceedings") || has("meeting") { type = "inproceedings" }
        else if has("book chapter") || has("chapter") { type = "incollection" }
        else if has("book") { type = "book" }
        else if has("data") { type = "misc" }
        else if has("preprint") { type = "misc" }
        else if source["sourceTitle"] != nil { type = "article" }
        else { type = "misc" }

        var b = EntryBuilder(type: type)
        b.add("title", hit["title"] as? String ?? "")
        let names = hit["names"] as? [String: Any] ?? [:]
        for a in names["authors"] as? [[String: Any]] ?? [] { b.add("author", a["displayName"] as? String ?? a["wosStandard"] as? String ?? "") }
        for e in (names["bookEditors"] as? [[String: Any]] ?? []) + (names["editors"] as? [[String: Any]] ?? []) { b.add("editor", e["displayName"] as? String ?? "") }
        let container = sourceTitle(source["sourceTitle"] as? String ?? "")
        b.add(type == "article" ? "journal" : type == "book" ? "series" : "booktitle", container)
        if let y = source["publishYear"] as? Int { b.add("year", String(y)) } else { b.add("year", source["publishYear"] as? String ?? "") }
        if let m = (source["publishMonth"] as? String)?.prefix(3).lowercased(), monthAbbreviations.contains(String(m)) { b.add("__month", String(m)) }
        b.add("volume", source["volume"] as? String ?? "")
        b.add("number", source["issue"] as? String ?? "")
        if let pages = (source["pages"] as? [String: Any])?["range"] as? String { b.add("pages", pages.replacingOccurrences(of: "-", with: "--")) }
        b.add("eid", source["articleNumber"] as? String ?? "")
        let ids = hit["identifiers"] as? [String: Any] ?? [:]
        b.add("doi", ids["doi"] as? String ?? "")
        b.add("issn", ids["issn"] as? String ?? ids["eissn"] as? String ?? "")
        b.add("isbn", ids["isbn"] as? String ?? ids["eisbn"] as? String ?? "")
        b.add("pmid", ids["pmid"] as? String ?? "")
        for k in (hit["keywords"] as? [String: Any])?["authorKeywords"] as? [String] ?? [] { b.add("keywords", k) }
        b.add("wok-uid", hit["uid"] as? String ?? "")
        let cites = (hit["citations"] as? [[String: Any]] ?? []).first { ($0["db"] as? String ?? "").uppercased() == "WOS" } ?? (hit["citations"] as? [[String: Any]])?.first
        if let n = cites?["count"] as? Int { b.add("times-cited", String(n)) }
        b.add("url", (hit["links"] as? [String: Any])?["record"] as? String ?? "")
        return TaggedParsers.finish(b)
    }

    /// Web of Science writes source titles in capitals ("COMPUTER JOURNAL"); like
    /// BibDesk, show them in title case, keeping short words lowercase.
    static func sourceTitle(_ s: String) -> String {
        guard s == s.uppercased(), s.contains(where: \.isLetter) else { return s }
        let small: Set<String> = ["of", "and", "the", "in", "on", "for", "a", "an", "to", "at", "by", "with", "de", "la", "et"]
        return s.lowercased().split(separator: " ").enumerated().map { i, w in
            let word = String(w)
            if i > 0, small.contains(word) { return word }
            return word.split(separator: "-", omittingEmptySubsequences: false).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: "-")
        }.joined(separator: " ")
    }

    // NCBI E-utilities: esearch for ids, efetch MEDLINE records.
    func entrez(_ db: String, _ q: String, _ start: Int, _ count: Int) async throws -> SearchResults {
        var c = URLComponents(string: "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/esearch.fcgi")!
        c.queryItems = [.init(name: "db", value: db), .init(name: "term", value: q), .init(name: "retstart", value: String(start)),
                        .init(name: "retmax", value: String(count)), .init(name: "retmode", value: "json"), .init(name: "tool", value: "BibStudio")]
        let json = try JSONSerialization.jsonObject(with: Data(try await get(c.url!).utf8)) as? [String: Any]
        let r = json?["esearchresult"] as? [String: Any]
        let ids = r?["idlist"] as? [String] ?? []
        let total = Int(r?["count"] as? String ?? "") ?? ids.count
        guard !ids.isEmpty else { return SearchResults(entries: [], total: total) }
        var f = URLComponents(string: "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi")!
        f.queryItems = [.init(name: "db", value: db), .init(name: "id", value: ids.joined(separator: ",")),
                        .init(name: "rettype", value: "medline"), .init(name: "retmode", value: "text"), .init(name: "tool", value: "BibStudio")]
        return SearchResults(entries: TaggedParsers.medline(try await get(f.url!)), total: total)
    }

    // arXiv Atom API.
    func arxiv(_ q: String, _ start: Int, _ count: Int) async throws -> SearchResults {
        var c = URLComponents(string: "https://export.arxiv.org/api/query")!
        // Plain text: match the phrase in the title first, then anywhere. Field syntax (au:, ti:) passes through.
        let phrase = q.replacingOccurrences(of: "\"", with: "")
        let query = q.contains(":") ? q : "ti:\"\(phrase)\" OR all:\"\(phrase)\""
        c.queryItems = [.init(name: "search_query", value: query), .init(name: "start", value: String(start)),
                        .init(name: "max_results", value: String(count)), .init(name: "sortBy", value: "relevance")]
        let text = try await get(c.url!)
        guard let root = XMLNode.parse(text) else { return SearchResults(entries: [], total: 0) }
        let total = Int(root.first("totalResults")?.trimmed ?? "") ?? 0
        let entries = root.children("entry").map { e -> BibEntry in
            var b = EntryBuilder(type: "misc")
            b.add("title", (e.child("title")?.deepText ?? "").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression))
            for a in e.children("author") { b.add("author", a.child("name")?.trimmed ?? "") }
            let published = e.child("published")?.trimmed ?? ""
            let (y, m) = splitDate(published)
            b.add("year", y ?? ""); if let m { b.add("__month", m) }
            b.add("abstract", (e.child("summary")?.deepText ?? "").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression))
            let absURL = e.child("id")?.trimmed ?? ""
            let arxivID = absURL.components(separatedBy: "/abs/").last.map { $0.replacingOccurrences(of: #"v\d+$"#, with: "", options: .regularExpression) } ?? ""
            b.add("eprint", arxivID)
            b.add("archiveprefix", "arXiv")
            b.add("primaryclass", e.child("primary_category")?.attributes["term"] ?? "")
            b.add("doi", e.child("doi")?.trimmed ?? "")
            b.add("journal-ref", e.child("journal_ref")?.trimmed ?? "")
            b.add("url", "https://arxiv.org/abs/\(arxivID)")
            return TaggedParsers.finish(b)
        }
        return SearchResults(entries: entries, total: total)
    }

    // Crossref REST API, converted directly from JSON.
    func crossref(_ q: String, _ start: Int, _ count: Int) async throws -> SearchResults {
        var c = URLComponents(string: "https://api.crossref.org/works")!
        c.queryItems = [.init(name: "query.bibliographic", value: q), .init(name: "rows", value: String(count)), .init(name: "offset", value: String(start))]
        let json = try JSONSerialization.jsonObject(with: Data(try await get(c.url!).utf8)) as? [String: Any]
        let msg = json?["message"] as? [String: Any]
        let items = msg?["items"] as? [[String: Any]] ?? []
        return SearchResults(entries: items.map(Self.entry(fromCrossref:)), total: msg?["total-results"] as? Int ?? items.count)
    }

    static func entry(fromCrossref item: [String: Any]) -> BibEntry {
        let typeMap = ["journal-article": "article", "proceedings-article": "inproceedings", "book-chapter": "incollection", "book": "book",
                       "monograph": "book", "edited-book": "book", "report": "techreport", "dissertation": "phdthesis", "posted-content": "misc",
                       "dataset": "dataset", "proceedings": "proceedings", "reference-book": "book"]
        var b = EntryBuilder(type: typeMap[item["type"] as? String ?? ""] ?? "misc")
        b.add("title", (item["title"] as? [String])?.first ?? "")
        for a in item["author"] as? [[String: Any]] ?? [] {
            if let fam = a["family"] as? String { b.add("author", [fam, a["given"] as? String].compactMap { $0 }.joined(separator: ", ")) }
            else if let n = a["name"] as? String { b.add("author", "{\(n)}") }
        }
        for a in item["editor"] as? [[String: Any]] ?? [] {
            if let fam = a["family"] as? String { b.add("editor", [fam, a["given"] as? String].compactMap { $0 }.joined(separator: ", ")) }
        }
        let container = (item["container-title"] as? [String])?.first ?? ""
        b.add(b.type == "article" ? "journal" : "booktitle", container)
        b.add("volume", item["volume"] as? String ?? "")
        b.add("number", item["issue"] as? String ?? "")
        b.add("pages", (item["page"] as? String ?? "").replacingOccurrences(of: "-", with: "--"))
        b.add("publisher", item["publisher"] as? String ?? "")
        if let parts = ((item["issued"] as? [String: Any])?["date-parts"] as? [[Any]])?.first {
            if let y = parts.first { b.add("year", "\(y)") }
            if parts.count > 1, let m = Int("\(parts[1])"), (1...12).contains(m) {
                b.add("__month", ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"][m - 1])
            }
        }
        b.add("doi", item["DOI"] as? String ?? "")
        b.add("url", item["URL"] as? String ?? "")
        b.add("issn", (item["ISSN"] as? [String])?.first ?? "")
        b.add("isbn", (item["ISBN"] as? [String])?.first ?? "")
        if let abs = item["abstract"] as? String {
            b.add("abstract", abs.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return TaggedParsers.finish(b)
    }

    // DBLP search API (JSON).
    func dblp(_ q: String, _ start: Int, _ count: Int) async throws -> SearchResults {
        var c = URLComponents(string: "https://dblp.org/search/publ/api")!
        c.queryItems = [.init(name: "q", value: q), .init(name: "h", value: String(count)), .init(name: "f", value: String(start)), .init(name: "format", value: "json")]
        let json = try JSONSerialization.jsonObject(with: Data(try await get(c.url!).utf8)) as? [String: Any]
        let hits = ((json?["result"] as? [String: Any])?["hits"] as? [String: Any])
        let total = Int(hits?["@total"] as? String ?? "") ?? 0
        let list = hits?["hit"] as? [[String: Any]] ?? []
        let entries = list.compactMap { h -> BibEntry? in
            guard let info = h["info"] as? [String: Any] else { return nil }
            let type: String
            switch info["type"] as? String ?? "" {
            case "Journal Articles": type = "article"
            case "Conference and Workshop Papers": type = "inproceedings"
            case "Books and Theses": type = "book"
            case "Parts in Books or Collections": type = "incollection"
            case "Informal and Other Publications": type = "misc"
            default: type = "misc"
            }
            var b = EntryBuilder(type: type)
            b.add("title", (info["title"] as? String ?? "").replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression))
            let authors = (info["authors"] as? [String: Any])?["author"]
            let list = (authors as? [[String: Any]]) ?? ((authors as? [String: Any]).map { [$0] } ?? [])
            for a in list {
                // DBLP disambiguates homonyms with " 0001" suffixes.
                b.add("author", (a["text"] as? String ?? "").replacingOccurrences(of: #" \d{4}$"#, with: "", options: .regularExpression))
            }
            b.add(type == "article" ? "journal" : "booktitle", info["venue"] as? String ?? "")
            b.add("year", info["year"] as? String ?? "")
            b.add("volume", info["volume"] as? String ?? "")
            b.add("number", info["number"] as? String ?? "")
            b.add("pages", (info["pages"] as? String ?? "").replacingOccurrences(of: "-", with: "--"))
            b.add("doi", info["doi"] as? String ?? "")
            b.add("url", info["ee"] as? String ?? info["url"] as? String ?? "")
            b.add("biburl", (info["key"] as? String).map { "https://dblp.org/rec/\($0).bib" } ?? "")
            return TaggedParsers.finish(b)
        }
        return SearchResults(entries: entries, total: total)
    }

    // SRU 1.1/1.2 (most Z39.50 catalogues also speak SRU).
    func sru(_ server: SearchServerInfo, _ q: String, _ start: Int, _ count: Int) async throws -> SearchResults {
        guard var c = URLComponents(string: server.database) else { throw ImportError("Invalid SRU address") }
        // Plain words become a CQL keyword query.
        let cql = q.contains("=") || q.contains(" any ") ? q : "\"\(q)\""
        c.queryItems = (c.queryItems ?? []) + [.init(name: "operation", value: "searchRetrieve"), .init(name: "version", value: "1.1"),
                                                .init(name: "query", value: cql), .init(name: "startRecord", value: String(start + 1)),
                                                .init(name: "maximumRecords", value: String(count)), .init(name: "recordSchema", value: server.recordSchema)]
        let text = try await get(c.url!)
        guard let root = XMLNode.parse(text) else { return SearchResults(entries: [], total: 0) }
        let total = Int(root.first("numberOfRecords")?.trimmed ?? "") ?? 0
        var entries: [BibEntry] = []
        for rd in root.all("recordData") {
            guard let rec = rd.children.first else { continue }
            let xml = Self.serialize(rec)
            switch server.recordSchema.lowercased() {
            case "mods": entries += XMLFormats.mods(xml)
            case "dc": entries += XMLFormats.dublinCore(xml)
            default: entries += XMLFormats.marc(xml)
            }
        }
        return SearchResults(entries: entries, total: total)
    }

    static func serialize(_ n: XMLNode) -> String {
        let attrs = n.attributes.map { " \($0.key)=\"\(ReferenceExporter.xmlEscape($0.value))\"" }.joined()
        return "<\(n.name)\(attrs)>\(ReferenceExporter.xmlEscape(n.text.trimmingCharacters(in: .whitespacesAndNewlines)))\(n.children.map(serialize).joined())</\(n.name)>"
    }
}

// MARK: - URL and script groups

public enum ExternalSources {
    /// Loads references from a URL (http(s) or file) in any supported format.
    public static func load(url: URL, session: URLSession = BibNetwork.session) async throws -> [BibEntry] {
        let text: String
        if url.isFileURL {
            text = BibParser.decode(try Data(contentsOf: url))
        } else {
            let (data, resp) = try await session.data(for: BibNetwork.request(url))
            if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw ImportError("\(url.host ?? "Server") returned \(h.statusCode)") }
            text = BibParser.decode(data)
        }
        let entries = ReferenceImporter.parse(text, baseURL: url)
        if entries.isEmpty, ReferenceFormat.detect(text) == nil { throw ImportError("No references found at \(url.absoluteString)") }
        return entries
    }

    /// Runs a script (BibDesk "script group") and parses its standard output.
    public static func run(script: URL, arguments: [String]) async throws -> [BibEntry] {
        try await Task.detached {
            let p = Process()
            p.executableURL = script
            p.arguments = arguments
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            try p.run()
            // Read before waiting so large output can't fill the pipe and deadlock.
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let text = BibParser.decode(data)
            if p.terminationStatus != 0 && text.isEmpty {
                throw ImportError("Script failed (\(p.terminationStatus)): \(String(decoding: errData, as: UTF8.self).prefix(300))")
            }
            return ReferenceImporter.parse(text)
        }.value
    }
}
