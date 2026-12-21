import Foundation

/// BibDesk "external file group": references loaded from a URL (web or local file).
public struct URLGroup: Hashable, Sendable, Identifiable {
    public var name: String
    public var url: URL
    public var id: String { "url:" + name }
    public init(name: String, url: URL) { self.name = name; self.url = url }
}

/// BibDesk "script group": references produced by running a script.
public struct ScriptGroup: Hashable, Sendable, Identifiable {
    public var name: String
    public var scriptPath: String
    public var arguments: String
    /// BibDesk's script type: 0 shell script, 1 AppleScript.
    public var scriptType: Int
    public var id: String { "script:" + name }
    public init(name: String, scriptPath: String, arguments: String = "", scriptType: Int = 0) {
        self.name = name; self.scriptPath = scriptPath; self.arguments = arguments; self.scriptType = scriptType
    }

    /// Splits the argument string like a shell (quotes group words).
    public var argumentList: [String] {
        var args: [String] = [], cur = "", quote: Character? = nil
        for c in arguments {
            if let q = quote { if c == q { quote = nil } else { cur.append(c) } }
            else if c == "\"" || c == "'" { quote = c }
            else if c.isWhitespace { if !cur.isEmpty { args.append(cur); cur = "" } }
            else { cur.append(c) }
        }
        if !cur.isEmpty { args.append(cur) }
        return args
    }
}

/// A saved search on a remote catalogue.
public struct SearchGroup: Hashable, Sendable, Identifiable, Codable {
    public var name: String
    public var server: SearchServerInfo
    public var query: String
    public var id: String { "search:" + name }
    public init(name: String, server: SearchServerInfo, query: String) { self.name = name; self.server = server; self.query = query }
}

enum PlistCommentCodec {
    static func decode(_ library: BibLibrary, prefix: String) -> [[String: Any]] {
        guard let body = library.comment(withPrefix: prefix) else { return [] }
        var xml = String(body.dropFirst(prefix.count))
        if xml.hasSuffix("}") { xml.removeLast() }
        guard let data = xml.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let array = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [[String: Any]] else { return [] }
        return array
    }

    static func encode(_ array: [[String: Any]], prefix: String) -> String? {
        guard !array.isEmpty,
              let data = try? PropertyListSerialization.data(fromPropertyList: array, format: .xml, options: 0),
              let xml = String(data: data, encoding: .utf8) else { return nil }
        return prefix + "\n" + xml + "}"
    }
}

extension BibLibrary {
    static let urlGroupsPrefix = "BibDesk URL Groups{"
    static let scriptGroupsPrefix = "BibDesk Script Groups{"
    /// Search groups aren't stored in .bib files by BibDesk; BibStudio keeps them with the library.
    static let searchGroupsPrefix = "BibStudio Search Groups{"

    public var urlGroups: [URLGroup] {
        get {
            PlistCommentCodec.decode(self, prefix: Self.urlGroupsPrefix).compactMap { d in
                guard let n = d["group name"] as? String, let u = (d["URL"] as? String).flatMap(URL.init(string:)) else { return nil }
                return URLGroup(name: StaticGroupCodec.unescape(n), url: u)
            }
        }
        set {
            setComment(withPrefix: Self.urlGroupsPrefix, body: PlistCommentCodec.encode(
                newValue.map { ["group name": StaticGroupCodec.escape($0.name), "URL": $0.url.absoluteString] }, prefix: Self.urlGroupsPrefix))
        }
    }

    public var scriptGroups: [ScriptGroup] {
        get {
            PlistCommentCodec.decode(self, prefix: Self.scriptGroupsPrefix).compactMap { d in
                guard let n = d["group name"] as? String, let p = d["script path"] as? String else { return nil }
                return ScriptGroup(name: StaticGroupCodec.unescape(n), scriptPath: StaticGroupCodec.unescape(p),
                                   arguments: StaticGroupCodec.unescape(d["script arguments"] as? String ?? ""),
                                   scriptType: (d["script type"] as? Int) ?? Int(d["script type"] as? String ?? "") ?? 0)
            }
        }
        set {
            setComment(withPrefix: Self.scriptGroupsPrefix, body: PlistCommentCodec.encode(newValue.map {
                ["group name": StaticGroupCodec.escape($0.name), "script path": StaticGroupCodec.escape($0.scriptPath),
                 "script arguments": StaticGroupCodec.escape($0.arguments), "script type": $0.scriptType]
            }, prefix: Self.scriptGroupsPrefix))
        }
    }

    public var searchGroups: [SearchGroup] {
        get {
            PlistCommentCodec.decode(self, prefix: Self.searchGroupsPrefix).compactMap { d in
                guard let n = d["group name"] as? String, let q = d["query"] as? String,
                      let kind = SearchServerInfo.Kind(rawValue: d["kind"] as? String ?? "") else { return nil }
                let server = SearchServerInfo(name: d["server"] as? String ?? kind.rawValue, kind: kind,
                                              database: d["database"] as? String ?? "", recordSchema: d["schema"] as? String ?? "marcxml")
                return SearchGroup(name: StaticGroupCodec.unescape(n), server: server, query: StaticGroupCodec.unescape(q))
            }
        }
        set {
            setComment(withPrefix: Self.searchGroupsPrefix, body: PlistCommentCodec.encode(newValue.map {
                ["group name": StaticGroupCodec.escape($0.name), "query": StaticGroupCodec.escape($0.query), "kind": $0.server.kind.rawValue,
                 "server": $0.server.name, "database": $0.server.database, "schema": $0.server.recordSchema]
            }, prefix: Self.searchGroupsPrefix))
        }
    }
}
