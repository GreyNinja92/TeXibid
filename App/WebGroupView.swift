import SwiftUI
import WebKit
import BibCore

/// BibDesk's web group, on SwiftUI's native WebView: browse a publisher or
/// search site and import the page's citation.
struct WebGroupView: View {
    let controller: DocumentController
    @State private var address = "https://scholar.archive.org"
    @State private var bookmarks = Preferences.webBookmarkList
    @State private var history = Preferences.webHistoryList
    @State private var page: WebPage = {
        var config = WebPage.Configuration()
        // Shared and kept between launches, so a site's browser check passed here
        // also covers BibStudio's own requests to that site (see WebSession).
        config.websiteDataStore = WebSession.dataStore
        return WebPage(configuration: config)
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { if let item = page.backForwardList.backList.last { page.load(item) } } label: { Image(systemName: "chevron.left") }
                    .disabled(page.backForwardList.backList.isEmpty)
                Button { if let item = page.backForwardList.forwardList.first { page.load(item) } } label: { Image(systemName: "chevron.right") }
                    .disabled(page.backForwardList.forwardList.isEmpty)
                Button { page.reload() } label: { Image(systemName: "arrow.clockwise") }
                TextField("Address or search", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { load() }
                Button { toggleBookmark() } label: { Image(systemName: isBookmarked ? "star.fill" : "star") }
                    .foregroundStyle(isBookmarked ? Color.yellow : Color.secondary)
                    .disabled(page.url == nil)
                    .help(isBookmarked ? "Remove Bookmark" : "Bookmark This Page")
                Menu {
                    if bookmarks.isEmpty { Text("No Bookmarks") }
                    ForEach(bookmarks) { b in Button(b.title) { open(b.url) } }
                    if !bookmarks.isEmpty {
                        Menu("Remove Bookmark") {
                            ForEach(bookmarks) { b in Button(b.title) { bookmarks.removeAll { $0.url == b.url }; Preferences.webBookmarkList = bookmarks } }
                        }
                    }
                    Divider()
                    Menu("History") {
                        if history.isEmpty { Text("No History") }
                        ForEach(history.prefix(30)) { h in Button(h.title) { open(h.url) } }
                        if !history.isEmpty {
                            Divider()
                            Button("Clear History") { history = []; Preferences.webHistoryList = [] }
                        }
                    }
                } label: { Image(systemName: "book") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Bookmarks and History")
                Button("Import from This Page") { Task { await importPage() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(page.isLoading || page.url == nil)
            }
            .buttonStyle(.borderless)
            .padding(8)
            .background(.bar)
            if page.isLoading { ProgressView(value: page.estimatedProgress).progressViewStyle(.linear) }
            WebView(page)
        }
        .onAppear {
            if let u = controller.session.pendingWebURL { controller.session.pendingWebURL = nil; open(u) }
            else if page.url == nil { load() }
        }
        .onChange(of: controller.session.pendingWebURL) { _, u in
            if let u { controller.session.pendingWebURL = nil; open(u) }
        }
        .onChange(of: page.url) { _, u in if let u { address = u.absoluteString } }
        .onChange(of: page.isLoading) { _, loading in
            // Record finished page loads, with the page's title.
            guard !loading, let u = page.url else { return }
            if WebSession.userAgent == nil {
                Task { if let ua = try? await page.callJavaScript("return navigator.userAgent") as? String { WebSession.userAgent = ua } }
            }
            Preferences.addToHistory(page.title, u)
            history = Preferences.webHistoryList
        }
    }

    var isBookmarked: Bool { page.url.map { u in bookmarks.contains { $0.url == u } } ?? false }

    func toggleBookmark() {
        guard let u = page.url else { return }
        if isBookmarked { bookmarks.removeAll { $0.url == u } }
        else { bookmarks.append(.init(title: page.title.isEmpty ? (u.host ?? u.absoluteString) : page.title, url: u)) }
        Preferences.webBookmarkList = bookmarks
    }

    func open(_ url: URL) {
        address = url.absoluteString
        page.load(URLRequest(url: url))
    }

    func load() {
        var s = address.trimmingCharacters(in: .whitespaces)
        if !s.contains("://") {
            s = s.contains(".") && !s.contains(" ") ? "https://" + s
                : "https://scholar.archive.org/search?q=" + (s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s)
        }
        if let u = URL(string: s) { page.load(URLRequest(url: u)) }
    }

    func importPage() async {
        guard let url = page.url else { return }
        let html = (try? await page.callJavaScript("return document.documentElement.outerHTML") as? String) ?? ""
        controller.session.busyMessage = "Importing from \(url.host ?? "the page")…"
        defer { controller.session.busyMessage = nil }
        var entries: [BibEntry] = []
        // A site's own BibTeX export on the same site is fetched by the page itself,
        // so it carries this browser's session (e.g. after DBLP's browser check).
        if let source = SiteImporters.source(for: url, html: html)?.source, let req = SiteImporters.pageFetchURL(for: source), req.host == url.host,
           let text = try? await page.callJavaScript("const r = await fetch(u, {credentials: 'include'}); return await r.text()", arguments: ["u": req.absoluteString]) as? String {
            entries = (try? SiteImporters.parse(source, text: text)) ?? []
        }
        if entries.isEmpty { entries = (try? await SiteImporters.entries(url: url, html: html, adsToken: Keychain.read(Keychain.ads))) ?? [] }
        if entries.isEmpty {
            controller.session.errorMessage = "No citation information found on this page."
        } else {
            let ids = controller.add(entries, select: false)
            controller.session.lastImportIDs = ids
            controller.session.infoMessage = "Imported \(entries.count) publication\(entries.count == 1 ? "" : "s") into the library (see Last Import)."
        }
    }
}

/// The Web group's browser session (cookies and user agent). When a site answers
/// BibStudio with its "are you a robot" check, requests to that site are retried
/// once with this session, so a check you passed in the Web group counts.
@MainActor
enum WebSession {
    static let dataStore = WKWebsiteDataStore.default()

    static var userAgent: String? {
        get { Preferences.defaults.string(forKey: "webUserAgent") }
        set { Preferences.defaults.set(newValue, forKey: "webUserAgent") }
    }

    static func browserSession(for host: String) async -> BibNetwork.BrowserSession? {
        guard let ua = userAgent, !host.isEmpty else { return nil }
        let cookies = await dataStore.httpCookieStore.allCookies().filter { c in
            let d = c.domain.hasPrefix(".") ? String(c.domain.dropFirst()) : c.domain
            return host == d || host.hasSuffix("." + d)
        }
        guard !cookies.isEmpty else { return nil }
        return (cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; "), ua)
    }
}
