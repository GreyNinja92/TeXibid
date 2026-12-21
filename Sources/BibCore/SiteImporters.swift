import Foundation

/// Site-specific web importers, like BibDesk's per-site parsers: for pages on
/// known sites, go straight to the site's exact source (its own BibTeX export,
/// its API, or the DOI its addresses carry) instead of reading the page.
public enum SiteImporters {
    /// Where a page's reference can be fetched from.
    public enum Source: Equatable, Sendable {
        case doi(String)
        case arXiv(String)
        case pubmed(String)
        /// An address that returns BibTeX (or another format BibStudio imports).
        case bibtex(URL)
        case openReview(String)
        case semanticScholar(String)
        /// A NASA ADS bibcode.
        case ads(String)
        /// A MathSciNet MR number (digits only).
        case mathSciNet(String)
        /// A title to look up in Crossref (pages that can't be read, like ResearchGate).
        case titleSearch(String)
    }

    public struct Site: Sendable {
        public let name: String
        let hosts: [String]
        /// From the address alone.
        let fromURL: @Sendable (URL) -> Source?
        /// From the page, when the address isn't enough.
        let fromHTML: (@Sendable (URL, String) -> Source?)?
    }

    // MARK: Rules

    static func host(_ url: URL) -> String { (url.host ?? "").lowercased().replacingOccurrences(of: "www.", with: "") }

    static func matches(_ url: URL, _ hosts: [String]) -> Bool {
        let h = host(url)
        return hosts.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    static func firstMatch(_ pattern: String, in s: String, group: Int = 1) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.range(at: group).location != NSNotFound else { return nil }
        return ns.substring(with: m.range(at: group))
    }

