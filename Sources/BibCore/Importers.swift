import Foundation
import Synchronization

/// An identifier recognised in pasted text.
public enum ReferenceIdentifier: Hashable, Sendable, CustomStringConvertible {
    case doi(String)
    case arXiv(String)

    public var description: String {
        switch self {
        case .doi(let d): return "DOI \(d)"
        case .arXiv(let a): return "arXiv:\(a)"
        }
    }

    /// Finds every DOI / arXiv id in the text, in order, without duplicates.
    public static func detectAll(in text: String) -> [ReferenceIdentifier] {
        var found: [(Range<String.Index>, ReferenceIdentifier)] = []
        let doiPattern = #"\b10\.\d{4,9}/[^\s"<>{}]+"#
        for m in text.ranges(of: doiPattern) {
            var d = String(text[m])
            while let last = d.last, ".,;)]".contains(last) { d.removeLast() }
            found.append((m, .doi(d)))
        }
        let arxivPatterns = [
            #"(?i)(?:arxiv[:\s/]*|arxiv\.org/(?:abs|pdf)/)?\b(\d{4}\.\d{4,5})(v\d+)?\b"#,
            #"(?i)(?:arxiv[:\s/]*|arxiv\.org/(?:abs|pdf)/)\b([a-z\-]+(?:\.[A-Z]{2})?/\d{7})(v\d+)?"#,
        ]
        for p in arxivPatterns {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            let ns = text as NSString
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let r = Range(m.range, in: text), let idR = Range(m.range(at: 1), in: text) else { continue }
                // Skip numbers that are part of a DOI.
                if found.contains(where: { $0.0.overlaps(r) }) { continue }
                found.append((r, .arXiv(String(text[idR]))))
            }
        }
        var seen = Set<ReferenceIdentifier>()
        return found.sorted { $0.0.lowerBound < $1.0.lowerBound }.map(\.1).filter { seen.insert($0).inserted }
    }
}

extension String {
    fileprivate func ranges(of pattern: String) -> [Range<String.Index>] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: self, range: NSRange(location: 0, length: (self as NSString).length)).compactMap { Range($0.range, in: self) }
    }
}

public struct ImportError: Error, LocalizedError, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// A search hit from Crossref.
public struct CrossrefHit: Identifiable, Hashable, Sendable {
    public var doi: String
    public var title: String
    public var authors: String
    public var year: String
    public var venue: String
    public var id: String { doi }
}

/// Fetches BibTeX for DOIs and arXiv ids, and searches Crossref.
public struct ReferenceFetcher: Sendable {
    public var session: URLSession

    public init(session: URLSession = BibNetwork.session) { self.session = session }

    private func get(_ url: URL, accept: String) async throws -> String {
        let req = BibNetwork.request(url, accept: accept)
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ImportError(http.statusCode == 404 ? "Not found (\(url.absoluteString))" : "Server returned \(http.statusCode) for \(url.absoluteString)")
        }
        return BibParser.decode(data)
    }

    public func fetch(_ id: ReferenceIdentifier) async throws -> BibEntry {
        let text: String
        switch id {
        case .doi(let doi):
            let path = doi.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? doi
            guard let url = URL(string: "https://doi.org/\(path)") else { throw ImportError("Invalid DOI \(doi)") }
            text = try await get(url, accept: "application/x-bibtex; charset=utf-8")
        case .arXiv(let ax):
            guard let url = URL(string: "https://arxiv.org/bibtex/\(ax)") else { throw ImportError("Invalid arXiv id \(ax)") }
            text = try await get(url, accept: "text/plain")
        }
        guard var entry = BibParser.parseEntries(text).entries.first else {
            throw ImportError("No BibTeX returned for \(id)")
        }
        Self.clean(&entry)
        return entry
    }

    /// Tidies up common quirks of DOI/arXiv BibTeX.
    static func clean(_ entry: inout BibEntry) {
        // Crossref uses an en dash in page ranges; BibTeX wants "--".
        if let pages = entry.string("pages", macros: .none), pages.contains("–") {
            entry.set("pages", string: pages.replacingOccurrences(of: "–", with: "--"))
        }
        // Normalise field-name case to lowercase (Crossref writes DOI=, ISSN=).
        for i in entry.fields.indices { entry.fields[i].name = entry.fields[i].name.lowercased() }
        // Prefer https doi.org links.
        if let url = entry.string("url", macros: .none), url.hasPrefix("http://dx.doi.org/") {
            entry.set("url", string: url.replacingOccurrences(of: "http://dx.doi.org/", with: "https://doi.org/"))
        }
        entry.type = entry.type.lowercased()
        // Crossref writes months like `month=Sept`; use BibTeX's standard macros (jan…dec).
        if let v = entry.value("month"), v.parts.count == 1 {
            let raw: String
            switch v.parts[0] { case .macro(let m), .literal(let m), .number(let m): raw = m }
            if let n = FormatParser.monthNumber(raw) {
                entry.set("month", BibValue(parts: [.macro(["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"][n - 1])]))
            }
        }
    }

    /// Free-text bibliographic search via Crossref.
    public func searchCrossref(_ query: String, rows: Int = 15) async throws -> [CrossrefHit] {
        var comps = URLComponents(string: "https://api.crossref.org/works")!
        comps.queryItems = [
            URLQueryItem(name: "query.bibliographic", value: query),
            URLQueryItem(name: "rows", value: String(rows)),
            URLQueryItem(name: "select", value: "DOI,title,author,issued,container-title,publisher"),
        ]
        let text = try await get(comps.url!, accept: "application/json")
        guard let json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let message = json["message"] as? [String: Any],
              let items = message["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let doi = item["DOI"] as? String else { return nil }
            let title = (item["title"] as? [String])?.first ?? "(untitled)"
            let authors = (item["author"] as? [[String: Any]] ?? []).compactMap { a -> String? in
                let family = a["family"] as? String ?? a["name"] as? String
                return family
            }
            var authorText = authors.prefix(3).joined(separator: ", ")
            if authors.count > 3 { authorText += " et al." }
            let parts = ((item["issued"] as? [String: Any])?["date-parts"] as? [[Any]])?.first
            let year = parts?.first.map { "\($0)" } ?? ""
            let venue = (item["container-title"] as? [String])?.first ?? item["publisher"] as? String ?? ""
            return CrossrefHit(doi: doi, title: title, authors: authorText, year: year, venue: venue)
        }
    }
}

