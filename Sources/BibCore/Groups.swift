import Foundation

/// A named, hand-picked set of cite keys. Stored the same way BibDesk does, so
/// groups made here show up in BibDesk and vice versa.
public struct StaticGroup: Hashable, Sendable, Identifiable {
    public var name: String
    public var keys: [String]
    public var id: String { name }

    public init(name: String, keys: [String]) {
        self.name = name
        self.keys = keys
    }
}

public enum StaticGroupCodec {
    public static let commentPrefix = "BibDesk Static Groups{"

    public static func decode(commentBody body: String) -> [StaticGroup] {
        guard body.hasPrefix(commentPrefix) else { return [] }
        var xml = String(body.dropFirst(commentPrefix.count))
        if xml.hasSuffix("}") { xml.removeLast() }
        guard let data = xml.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let array = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [[String: Any]]
        else { return [] }
        return array.compactMap { dict in
            guard let name = dict["group name"] as? String else { return nil }
            let keys = (dict["keys"] as? String ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return StaticGroup(name: unescape(name), keys: keys)
        }
    }

    public static func encode(_ groups: [StaticGroup]) -> String? {
        guard !groups.isEmpty else { return nil }
        let array: [[String: String]] = groups.map { ["group name": escape($0.name), "keys": $0.keys.joined(separator: ",")] }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: array, format: .xml, options: 0),
              let xml = String(data: data, encoding: .utf8) else { return nil }
        return commentPrefix + "\n" + xml + "}"
    }

    // Matches BibDesk's -stringByEscapingGroupPlistEntities ('%' must come first).
    static let escapes: [(String, String)] = [("%", "%25"), ("{", "%7B"), ("}", "%7D"), ("<", "%3C"), (">", "%3E"), ("@", "%40")]

    static func escape(_ s: String) -> String {
        escapes.reduce(s) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    static func unescape(_ s: String) -> String {
        escapes.reversed().reduce(s) { $0.replacingOccurrences(of: $1.1, with: $1.0) }
    }
}

extension BibLibrary {
    public var staticGroups: [StaticGroup] {
        get { comment(withPrefix: StaticGroupCodec.commentPrefix).map(StaticGroupCodec.decode) ?? [] }
        set { setComment(withPrefix: StaticGroupCodec.commentPrefix, body: StaticGroupCodec.encode(newValue)) }
    }

    /// Updates group memberships when a cite key changes.
    public mutating func renameCiteKeyInGroups(from old: String, to new: String) {
        guard old != new else { return }
        var groups = staticGroups
        var changed = false
        for i in groups.indices {
            if let k = groups[i].keys.firstIndex(of: old) { groups[i].keys[k] = new; changed = true }
        }
        if changed { staticGroups = groups }
    }
}
