import Foundation
import AppKit
import SwiftUI
import BibCore

/// User defaults keys and helpers. Views use `@AppStorage` with these keys.
enum Preferences {
    // Cite keys
    static let citeKeyFormat = "citeKeyFormat"
    static let citeKeyLowercase = "citeKeyLowercase"
    static let generateKeysOnImport = "generateKeysOnImport"
    static let citeTemplate = "citeTemplate"
    static let citePrependTilde = "citePrependTilde"
    static let citeSeparate = "citeSeparate"
    static let autoGenerateKeys = "autoGenerateKeys"
    static let nameDisplay = "nameDisplay"
    static let downloadOnImport = "downloadOnImport"
    // Saving
    static let fieldNameCase = "fieldNameCase"
    static let trackDates = "trackDates"
    static let alignEquals = "alignEquals"
    static let convertToTeXOnSave = "convertToTeXOnSave"
    /// Write BibDesk's Bdsk-Url/Bdsk-File link fields for URLs, DOIs and local files.
    static let bibDeskLinks = "bibDeskLinks"
    // Crossref
    static let autoSortCrossrefs = "autoSortCrossrefs"
    static let duplicateBooktitle = "duplicateBooktitle"
    static let warnEditInherited = "warnEditInherited"
    // AutoFile
    static let papersFolder = "papersFolder"
    static let autoFileFormat = "autoFileFormat"
    static let autoFileLowercase = "autoFileLowercase"
    static let autoFileOnAttach = "autoFileOnAttach"
    // Fields
    static let fieldSettings = "fieldSettings"
    // TeX
    static let texStyle = "texStyle"
    static let texBinPath = "texBinPath"
    // Display
    static let tableColumns = "tableColumns"
    static let groupField = "groupField"
    static let groupSortByCount = "groupSortByCount"
    static let previewTemplate = "previewTemplate"
    // Search groups
    static let searchServers = "searchServers"
    // Groups: show publications in all (true) or any (false) of the selected groups.
    static let intersectGroups = "intersectGroups"
    // Global macros (BibDesk's BDSKGlobalMacroDefinitionsKey / BDSKGlobalMacroFilesKey)
    static let globalMacroDefinitions = "globalMacroDefinitions"
    static let globalMacroFiles = "globalMacroFiles"
    // Script hooks: event name → script path
    static let scriptHooks = "scriptHooks"
    // Saving (BibDesk "Save Annote and Abstract at End of Item", "Save normalized names", "Write template file")
    static let longFieldsLast = "longFieldsLast"
    static let normalizeNamesOnSave = "normalizeNamesOnSave"
    static let writeHeader = "writeHeader"
    static let headerTemplate = "headerTemplate"
    // Open Using Filter: recent shell commands
    static let filterCommands = "filterCommands"
    // Web group bookmarks and history; search group bookmarks; recent searches
    static let webBookmarks = "webBookmarks"
    static let webHistory = "webHistory"
    static let searchBookmarks = "searchBookmarks"
    static let recentSearches = "recentSearches"
    // Custom citations drawer (BibDesk "Custom CiteStrings")
    static let customCiteCommands = "customCiteCommands"
    // Character conversions added by the user: character → TeX
    static let charConversions = "charConversions"
    // Warnings
    static let warnRemoveFromGroup = "warnRemoveFromGroup"
    // Display
    static let tableFontSize = "tableFontSize"
    static let editorFontSize = "editorFontSize"
    /// Font families ("" = the system font), BibDesk's table and editor fonts.
    static let tableFontName = "tableFontName"
    static let editorFontName = "editorFontName"
    static let groupHighlights = "groupHighlights"
    static let pathDisplay = "pathDisplay"
    // Text encodings (BibDesk's BDSKDefaultStringEncodingKey)
    static let newEncoding = "newDocumentEncoding"
    static let fallbackEncoding = "openFallbackEncoding"

