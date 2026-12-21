import Foundation

/// A version like "0.2.0" or "v1.4", compared number by number.
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    public var components: [Int]
    /// Pre-release suffix ("beta.1"); a pre-release sorts before its release.
    public var prerelease: String?

    public init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespaces)
        if s.lowercased().hasPrefix("v") { s.removeFirst() }
        let parts = s.split(separator: "-", maxSplits: 1)
        guard let core = parts.first else { return nil }
        let nums = core.split(separator: ".").map { Int($0) }
        guard !nums.isEmpty, !nums.contains(nil) else { return nil }
        components = nums.compactMap { $0 }
        prerelease = parts.count > 1 ? String(parts[1]) : nil
    }

    public var description: String { components.map(String.init).joined(separator: ".") + (prerelease.map { "-" + $0 } ?? "") }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        let n = max(a.components.count, b.components.count)
        for i in 0..<n {
            let x = i < a.components.count ? a.components[i] : 0
            let y = i < b.components.count ? b.components[i] : 0
            if x != y { return x < y }
        }
        switch (a.prerelease, b.prerelease) {
        case (nil, nil), (nil, _?): return false
        case (_?, nil): return true
        case let (x?, y?): return x.compare(y, options: .numeric) == .orderedAscending
        }
    }

    public static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }
}

/// The newest release on GitHub.
public struct AppRelease: Sendable, Equatable {
    public var version: AppVersion
    public var tag: String
    public var name: String
    public var notes: String
    public var pageURL: URL
    /// The .zip to download, if the release has one.
    public var downloadURL: URL?
    public var published: Date?

    public static func == (a: AppRelease, b: AppRelease) -> Bool { a.tag == b.tag }
}

/// Looks up the latest release of a GitHub repository.
public struct UpdateChecker: Sendable {
    public static let repository = "GreyNinja92/BibStudio"
    public var repository: String
    public var session: URLSession

    public init(repository: String = UpdateChecker.repository, session: URLSession = .shared) {
        self.repository = repository
        self.session = session
    }

    public enum Failure: LocalizedError {
        case noReleases, badResponse(Int)
        public var errorDescription: String? {
            switch self {
            case .noReleases: return "No releases have been published yet."
            case .badResponse(let code): return code == 403 ? "GitHub is limiting requests right now. Try again later." : "GitHub answered with error \(code)."
            }
        }
    }

    /// The latest published (non-draft, non-prerelease) release.
    public func latest() async throws -> AppRelease {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("BibStudio", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 200
        if code == 404 { throw Failure.noReleases }
        guard code == 200 else { throw Failure.badResponse(code) }
        guard let release = Self.parse(data) else { throw Failure.noReleases }
        return release
    }

    /// Reads GitHub's release JSON.
    public static func parse(_ data: Data) -> AppRelease? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String, let version = AppVersion(tag),
              let page = (json["html_url"] as? String).flatMap(URL.init(string:)) else { return nil }
        let assets = json["assets"] as? [[String: Any]] ?? []
        let zip = assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".zip") == true }
        let date = (json["published_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        return AppRelease(version: version, tag: tag,
                          name: (json["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? tag,
                          notes: json["body"] as? String ?? "",
                          pageURL: page,
                          downloadURL: (zip?["browser_download_url"] as? String).flatMap(URL.init(string:)),
                          published: date)
    }
}
