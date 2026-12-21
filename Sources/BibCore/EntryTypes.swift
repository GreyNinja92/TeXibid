import Foundation

/// Standard BibTeX entry types with their required and optional fields.
public struct BibEntryType: Hashable, Sendable, Identifiable {
    public var name: String
    public var label: String
    public var required: [String]
    public var optional: [String]
    public var id: String { name }

    static let labels: [String: String] = [
        "article": "Article", "book": "Book", "booklet": "Booklet", "commented": "Commented",
        "conference": "Conference", "electronic": "Electronic", "glossdef": "Glossary Definition",
        "inbook": "In Book", "incollection": "Book Chapter", "inproceedings": "Conference Paper",
        "jurthesis": "Law Thesis", "manual": "Manual", "mastersthesis": "Master's Thesis", "misc": "Misc",
        "periodical": "Periodical", "phdthesis": "PhD Thesis", "proceedings": "Proceedings",
        "techreport": "Tech Report", "unpublished": "Unpublished", "url": "URL", "webpage": "Web Page",
        "online": "Online", "software": "Software", "dataset": "Dataset", "report": "Report", "thesis": "Thesis",
        "patent": "Patent",
    ]

    /// BibDesk's types (from TypeInfo.plist) plus common biblatex types.
    /// DOI/URL/note are offered for every type, as modern references nearly always have them.
    public static let all: [BibEntryType] = {
        var result: [BibEntryType] = []
        let info = TypeInfo.shared.fieldsForTypes
        var extras: [String: (required: [String], optional: [String])] = [
            "online": (["Title", "Url"], ["Author", "Year", "Urldate"]),
            "software": (["Title"], ["Author", "Year", "Version", "Publisher"]),
            "dataset": (["Title"], ["Author", "Year", "Version", "Publisher"]),
            "report": (["Author", "Title", "Institution", "Year"], ["Type", "Number", "Address", "Month"]),
            "thesis": (["Author", "Title", "School", "Year"], ["Type", "Address", "Month"]),
            "patent": (["Author", "Title", "Number", "Year"], ["Holder", "Type", "Address", "Month"]),
        ]
        for (k, v) in info { extras[k] = v }
        for (name, fields) in extras {
            let req = fields.required.map { $0.lowercased() }
            var opt = fields.optional.map { $0.lowercased() }.filter { !req.contains($0) }
            for extra in ["doi", "url", "note"] where !req.contains(extra) && !opt.contains(extra) { opt.append(extra) }
            result.append(BibEntryType(name: name, label: labels[name] ?? name.capitalized, required: req, optional: opt))
        }
        return result.sorted { $0.label < $1.label }
    }()

    public static func named(_ name: String) -> BibEntryType? {
        let n = name.lowercased()
        return all.first { $0.name == n }
    }

    public static func label(for name: String) -> String {
        named(name)?.label ?? name.prefix(1).uppercased() + name.dropFirst().lowercased()
    }
}

/// Fields that BibDesk manages and that the editor shows separately.
public enum BibSpecialFields {
    public static let dateAdded = "Date-Added"
    public static let dateModified = "Date-Modified"

    public static func isManaged(_ name: String) -> Bool {
        let n = name.lowercased()
        return n == "date-added" || n == "date-modified" || n.hasPrefix("bdsk-file-") || n.hasPrefix("bdsk-url-")
    }

    /// Fields edited as multi-line text.
    public static let multiline: Set<String> = ["abstract", "annote", "note", "comment", "review"]

    /// Fields that hold person names.
    public static let personFields: Set<String> = ["author", "editor", "translator", "bookauthor"]

    /// Common extra fields offered in the "Add Field" menu.
    public static let common: [String] = [
        "author", "title", "journal", "booktitle", "year", "month", "volume", "number", "pages",
        "publisher", "address", "editor", "edition", "series", "chapter", "school", "institution",
        "organization", "howpublished", "doi", "url", "isbn", "issn", "eprint", "archiveprefix",
        "primaryclass", "keywords", "abstract", "note", "annote", "language", "urldate",
    ]

    /// BibDesk's date format for Date-Added / Date-Modified.
    public static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss ZZZ"
        return f
    }()

    public static func dateString(_ date: Date) -> String { dateFormatter.string(from: date) }
    public static func date(from string: String) -> Date? { dateFormatter.date(from: string) }
}

extension BibEntry {
    public func title(macros: MacroResolver = .standard) -> String {
        string("title", macros: macros).map(TeX.toUnicode) ?? ""
    }

    public func year(macros: MacroResolver = .standard) -> String {
        if let y = string("year", macros: macros) { return TeX.toUnicode(y) }
        if let d = string("date", macros: macros) { return String(d.prefix(4)) }
        return ""
    }

    /// Journal, book title, publisher, school, etc. — whatever "where" applies.
    public func venue(macros: MacroResolver = .standard) -> String {
        for f in ["journal", "journaltitle", "booktitle", "publisher", "school", "institution", "organization", "howpublished", "archiveprefix"] {
            if let s = string(f, macros: macros) { return TeX.toUnicode(s) }
        }
        return ""
    }

    public var keywords: [String] {
        guard let k = string("keywords") else { return [] }
        let sep: Character = k.contains(";") ? ";" : ","
        return k.split(separator: sep).map { TeX.toUnicode($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
    }

    public var dateAdded: Date? { string(BibSpecialFields.dateAdded).flatMap(BibSpecialFields.date) }
    public var dateModified: Date? { string(BibSpecialFields.dateModified).flatMap(BibSpecialFields.date) }

    /// Fields to show in the editor: required, then optional, then any others present.
    public var orderedFieldNames: [String] {
        var names: [String] = []
        var seen = Set<String>()
        func add(_ n: String) { if seen.insert(n.lowercased()).inserted { names.append(n) } }
        if let t = BibEntryType.named(type) {
            t.required.forEach(add)
            t.optional.forEach(add)
        }
        for f in FieldSettings.standard.defaultFields { add(f.lowercased()) }
        for f in fields where !BibSpecialFields.isManaged(f.name) { add(f.name) }
        return names
    }

    /// A short human-readable reference, e.g. "Knuth (1984). Literate Programming. The Computer Journal."
    public func formattedReference(macros: MacroResolver = .standard) -> String {
        let people = people(macros: macros)
        var authors: String
        switch people.count {
        case 0: authors = ""
        case 1: authors = people[0].abbreviated
        case 2: authors = "\(people[0].abbreviated) and \(people[1].abbreviated)"
        default:
            if people.count > 6 || people.last?.isOthers == true {
                authors = "\(people[0].abbreviated) et al."
            } else {
                authors = people.dropLast().map(\.abbreviated).joined(separator: ", ") + ", and " + people.last!.abbreviated
            }
        }
        var parts: [String] = []
        let y = year(macros: macros)
        if !authors.isEmpty { parts.append(y.isEmpty ? authors : "\(authors) (\(y))") } else if !y.isEmpty { parts.append("(\(y))") }
        let t = title(macros: macros)
        if !t.isEmpty { parts.append(t) }
        var where_ = venue(macros: macros)
        if let v = string("volume", macros: macros) {
            where_ += where_.isEmpty ? "Vol. \(v)" : ", \(v)"
            if let n = string("number", macros: macros) { where_ += "(\(n))" }
        }
        if let p = string("pages", macros: macros) { where_ += (where_.isEmpty ? "pp. " : ", ") + TeX.toUnicode(p) }
        if !where_.isEmpty { parts.append(where_) }
        return parts.map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
    }
}