/// The URLSession BibCore uses. Ephemeral (no cookies or caches persisted) and
/// with short connection timeouts, so a stalled HTTP/3 route can't hang lookups.
/// A site showed its "are you a robot" check, and there's no Web-group session that passed it.
public struct BrowserCheckError: LocalizedError, Sendable {
    public var host: String
    public init(host: String) { self.host = host }
    public var errorDescription: String? {
        "\(host) is asking for a browser check. Open \(host) in the Web group (Web in the sidebar) and let the check finish; then try again."
    }
}

public enum BibNetwork {
    public static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 120
        c.httpMaximumConnectionsPerHost = 4
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    /// Cookies and user agent of the browser session the user has for a host (the Web
    /// group), so a site's browser check the user passed there also covers BibStudio's
    /// own requests. Set by the app; nil when there's no such session.
    public typealias BrowserSession = (cookieHeader: String, userAgent: String)
    private static let providerStorage = Mutex<(@Sendable (String) async -> BrowserSession?)?>(nil)
    public static var browserSessionProvider: (@Sendable (String) async -> BrowserSession?)? {
        get { providerStorage.withLock { $0 } }
        set { providerStorage.withLock { $0 = newValue } }
    }

    /// A bot-check page (Anubis, Cloudflare) instead of the content.
    public static func isBrowserCheck(_ text: String) -> Bool {
        let head = text.prefix(4000)
        return head.contains("Making sure you&#39;re not a bot") || head.contains("Making sure you're not a bot")
            || head.contains("<title>Just a moment...</title>") || head.contains("cf-browser-verification")
    }

    /// GETs text; if the site answers with a browser check, retries once with the user's
    /// Web-group session for that host, else throws `BrowserCheckError`.
    public static func text(_ url: URL, accept: String? = nil, session: URLSession = BibNetwork.session) async throws -> String {
        func load(_ r: URLRequest) async throws -> String {
            let (data, resp) = try await session.data(for: r)
            let text = BibParser.decode(data)
            if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode), !isBrowserCheck(text) {
                throw ImportError("\(url.host ?? "The server") returned \(h.statusCode).")
            }
            return text
        }
        let text = try await load(request(url, accept: accept))
        guard isBrowserCheck(text) else { return text }
        let host = url.host ?? ""
        if let s = await browserSessionProvider?(host) {
            var r = request(url, accept: accept)
            r.setValue(s.cookieHeader, forHTTPHeaderField: "Cookie")
            r.setValue(s.userAgent, forHTTPHeaderField: "User-Agent")
            let retried = try await load(r)
            if !isBrowserCheck(retried) { return retried }
        }
        throw BrowserCheckError(host: host)
    }

    public static func request(_ url: URL, accept: String? = nil) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.assumesHTTP3Capable = false
        r.setValue("BibStudio/0.2 (macOS reference manager)", forHTTPHeaderField: "User-Agent")
        if let accept { r.setValue(accept, forHTTPHeaderField: "Accept") }
        return r
    }
}
