import Foundation

/// BibDesk's type and field-mapping tables (from its TypeInfo.plist), used for
/// entry-type field lists and for RIS / Refer / PubMed / MARC / Web of Science /
/// Dublin Core / MODS import and export.
public struct TypeInfo: Sendable {
    public let fieldsForTypes: [String: (required: [String], optional: [String])]
    public let tables: [String: [String: String]]
    /// Tables keyed first by BibTeX type (RIS tags differ per type; "misc" is the fallback).
    public let typedTables: [String: [String: [String: String]]]

    public static let shared: TypeInfo = TypeInfo.load()

    static func load() -> TypeInfo {
        guard let url = Bundle.module.url(forResource: "TypeInfo", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return TypeInfo(fieldsForTypes: [:], tables: [:], typedTables: [:])
        }
        var fft: [String: (required: [String], optional: [String])] = [:]
        if let f = root["FieldsForTypes"] as? [String: [String: [String]]] {
            for (type, d) in f { fft[type] = (d["required"] ?? [], d["optional"] ?? []) }
        }
        var tables: [String: [String: String]] = [:]
        var typed: [String: [String: [String: String]]] = [:]
        for (k, v) in root {
            if let flat = v as? [String: String] { tables[k] = flat }
            else if let nested = v as? [String: [String: String]] { typed[k] = nested }
        }
        return TypeInfo(fieldsForTypes: fft, tables: tables, typedTables: typed)
    }

    /// Looks up a type-dependent table entry, falling back to the "misc" table.
    public func lookup(_ table: String, type: String, key: String) -> String? {
        let t = typedTables[table]
        return t?[type.lowercased()]?[key] ?? t?["misc"]?[key]
    }

    public func lookup(_ table: String, key: String) -> String? { tables[table]?[key] }
}

/// Field roles, configurable like BibDesk's "Fields" preferences.
public struct FieldSettings: Sendable, Hashable, Codable {
    public var personFields: [String] = ["Author", "Editor"]
    public var localFileFields: [String] = ["Local-Url"]
    public var remoteURLFields: [String] = ["Url", "Doi", "Citeseerurl"]
    public var ratingFields: [String] = ["Rating"]
    public var booleanFields: [String] = ["Read"]
    public var triStateFields: [String] = []
    public var citationFields: [String] = ["Cites", "Cited-By"]
    /// Fields shown for every type in the editor.
    public var defaultFields: [String] = ["Keywords"]
    /// Characters splitting values for field groups (keywords etc.).
    public var groupSeparators: String = ",;:"

    public init() {}

    public static let standard = FieldSettings()

    public enum Kind: Sendable { case person, localFile, remoteURL, rating, boolean, triState, citation, color, text }

    public func kind(of field: String) -> Kind {
        let f = field.lowercased()
        func has(_ list: [String]) -> Bool { list.contains { $0.lowercased() == f } }
        if f == "bdsk-color" { return .color }
        if has(personFields) { return .person }
        if has(ratingFields) { return .rating }
        if has(booleanFields) { return .boolean }
        if has(triStateFields) { return .triState }
        if has(citationFields) { return .citation }
        if has(localFileFields) { return .localFile }
        if has(remoteURLFields) { return .remoteURL }
        return .text
    }
}

/// Tri-state values as BibDesk stores them.
public enum TriState: Int, Sendable, CaseIterable {
    case off = 0, on = 1, mixed = -1

    public init(fieldValue s: String?) {
        switch s?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "1", "yes", "y", "true", "t", "on": self = .on
        case "-1", "mixed", "m": self = .mixed
        default: self = .off
        }
    }

    public var fieldValue: String? {
        switch self {
        case .off: return nil
        case .on: return "1"
        case .mixed: return "-1"
        }
    }
}

extension BibEntry {
    public func bool(_ field: String) -> Bool { TriState(fieldValue: string(field)) == .on }
    public func rating(_ field: String = "Rating") -> Int { min(5, max(0, Int(string(field) ?? "") ?? 0)) }
}