    static let defaultColumns = ["Cite Key", "Title", "Authors", "Year", "Venue", "Added"]

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            citeKeyFormat: CiteKeyGenerator.defaultFormat,
            citeKeyLowercase: false,
            generateKeysOnImport: true,
            fieldNameCase: BibWriterOptions.FieldNameCase.preserve.rawValue,
            trackDates: true,
            citeTemplate: "\\cite{%keys}",
            citePrependTilde: false,
            citeSeparate: false,
            autoGenerateKeys: true,
            nameDisplay: "abbreviated",
            downloadOnImport: false,
            alignEquals: true,
            convertToTeXOnSave: false,
            bibDeskLinks: true,
            autoSortCrossrefs: true,
            duplicateBooktitle: false,
            warnEditInherited: true,
            papersFolder: ("~/Documents/Papers" as NSString).expandingTildeInPath,
            autoFileFormat: "%a1/%Y%u0%e",
            autoFileLowercase: false,
            autoFileOnAttach: false,
            texStyle: "plain",
            texBinPath: "/Library/TeX/texbin",
            tableColumns: defaultColumns.joined(separator: "\n"),
            groupField: "Keywords",
            groupSortByCount: false,
            previewTemplate: "Default",
            intersectGroups: false,
            longFieldsLast: false,
            normalizeNamesOnSave: false,
            writeHeader: false,
            headerTemplate: "%% This BibTeX bibliography file was created using BibStudio.",
            customCiteCommands: ["citet", "citep", "citeauthor", "citeyear", "nocite"],
            warnRemoveFromGroup: true,
            tableFontSize: 13.0,
            editorFontSize: 13.0,
            groupHighlights: true,
            pathDisplay: "relative",
            newEncoding: Int(String.Encoding.utf8.rawValue),
            fallbackEncoding: Int(String.Encoding.windowsCP1252.rawValue),
        ])
        applyCharConversions()
        applyGlobalMacros()
    }

    static var defaults: UserDefaults { .standard }

    static var citeKeyGenerator: CiteKeyGenerator {
        CiteKeyGenerator(format: defaults.string(forKey: citeKeyFormat) ?? CiteKeyGenerator.defaultFormat,
                         lowercase: defaults.bool(forKey: citeKeyLowercase))
    }

    static var writerOptions: BibWriterOptions {
        var o = BibWriterOptions()
        o.fieldNameCase = BibWriterOptions.FieldNameCase(rawValue: defaults.string(forKey: fieldNameCase) ?? "") ?? .preserve
        o.alignEquals = defaults.bool(forKey: alignEquals)
        o.longFieldsLast = defaults.bool(forKey: longFieldsLast)
        o.normalizeNames = defaults.bool(forKey: normalizeNamesOnSave)
        if o.normalizeNames { o.personFields = Set(fields.personFields.map { $0.lowercased() }) }
        return o
    }

    /// Writer options for saving a whole file (adds BibDesk's template header).
    static func fileWriterOptions(encoding: String.Encoding = .utf8) -> BibWriterOptions {
        var o = writerOptions
        if defaults.bool(forKey: writeHeader) {
            o.header = BibWriter.header(template: defaults.string(forKey: headerTemplate) ?? "", user: NSFullUserName(), date: Date(),
                                        encodingName: TextEncodings.name(encoding))
        }
        return o
    }

    /// Encoding for new libraries.
    static var newDocumentEncoding: String.Encoding {
        String.Encoding(rawValue: UInt(max(0, defaults.integer(forKey: newEncoding)))).validOr(.utf8)
    }

    /// How to read a file that isn't UTF-8 and doesn't name its encoding.
    static var openFallbackEncoding: String.Encoding {
        String.Encoding(rawValue: UInt(max(0, defaults.integer(forKey: fallbackEncoding)))).validOr(.windowsCP1252)
    }

    // MARK: Fonts

    /// A font of the chosen family ("" = system) at a size.
    static func font(family: String, size: Double, monospaced: Bool = false) -> Font {
        if family.isEmpty { return .system(size: size, design: monospaced ? .monospaced : .default) }
        return .custom(family, fixedSize: size)
    }

    static var fontFamilies: [String] { NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") } }

    // MARK: Character conversions

    static var charConversionTable: [String: String] {
        get { defaults.dictionary(forKey: charConversions) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: charConversions); applyCharConversions() }
    }

    static func applyCharConversions() {
        var t: [Character: String] = [:]
        for (k, v) in charConversionTable where k.count == 1 && !v.isEmpty { t[k.first!] = v }
        guard t != TeXConverter.custom else { return }
        TeXConverter.custom = t
        NotificationCenter.default.post(name: .libraryDisplayChanged, object: nil)
    }

    // MARK: Bookmarks & history

    struct WebLink: Codable, Hashable, Identifiable {
        var title: String
        var url: URL
        var date = Date()
        var id: URL { url }
    }

    static func load<T: Decodable>(_ key: String, as: T.Type) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    static func store<T: Encodable>(_ value: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    static var webBookmarkList: [WebLink] {
        get { load(webBookmarks, as: [WebLink].self) ?? [] }
        set { store(newValue, webBookmarks) }
    }

    static var webHistoryList: [WebLink] {
        get { load(webHistory, as: [WebLink].self) ?? [] }
        set { store(Array(newValue.prefix(300)), webHistory) }
    }

    static func addToHistory(_ title: String, _ url: URL) {
        guard url.scheme?.hasPrefix("http") == true else { return }
        var h = webHistoryList.filter { $0.url != url }
        h.insert(WebLink(title: title.isEmpty ? (url.host ?? url.absoluteString) : title, url: url), at: 0)
        webHistoryList = h
    }

    static var searchBookmarkList: [SearchGroup] {
        get { load(searchBookmarks, as: [SearchGroup].self) ?? [] }
        set { store(newValue, searchBookmarks) }
    }

    static var recentSearchList: [String] {
        get { defaults.stringArray(forKey: recentSearches) ?? [] }
        set { defaults.set(Array(newValue.prefix(10)), forKey: recentSearches) }
    }

    static func rememberSearch(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return }
        recentSearchList = [t] + recentSearchList.filter { $0.caseInsensitiveCompare(t) != .orderedSame }
    }

    static var fields: FieldSettings {
        get {
            guard let data = defaults.data(forKey: fieldSettings), let s = try? JSONDecoder().decode(FieldSettings.self, from: data) else { return .standard }
            return s
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: fieldSettings) }
    }

    static var autoFiler: AutoFiler {
        AutoFiler(papersFolder: URL(fileURLWithPath: (defaults.string(forKey: papersFolder) ?? "~/Documents/Papers" as String).expandingTilde),
                  format: defaults.string(forKey: autoFileFormat) ?? "%a1/%Y%u0%e",
                  lowercase: defaults.bool(forKey: autoFileLowercase))
    }

    static var texPreview: TeXPreview {
        TeXPreview(style: defaults.string(forKey: texStyle) ?? "plain",
                   texBinDirectory: URL(fileURLWithPath: defaults.string(forKey: texBinPath) ?? "/Library/TeX/texbin"))
    }

    static var columns: [String] {
        get { (defaults.string(forKey: tableColumns) ?? "").split(separator: "\n").map(String.init) }
        set { defaults.set(newValue.joined(separator: "\n"), forKey: tableColumns) }
    }

    static var servers: [SearchServerInfo] {
        get {
            guard let data = defaults.data(forKey: searchServers), let s = try? JSONDecoder().decode([SearchServerInfo].self, from: data), !s.isEmpty else { return SearchServerInfo.defaults }
            return s
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: searchServers) }
    }

    // MARK: Global macros

    static var globalMacros: GlobalMacros {
        get {
            GlobalMacros(definitions: defaults.dictionary(forKey: globalMacroDefinitions) as? [String: String] ?? [:],
                         files: (defaults.stringArray(forKey: globalMacroFiles) ?? []).map { URL(fileURLWithPath: $0.expandingTilde) })
        }
        set {
            defaults.set(newValue.definitions, forKey: globalMacroDefinitions)
            defaults.set(newValue.files.map(\.path), forKey: globalMacroFiles)
            applyGlobalMacros()
        }
    }

    /// Makes the global macros visible to every library, and tells open windows to redisplay.
    static func applyGlobalMacros() {
        let r = globalMacros.resolver()
        guard r.definitions != MacroResolver.global.definitions else { return }
        MacroResolver.global = r
        NotificationCenter.default.post(name: .libraryDisplayChanged, object: nil)
    }

    // MARK: Script hooks

    static var scriptHookPaths: [ScriptHookEvent: URL] {
        get {
            let d = defaults.dictionary(forKey: scriptHooks) as? [String: String] ?? [:]
            var out: [ScriptHookEvent: URL] = [:]
            for (k, v) in d { if let e = ScriptHookEvent(rawValue: k), !v.isEmpty { out[e] = URL(fileURLWithPath: v.expandingTilde) } }
            return out
        }
        set { defaults.set(Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.rawValue, $0.value.path) }), forKey: scriptHooks) }
    }

    /// `\cite{a,b}` (or whatever template the user chose) for the given keys.
    /// The cite command for keys, following BibDesk's Cite preferences: one command
    /// for all keys (or one per key), optionally with a non-breaking tilde in front.
    static func citation(for keys: [String]) -> String {
        citation(for: keys, template: defaults.string(forKey: citeTemplate) ?? "\\cite{%keys}")
    }

    /// A custom cite command from the citations drawer, e.g. `citet` → `\citet{a,b}`.
    static func citation(for keys: [String], command: String) -> String {
        let c = command.trimmingCharacters(in: .whitespaces)
        if c.contains("%keys") { return citation(for: keys, template: c) }
        return citation(for: keys, template: (c.hasPrefix("\\") ? c : "\\" + c) + "{%keys}")
    }

    static func citation(for keys: [String], template: String) -> String {
        let tilde = defaults.bool(forKey: citePrependTilde) ? "~" : ""
        if defaults.bool(forKey: citeSeparate) {
            return keys.map { tilde + template.replacingOccurrences(of: "%keys", with: $0) }.joined(separator: " ")
        }
        // Typst cites each key on its own (@a @b) whatever the setting.
        if template.hasPrefix("@") { return keys.map { template.replacingOccurrences(of: "%keys", with: $0) }.joined(separator: " ") }
        return tilde + template.replacingOccurrences(of: "%keys", with: keys.joined(separator: ","))
    }
}

extension String.Encoding {
    func validOr(_ e: String.Encoding) -> String.Encoding { TextEncodings.choices.contains(self) ? self : e }
}

extension Notification.Name {
    static let libraryDisplayChanged = Notification.Name("BibStudioLibraryDisplayChanged")
}

extension String {
    var expandingTilde: String { (self as NSString).expandingTildeInPath }
}