    static func query(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    /// A DOI written into the address (…/doi/10.1145/3442188.3445922, …/article/10.1007/…).
    static func doiInPath(_ url: URL) -> String? {
        let path = (url.path.removingPercentEncoding ?? url.path) + (url.query.map { "?" + $0 } ?? "")
        guard var d = firstMatch(#"(10\.\d{4,9}/[^?#&\s]+)"#, in: path) else { return nil }
        // Trailing view names and file extensions aren't part of the DOI.
        for suffix in [".pdf", "/pdf", "/full", "/abstract", "/abs", "/epdf", "/fulltext", ".full", ".abstract", "/references", "/figures", "/meta", "/html", ".html"] {
            while d.lowercased().hasSuffix(suffix) { d.removeLast(suffix.count) }
        }
        while let last = d.last, "/.,;".contains(last) { d.removeLast() }
        return d
    }

    public static let sites: [Site] = [
        Site(name: "arXiv", hosts: ["arxiv.org", "export.arxiv.org"], fromURL: { url in
            firstMatch(#"/(?:abs|pdf|html|format)/([a-z\-]+(?:\.[A-Z]{2})?/\d{7}|\d{4}\.\d{4,5})"#, in: url.path).map { .arXiv($0) }
        }, fromHTML: nil),
        Site(name: "DOI", hosts: ["doi.org", "dx.doi.org"], fromURL: { url in doiInPath(url).map { .doi($0) } }, fromHTML: nil),
        Site(name: "DBLP", hosts: ["dblp.org", "dblp.uni-trier.de", "dblp.dagstuhl.de"], fromURL: { url in
            guard let key = firstMatch(#"/rec/(.+?)(?:\.html|\.bib|\.xml)?$"#, in: url.path) else { return nil }
            return URL(string: "https://dblp.org/rec/\(key).bib").map { .bibtex($0) }
        }, fromHTML: nil),
        Site(name: "ACL Anthology", hosts: ["aclanthology.org", "aclweb.org"], fromURL: { url in
            guard let id = firstMatch(#"^/(?:anthology/)?([A-Za-z0-9.\-]+?)(?:\.pdf|\.bib)?/?$"#, in: url.path), id.contains(where: \.isNumber) else { return nil }
            return URL(string: "https://aclanthology.org/\(id).bib").map { .bibtex($0) }
        }, fromHTML: nil),
        Site(name: "OpenReview", hosts: ["openreview.net"], fromURL: { url in query(url, "id").map { .openReview($0) } }, fromHTML: nil),
        Site(name: "NeurIPS Proceedings", hosts: ["proceedings.neurips.cc", "papers.nips.cc"], fromURL: { url in
            // …/paper_files/paper/2017/hash/<hash>-Abstract.html → …/file/<hash>-Bibtex.bib
            let p = url.path
            guard p.contains("/hash/"), let r = p.range(of: #"-Abstract(-[A-Za-z]+)?\.html$"#, options: .regularExpression) else { return nil }
            let kind = String(p[r]).replacingOccurrences(of: "-Abstract", with: "").replacingOccurrences(of: ".html", with: "")
            let bib = p[..<r.lowerBound].replacingOccurrences(of: "/hash/", with: "/file/") + "-Bibtex\(kind).bib"
            var c = URLComponents(url: url, resolvingAgainstBaseURL: false); c?.path = bib; c?.query = nil
            return c?.url.map { .bibtex($0) }
        }, fromHTML: nil),
        Site(name: "PubMed", hosts: ["pubmed.ncbi.nlm.nih.gov", "ncbi.nlm.nih.gov"], fromURL: { url in
            (firstMatch(#"^/(\d{5,9})/?$"#, in: url.path) ?? firstMatch(#"/pubmed/(\d{5,9})"#, in: url.path)).map { .pubmed($0) }
        }, fromHTML: nil),
        Site(name: "Nature", hosts: ["nature.com"], fromURL: { url in
            firstMatch(#"/articles/([a-z0-9\-.]+?)(?:\.pdf)?$"#, in: url.path).map { .doi("10.1038/" + $0) }
        }, fromHTML: nil),
        Site(name: "JSTOR", hosts: ["jstor.org"], fromURL: { url in
            firstMatch(#"/stable/(?:pdf/)?(\d+)"#, in: url.path).map { .doi("10.2307/" + $0) }
        }, fromHTML: nil),
        Site(name: "HAL", hosts: ["hal.science", "hal.archives-ouvertes.fr", "hal.inria.fr"], fromURL: { url in
            guard let id = firstMatch(#"^/((?:hal|tel|inria|cea|halshs|hal-[a-z]+)-\d+(?:v\d+)?)"#, in: url.path) else { return nil }
            return URL(string: "https://\(url.host ?? "hal.science")/\(id)/bibtex").map { .bibtex($0) }
        }, fromHTML: nil),
        Site(name: "INSPIRE", hosts: ["inspirehep.net"], fromURL: { url in
            firstMatch(#"/literature/(\d+)"#, in: url.path).flatMap { URL(string: "https://inspirehep.net/api/literature/\($0)?format=bibtex") }.map { .bibtex($0) }
        }, fromHTML: nil),
        Site(name: "zbMATH", hosts: ["zbmath.org"], fromURL: { url in
            let an = query(url, "q").flatMap { firstMatch(#"an:\s*([0-9.]+)"#, in: $0) } ?? firstMatch(#"^/(\d{4}\.\d{5})"#, in: url.path)
            return an.flatMap { URL(string: "https://zbmath.org/bibtex/\($0).bib") }.map { .bibtex($0) }
        }, fromHTML: nil),
        Site(name: "Zenodo", hosts: ["zenodo.org"], fromURL: { url in
            firstMatch(#"/records?/(\d+)"#, in: url.path).map { .doi("10.5281/zenodo." + $0) }
        }, fromHTML: nil),
        Site(name: "SSRN", hosts: ["ssrn.com"], fromURL: { url in
            (query(url, "abstract_id") ?? query(url, "abstractid")).map { .doi("10.2139/ssrn." + $0) }
        }, fromHTML: nil),
        Site(name: "bioRxiv / medRxiv", hosts: ["biorxiv.org", "medrxiv.org"], fromURL: { url in
            firstMatch(#"/content/(10\.1101/[0-9.]+?)(?:v\d+)?(?:\.full|\.abstract|\.pdf|/|$)"#, in: url.path).map { .doi($0) }
        }, fromHTML: nil),
        Site(name: "Semantic Scholar", hosts: ["semanticscholar.org"], fromURL: { url in
            firstMatch(#"/paper/(?:[^/]+/)?([0-9a-f]{40})"#, in: url.path).map { .semanticScholar($0) }
        }, fromHTML: nil),
        Site(name: "Google Scholar", hosts: ["scholar.googleusercontent.com"], fromURL: { url in
            url.path.hasSuffix("scholar.bib") ? .bibtex(url) : nil
        }, fromHTML: nil),
        Site(name: "NASA ADS", hosts: ["ui.adsabs.harvard.edu", "adsabs.harvard.edu", "scixplorer.org"], fromURL: { url in
            let path = url.path.removingPercentEncoding ?? url.path
            return firstMatch(#"/abs/([0-9]{4}[A-Za-z&.0-9]{14}[A-Z.])"#, in: path).map { .ads($0) }
        }, fromHTML: nil),
        Site(name: "MathSciNet", hosts: ["mathscinet.ams.org", "ams.org"], fromURL: { url in
            guard let mr = query(url, "mr") ?? query(url, "MR") ?? firstMatch(#"/MR(\d+)"#, in: url.path) else { return nil }
            let digits = mr.uppercased().replacingOccurrences(of: "MR", with: "").filter(\.isNumber)
            return digits.isEmpty ? nil : .mathSciNet(String(Int(digits) ?? 0))
        }, fromHTML: nil),
        Site(name: "ResearchGate", hosts: ["researchgate.net"], fromURL: { url in
            // …/publication/317558625_Attention_Is_All_You_Need: the page refuses automated requests,
            // so its title (in the address) is looked up instead.
            guard let slug = firstMatch(#"/publication/\d+_([^/?#]+)"#, in: url.path) else { return nil }
            let title = (slug.removingPercentEncoding ?? slug).replacingOccurrences(of: "_", with: " ")
            return title.split(separator: " ").count >= 2 ? .titleSearch(title) : nil
        }, fromHTML: nil),
        Site(name: "IEEE Xplore", hosts: ["ieeexplore.ieee.org"], fromURL: { _ in nil }, fromHTML: { _, html in
            firstMatch(#""doi"\s*:\s*"(10\.[^"]+)""#, in: html).map { .doi($0) }
        }),
        Site(name: "ScienceDirect", hosts: ["sciencedirect.com"], fromURL: { _ in nil }, fromHTML: { _, html in
            (firstMatch(#""doi"\s*:\s*"(10\.[^"]+)""#, in: html) ?? firstMatch(#"doi\.org/(10\.\d{4,9}/[^"'<>\s]+)"#, in: html)).map { .doi($0) }
        }),
        // Publishers whose article addresses carry the DOI: ACM, Springer, Wiley, Taylor & Francis,
        // SIAM, Science, SAGE, ACS, IOP, APS, AIP, Frontiers, PNAS, Cell, Annual Reviews, Project Euclid…
        Site(name: "DOI in the address", hosts: [""], fromURL: { url in doiInPath(url).map { .doi($0) } }, fromHTML: nil),
    ]

    /// The site rule for a page, from its address, or from its HTML when given.
    public static func source(for url: URL, html: String? = nil) -> (site: String, source: Source)? {
        for s in sites where s.hosts == [""] || matches(url, s.hosts) {
            if let src = s.fromURL(url) { return (s.name, src) }
            if let html, let f = s.fromHTML, let src = f(url, html) { return (s.name, src) }
        }
        return nil
    }

    /// Links on a page to a BibTeX export ("BibTeX", "….bib", "format=bibtex").
    public static func bibTeXLinks(in html: String, base: URL) -> [URL] {
        guard let re = try? NSRegularExpression(pattern: #"<a\s[^>]*href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let ns = html as NSString
        var out: [URL] = []
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let href = WebPageMetadata.decodeEntities(ns.substring(with: m.range(at: 1)))
            let text = ns.substring(with: m.range(at: 2)).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            let h = href.lowercased()
            let looksLikeBib = h.hasSuffix(".bib") || h.contains("format=bibtex") || h.contains("/bibtex") || h.contains("bibtex=")
                || text.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("bibtex") == .orderedSame
            guard looksLikeBib, !h.hasPrefix("javascript:"), let u = URL(string: href, relativeTo: base)?.absoluteURL,
                  u.scheme?.hasPrefix("http") == true, !out.contains(u) else { continue }
            out.append(u)
        }
        return out
    }

    // MARK: Fetching

    /// Sources fetched with a plain GET, which the Web group can also fetch through
    /// the loaded page (with its cookies and subscriptions).
    public static func pageFetchURL(for source: Source) -> URL? {
        switch source {
        case .bibtex(let u): return u
        case .mathSciNet(let id): return URL(string: "https://mathscinet.ams.org/mathscinet/api/publications/format?formats=bib&ids=\(id)")
        default: return nil
        }
    }

    /// Entries from the text a `pageFetchURL` returned.
    public static func parse(_ source: Source, text: String) throws -> [BibEntry] {
        switch source {
        case .mathSciNet:
            guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]],
                  let bib = json.first?["bib"] as? String else {
                throw ImportError("MathSciNet didn’t return the record. It needs a subscription: open the page in the Web group from your institution’s network (or after signing in) and import it there.")
            }
            return ReferenceImporter.parse(bib)
        default:
            return ReferenceImporter.parse(text, baseURL: pageFetchURL(for: source))
        }
    }

    public static func fetch(_ source: Source, session: URLSession = BibNetwork.session, adsToken: String? = nil) async throws -> [BibEntry] {
        switch source {
        case .mathSciNet:
            return try parse(source, text: try await text(pageFetchURL(for: source)!, session: session))
        case .titleSearch(let title):
            guard let e = try await crossrefTitleMatch(title, session: session) else {
                throw ImportError("No publication titled “\(title)” was found in Crossref.")
            }
            return [e]
        case .ads(let bibcode):
            return try await fetchADS(bibcode, token: adsToken, session: session)
        case .doi(let d): return [try await ReferenceFetcher(session: session).fetch(.doi(d))]
        case .arXiv(let a): return [try await ReferenceFetcher(session: session).fetch(.arXiv(a))]
        case .pubmed(let pmid):
            let url = URL(string: "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi?db=pubmed&id=\(pmid)&rettype=medline&retmode=text")!
            return ReferenceImporter.parse(try await text(url, session: session), format: .medline)
        case .bibtex(let url):
            return ReferenceImporter.parse(try await text(url, session: session), baseURL: url)
        case .openReview(let id):
            for api in ["https://api2.openreview.net/notes?id=", "https://api.openreview.net/notes?id="] {
                guard let url = URL(string: api + (id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? id)),
                      let data = try? await data(url, session: session),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let note = (json["notes"] as? [[String: Any]])?.first,
                      let content = note["content"] as? [String: Any] else { continue }
                let bib = (content["_bibtex"] as? [String: Any])?["value"] as? String ?? content["_bibtex"] as? String
                if let bib, case let entries = ReferenceImporter.parse(bib), !entries.isEmpty { return entries }
            }
            throw ImportError("OpenReview has no BibTeX for this paper.")
        case .semanticScholar(let id):
            let url = URL(string: "https://api.semanticscholar.org/graph/v1/paper/\(id)?fields=externalIds")!
            let json = try JSONSerialization.jsonObject(with: try await data(url, session: session)) as? [String: Any]
            let ids = json?["externalIds"] as? [String: Any]
            if let doi = ids?["DOI"] as? String { return try await fetch(.doi(doi), session: session) }
            if let ax = ids?["ArXiv"] as? String { return try await fetch(.arXiv(ax), session: session) }
            throw ImportError("Semantic Scholar has no DOI or arXiv id for this paper.")
        }
    }

    static func data(_ url: URL, session: URLSession) async throws -> Data {
        let (d, resp) = try await session.data(for: BibNetwork.request(url))
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            throw ImportError("\(url.host ?? "The site") returned \(h.statusCode).")
        }
        return d
    }

    static func text(_ url: URL, session: URLSession) async throws -> String { try await BibNetwork.text(url, session: session) }

    // MARK: NASA ADS

    /// With an ADS API token, ADS's own BibTeX; without one, ADS's link gateway
    /// (which redirects a record to its DOI or arXiv page), then an arXiv id in the bibcode.
    static func fetchADS(_ bibcode: String, token: String?, session: URLSession) async throws -> [BibEntry] {
        if let token = token?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            var r = URLRequest(url: URL(string: "https://api.adsabs.harvard.edu/v1/export/bibtex")!)
            r.httpMethod = "POST"
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: ["bibcode": [bibcode]])
            let (d, resp) = try await session.data(for: r)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 { throw ImportError("NASA ADS didn’t accept the API token. Check it in Settings ▸ Search.") }
            if (200..<300).contains(status), let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let bib = json["export"] as? String, case let entries = ReferenceImporter.parse(bib), !entries.isEmpty {
                return entries
            }
        }
        for link in ["PUB_HTML", "EPRINT_HTML"] {
            guard let gateway = URL(string: "https://ui.adsabs.harvard.edu/link_gateway/\(bibcode.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? bibcode)/\(link)"),
                  let target = await redirectTarget(gateway, session: session) else { continue }
            if let s = source(for: target), s.site == "DOI" || s.site == "arXiv" || s.site == "DOI in the address",
               let found = try? await fetch(s.source, session: session), !found.isEmpty { return found }
        }
        if let ax = arXivID(fromBibcode: bibcode) { return try await fetch(.arXiv(ax), session: session) }
        throw ImportError("NASA ADS has no DOI or arXiv link for \(bibcode). Add an ADS API token in Settings ▸ Search to import it from ADS directly.")
    }

    /// 2017arXiv170603762V → 1706.03762; 2009arXiv0901.1234A → 0901.1234.
    static func arXivID(fromBibcode b: String) -> String? {
        guard let m = firstMatch(#"^\d{4}arXiv(\d{4}\.?\d{4,5})"#, in: b) else { return nil }
        let digits = m.replacingOccurrences(of: ".", with: "")
        return String(digits.prefix(4)) + "." + String(digits.dropFirst(4))
    }

    /// Where an address redirects to, without following it.
    static func redirectTarget(_ url: URL, session: URLSession) async -> URL? {
        final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
            var target: URL?
            func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse,
                            newRequest: URLRequest) async -> URLRequest? {
                target = newRequest.url
                return nil
            }
        }
        let d = NoRedirect()
        _ = try? await session.data(for: BibNetwork.request(url), delegate: d)
        return d.target
    }

    // MARK: Crossref title match

    /// The Crossref record whose title matches exactly (letters and digits, any case),
    /// and only if one work has that title, so a near miss never imports the wrong paper.
    public static func crossrefTitleMatch(_ title: String, session: URLSession = BibNetwork.session) async throws -> BibEntry? {
        let key = BibQuery.titleKey(title)
        guard key.count >= 12 else { return nil }
        var c = URLComponents(string: "https://api.crossref.org/works")!
        c.queryItems = [.init(name: "query.bibliographic", value: title), .init(name: "rows", value: "5")]
        let json = try JSONSerialization.jsonObject(with: try await data(c.url!, session: session)) as? [String: Any]
        let items = (json?["message"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
        let same = items.filter { BibQuery.titleKey(TeX.toUnicode((($0["title"] as? [String])?.first) ?? "")) == key }
        // Several different works with this exact title (e.g. "Deep Learning"): don't guess.
        guard Set(same.compactMap { ($0["DOI"] as? String)?.lowercased() }).count == 1 else { return nil }
        return same.first.map(SearchClient.entry(fromCrossref:))
    }

    /// Titles a page gives itself (og:title, citation title, <title>), and their parts
    /// around " | " or " - " (sites append their own name).
    static func pageTitles(_ html: String) -> [String] {
        var raw: [String] = []
        if let t = firstMatch(#"<meta[^>]+property\s*=\s*["']og:title["'][^>]+content\s*=\s*["']([^"']+)"#, in: html) { raw.append(t) }
        if let t = firstMatch(#"<title[^>]*>([^<]+)</title>"#, in: html) { raw.append(t) }
        var out: [String] = []
        for t in raw.map({ WebPageMetadata.decodeEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) }) {
            for c in [t] + t.components(separatedBy: " | ") + t.components(separatedBy: " - ") + t.components(separatedBy: " — ") {
                let c = c.trimmingCharacters(in: .whitespaces)
                if c.split(separator: " ").count >= 3, !out.contains(c) { out.append(c) }
            }
        }
        return out
    }

    /// Imports the reference on a web page: the site's own source first, then the
    /// page's citation metadata, then a BibTeX link on the page, then a DOI or
    /// arXiv id in it, and last an exact title match in Crossref. Pass `html` when
    /// the page is already loaded (web group).
    public static func entries(url: URL, html: String? = nil, session: URLSession = BibNetwork.session, adsToken: String? = nil) async throws -> [BibEntry] {
        if let s = source(for: url), let found = try? await fetch(s.source, session: session, adsToken: adsToken), !found.isEmpty { return found }

        var page = html ?? ""
        if html == nil {
            let text: String
            do { text = try await self.text(url, session: session) } catch {
                // A page that refuses us (ResearchGate, bot checks) may still name its title in the address.
                if case .titleSearch(let t)? = source(for: url)?.source, let e = try await crossrefTitleMatch(t, session: session) { return [e] }
                if error is BrowserCheckError { throw error }
                throw ImportError("\(url.host ?? "The site") didn’t let BibStudio read the page. Open it in the Web group and use Import from This Page.")
            }
            // A link straight to a .bib / .ris / … file.
            if let format = ReferenceFormat.detect(text), format != .html {
                return ReferenceImporter.parse(text, format: format, baseURL: url)
            }
            page = text
        }
        if let s = source(for: url, html: page), let found = try? await fetch(s.source, session: session, adsToken: adsToken), !found.isEmpty { return found }

        let meta = WebPageMetadata.entries(fromHTML: page, url: url)
        if !meta.isEmpty { return meta }

        for link in bibTeXLinks(in: page, base: url).prefix(3) {
            if let found = try? await fetch(.bibtex(link), session: session), !found.isEmpty { return found }
        }
        if let id = ReferenceIdentifier.detectAll(in: url.absoluteString + "\n" + page).first,
           let e = try? await ReferenceFetcher(session: session).fetch(id) {
            return [e]
        }
        for t in pageTitles(page).prefix(4) {
            if let e = try? await crossrefTitleMatch(t, session: session) { return [e] }
        }
        return []
    }
}
