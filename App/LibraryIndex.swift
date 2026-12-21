import Foundation
import Observation
import BibCore

/// Display data for one table row, derived from a `BibEntry` (crossref-resolved).
struct EntryRow: Identifiable, Hashable, Sendable {
    let id: UUID
    let citeKey: String
    let title: String
    let authors: String
    let authorsSort: String
    let year: String
    let venue: String
    let type: String
    let typeLabel: String
    let dateAdded: Date
    let dateModified: Date
    let hasFiles: Bool
    let fileCount: Int
    let urlCount: Int
    let keywords: [String]
    let rating: Int
    let isRead: Bool
    let color: String?
    let doiKey: String?
    let titleKey: String
    let titleSort: String
    let venueSort: String
    let hasCrossref: Bool
    /// Lowercased crossref target, if any.
    let crossrefKey: String?
    /// "t:<title letters>:<year>" for duplicate matching, if the title is long enough.
    let dupTitleKey: String?
    let dupDOIKey: String?
    /// Missing a required field for its type (after crossref inheritance).
    let isIncomplete: Bool
    /// Unicode display values for every field, keyed by lowercase name.
    let fieldValues: [String: String]
    let search: SearchableEntry
    let isExternal: Bool

    static func == (a: EntryRow, b: EntryRow) -> Bool { a.id == b.id && a.fieldValues == b.fieldValues && a.citeKey == b.citeKey && a.type == b.type }
    func hash(into h: inout Hasher) { h.combine(id) }

    /// Any field (for custom columns and sorting).
    subscript(field name: String) -> String { fieldValues[name.lowercased()] ?? "" }

    init(_ e: BibEntry, macros: MacroResolver, settings: FieldSettings, external: Bool = false) {
        id = e.id
        isExternal = external
        citeKey = e.citeKey
        title = e.title(macros: macros)
        let people = e.people(macros: macros)
        // BibDesk's display preferences: "Lastname, F." / "Lastname, Firstname" / "Firstname Lastname".
        let style = UserDefaults.standard.string(forKey: "nameDisplay") ?? "abbreviated"
        let fmt: (BibName) -> String = style == "full" ? { $0.displayName } : style == "lastFirst" ? { $0.sortName } : { $0.abbreviated }
        switch people.count {
        case 0: authors = ""
        case 1, 2, 3: authors = people.map(fmt).joined(separator: "; ")
        default: authors = people.prefix(2).map(fmt).joined(separator: "; ") + " et al."
        }
        authorsSort = people.first.map { BibQuery.foldUnicode($0.sortName) } ?? "\u{FFFF}"
        year = e.year(macros: macros)
        venue = e.venue(macros: macros)
        type = e.normalizedType
        typeLabel = BibEntryType.label(for: e.type)
        dateAdded = e.dateAdded ?? .distantPast
        dateModified = e.dateModified ?? .distantPast
        let files = e.linkedFiles
        hasFiles = !files.isEmpty
        fileCount = files.count
        urlCount = e.linkedURLs.count
        keywords = e.keywords
        rating = e.rating(settings.ratingFields.first ?? "Rating")
        isRead = e.bool(settings.booleanFields.first ?? "Read")
        color = e.string("Bdsk-Color", macros: .none)
        hasCrossref = e.hasField("crossref")
        doiKey = e.string("doi", macros: macros).map(BibQuery.normalizedDOI)
        titleKey = BibQuery.titleKey(title)
        titleSort = BibQuery.foldUnicode(title)
        venueSort = BibQuery.foldUnicode(venue)
        crossrefKey = e.string("crossref", macros: .none)?.lowercased()
        dupTitleKey = titleKey.count > 8 ? "t:\(titleKey):\(year)" : nil
        dupDOIKey = doiKey.flatMap { $0.isEmpty ? nil : "doi:" + $0 }
        var values: [String: String] = [:]
        for f in e.fields where !f.key.hasPrefix("bdsk-file-") && !f.key.hasPrefix("bdsk-url-") {
            values[f.key] = TeX.toUnicode(f.value.expanded(with: macros))
        }
        values["cite key"] = e.citeKey
        values["bibtex type"] = typeLabel
        fieldValues = values
        if let t = BibEntryType.named(e.type) { isIncomplete = t.required.contains { (values[$0] ?? "").isEmpty } } else { isIncomplete = false }
        // Reuse the Unicode values instead of converting every field a second time.
        search = SearchableEntry(citeKey: e.citeKey, type: e.normalizedType,
                                 unicodeFields: values.filter { $0.key != "cite key" && $0.key != "bibtex type" })
    }
}

/// Caches rows so editing one entry only recomputes that entry (and its crossref children).
@MainActor
@Observable
final class LibraryIndex {
    private(set) var rows: [EntryRow] = []
    private(set) var rowsByID: [UUID: EntryRow] = [:]
    private(set) var positions: [UUID: Int] = [:]
    private(set) var typeCounts: [(type: String, label: String, count: Int)] = []
    private(set) var staticGroups: [StaticGroup] = []
    private(set) var smartGroups: [SmartGroup] = []
    private(set) var urlGroups: [URLGroup] = []
    private(set) var scriptGroups: [ScriptGroup] = []
    private(set) var searchGroups: [SearchGroup] = []
    private(set) var duplicateIDs: Set<UUID> = []
    private(set) var duplicateKeys: Set<String> = []
    private(set) var citeKeySet: Set<String> = []
    private(set) var incompleteIDs: Set<UUID> = []
    private(set) var macros = MacroResolver()
    private(set) var version = 0
    /// Cite keys (lowercased) → children whose crossref names them.
    private(set) var crossrefChildren: [String: [UUID]] = [:]

    @ObservationIgnored private var fieldNamesCache: [String]?
    @ObservationIgnored private var countCache: [SidebarItem: Int] = [:]
    @ObservationIgnored private var visibleCache: (key: String, rows: [EntryRow])?

    /// Field names used in the library, most common first (computed on demand).
    var allFieldNames: [String] {
        if let c = fieldNamesCache { return c }
        var counts: [String: (name: String, n: Int)] = [:]
        for e in entriesByID.values { for f in e.fields where !BibSpecialFields.isManaged(f.name) { counts[f.key, default: (BibWriter.formatName(f.name, .capitalized), 0)].n += 1 } }
        let r = counts.values.sorted { $0.n > $1.n }.map(\.name)
        fieldNamesCache = r
        return r
    }

    @ObservationIgnored private var lastLibrary: BibLibrary?
    @ObservationIgnored private(set) var entriesByID: [UUID: BibEntry] = [:]
    @ObservationIgnored private var smartCache: [String: Set<UUID>] = [:]
    @ObservationIgnored private var fieldGroupCache: [String: [(value: String, ids: Set<UUID>)]] = [:]
    @ObservationIgnored private var externalRowCache: [UUID: EntryRow] = [:]
    @ObservationIgnored var settings = FieldSettings.standard

    static let trace = ProcessInfo.processInfo.environment["BIBSTUDIO_TRACE"] != nil

    /// Entries in the order of `rows` (parallel arrays, for cheap change detection).
    @ObservationIgnored private var orderedEntries: [BibEntry] = []
    @ObservationIgnored private var orderedParents: [BibEntry?] = []

    /// Forces a full rebuild on the next update (display preferences changed).
    func invalidate() {
        lastLibrary = nil
        orderedEntries = []
        orderedParents = []
        rows = []
    }

    func update(_ library: BibLibrary) {
        if library == lastLibrary { return }
        let started = Date()
        defer { if Self.trace { NSLog("%@", String(format: "TRACE index.update %d entries %.1f ms", rows.count, Date().timeIntervalSince(started) * 1000)) } }
        lastLibrary = library
        let newSettings = Preferences.fields
        let newMacros = library.macroResolver
        let entries = library.entries

        if newMacros.definitions == macros.definitions, newSettings == settings, entries.count == orderedEntries.count,
           zip(entries, orderedEntries).allSatisfy({ $0.id == $1.id }) {
            updateInPlace(library, entries)
        } else {
            macros = newMacros
            settings = newSettings
            rebuild(library, entries)
        }
        refreshDerived(library)
    }

    /// Same entries in the same order: rebuild only rows that changed, plus the
    /// crossref children of entries whose key or fields changed.
    private func updateInPlace(_ library: BibLibrary, _ entries: [BibEntry]) {
        var affected = Set<Int>()
        var changedKeys = Set<String>()
        for i in entries.indices where entries[i] != orderedEntries[i] {
            affected.insert(i)
            changedKeys.insert(entries[i].citeKey.lowercased())
            changedKeys.insert(orderedEntries[i].citeKey.lowercased())
        }
        guard !affected.isEmpty else { return }
        for key in changedKeys {
            for id in crossrefChildren[key] ?? [] { if let p = positions[id] { affected.insert(p) } }
        }
        for i in affected {
            let e = entries[i]
            let parent = e.string("crossref", macros: .none).flatMap { library.entry(citeKey: $0) }
            let row = Self.makeRow(e, parent: parent, macros: macros, settings: settings)
            orderedEntries[i] = e
            orderedParents[i] = parent
            rows[i] = row
            rowsByID[e.id] = row
            entriesByID[e.id] = e
        }
    }

    private func rebuild(_ library: BibLibrary, _ entries: [BibEntry]) {
        // Keep rows of unchanged entries from the previous build.
        var old: [UUID: (BibEntry, BibEntry?, EntryRow)] = [:]
        old.reserveCapacity(rows.count)
        for (i, r) in rows.enumerated() where i < orderedEntries.count { old[r.id] = (orderedEntries[i], orderedParents[i], r) }
        let reuse = old.isEmpty ? false : true

        var parents = [BibEntry?](repeating: nil, count: entries.count)
        var built = [EntryRow?](repeating: nil, count: entries.count)
        var stale: [Int] = []
        for (i, e) in entries.enumerated() {
            let parent = e.string("crossref", macros: .none).flatMap { library.entry(citeKey: $0) }
            parents[i] = parent
            if reuse, let c = old[e.id], c.0 == e, c.1 == parent { built[i] = c.2 } else { stale.append(i) }
        }

        // Building a row is independent per entry, so large rebuilds (opening a
        // library, changing macros) run across all cores.
        let macros = self.macros, settings = self.settings
        let entriesSnapshot = entries, parentsSnapshot = parents, staleSnapshot = stale
        if stale.count > 256 {
            let fresh = UnsafeMutableBufferPointer<EntryRow?>.allocate(capacity: stale.count)
            fresh.initialize(repeating: nil)
            defer { fresh.deallocate() }
            let chunk = 128
            nonisolated(unsafe) let out = fresh   // each iteration writes a disjoint range
            DispatchQueue.concurrentPerform(iterations: (staleSnapshot.count + chunk - 1) / chunk) { c in
                for k in (c * chunk)..<min(staleSnapshot.count, (c + 1) * chunk) {
                    let i = staleSnapshot[k]
                    out[k] = Self.makeRow(entriesSnapshot[i], parent: parentsSnapshot[i], macros: macros, settings: settings)
                }
            }
            for (k, i) in stale.enumerated() { built[i] = fresh[k] }
        } else {
            for i in stale { built[i] = Self.makeRow(entries[i], parent: parents[i], macros: macros, settings: settings) }
        }

        rows = built.map { $0! }
        orderedEntries = entries
        orderedParents = parents
        var byID: [UUID: BibEntry] = [:], rowMap: [UUID: EntryRow] = [:], pos: [UUID: Int] = [:]
        byID.reserveCapacity(entries.count); rowMap.reserveCapacity(entries.count); pos.reserveCapacity(entries.count)
        for (i, r) in rows.enumerated() { byID[r.id] = entries[i]; rowMap[r.id] = r; pos[r.id] = i }
        entriesByID = byID
        rowsByID = rowMap
        positions = pos
    }

    nonisolated static func makeRow(_ e: BibEntry, parent: BibEntry?, macros: MacroResolver, settings: FieldSettings) -> EntryRow {
        var resolved = e
        if let parent {
            for f in parent.fields where !BibSpecialFields.isManaged(f.name) && f.key != "crossref" && settings.kind(of: f.name) != .citation {
                if resolved.value(f.name)?.isEmpty ?? true { resolved.fields.append(f) }
            }
        }
        return EntryRow(resolved, macros: macros, settings: settings)
    }

    /// Library-wide facts, computed from the precomputed row values only.
    private func refreshDerived(_ library: BibLibrary) {
        var types: [String: Int] = [:]
        var keyCounts: [String: Int] = [:]
        var byMatch: [String: [UUID]] = [:]
        var incomplete = Set<UUID>()
        var children: [String: [UUID]] = [:]
        keyCounts.reserveCapacity(rows.count)
        for r in rows {
            types[r.type, default: 0] += 1
            keyCounts[r.citeKey, default: 0] += 1
            if let d = r.dupDOIKey { byMatch[d, default: []].append(r.id) }
            if let t = r.dupTitleKey { byMatch[t, default: []].append(r.id) }
            if r.isIncomplete { incomplete.insert(r.id) }
            if let k = r.crossrefKey { children[k, default: []].append(r.id) }
        }
        typeCounts = types.map { ($0.key, BibEntryType.label(for: $0.key), $0.value) }.sorted { $0.label < $1.label }
        duplicateIDs = Set(byMatch.values.filter { $0.count > 1 }.joined())
        duplicateKeys = Set(keyCounts.filter { $0.value > 1 }.map(\.key))
        citeKeySet = Set(keyCounts.keys)
        incompleteIDs = incomplete
        crossrefChildren = children
        fieldNamesCache = nil
        staticGroups = library.staticGroups
        smartGroups = library.smartGroups
        urlGroups = library.urlGroups
        scriptGroups = library.scriptGroups
        searchGroups = library.searchGroups
        smartCache = [:]
        fieldGroupCache = [:]
        countCache = [:]
        visibleCache = nil
        version += 1
    }

    // MARK: Groups

    func smartMembers(_ name: String, sessionStart: Date) -> Set<UUID> {
        if let c = smartCache[name] { return c }
        guard let g = smartGroups.first(where: { $0.name == name }) else { return [] }
        let ctx = SmartContext(macros: macros, settings: settings, staticGroups: staticGroups, sessionStart: sessionStart)
        let ids = Set(rows.compactMap { r -> UUID? in
            guard let e = entriesByID[r.id] else { return nil }
            return g.matches(e, context: ctx) ? r.id : nil
        })
        smartCache[name] = ids
        return ids
    }

    /// Whether a library group holds a publication (for BibDesk's group highlights).
    func group(_ item: SidebarItem, contains id: UUID, sessionStart: Date) -> Bool {
        guard let r = rowsByID[id] else { return false }
        switch item {
        case .group(let name): return staticGroups.first { $0.name == name }?.keys.contains(r.citeKey) ?? false
        case .smart(let name): return smartMembers(name, sessionStart: sessionStart).contains(id)
        case .fieldValue(let f, let v): return fieldGroups(f).first { $0.value.lowercased() == v.lowercased() }?.ids.contains(id) ?? false
        case .type(let t): return r.type == t
        default: return false
        }
    }

    /// Values of a field across the library, with the entries holding each (BibDesk "field groups").
    func fieldGroups(_ field: String) -> [(value: String, ids: Set<UUID>)] {
        if let c = fieldGroupCache[field] { return c }
        var map: [String: (display: String, ids: Set<UUID>)] = [:]
        for r in rows {
            guard let e = entriesByID[r.id] else { continue }
            for v in FieldGroups.values(of: field, in: e, settings: settings, macros: macros) {
                let k = v.lowercased()
                map[k, default: (v, [])].ids.insert(r.id)
            }
        }
        let result = map.values.map { ($0.display, $0.ids) }.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
        fieldGroupCache[field] = result
        return result
    }

    /// Filtered + sorted rows, memoized so selection changes don't re-sort the table.
    func visibleRows(item: SidebarItem, search: String, sortOrder: [KeyPathComparator<EntryRow>], session: Session) -> [EntryRow] {
        var key = "\(version)|\(Self.cacheKey(item))|\(search)|\(sortOrder.map { "\($0.keyPath.hashValue)\($0.keyPath)\($0.order == .forward)" })"
        if item.isExternal { key += "|\(session.externalEntries[item]?.count ?? 0)|\(session.externalEntries[item]?.first?.id.uuidString ?? "")" }
        if item == .lastImport { key += "|\(session.lastImportIDs.count)" }
        if case .smart = item { key += "|\(session.sessionStart)" }
        if case .combined = item { key += "|\(session.lastImportIDs.count)|\(session.sessionStart)" }
        if let c = visibleCache, c.key == key { return c.rows }
        let started = Date()
        let rows = Self.sort(rows(for: item, query: BibQuery(search), session: session), by: sortOrder)
        if Self.trace { NSLog("%@", String(format: "TRACE visibleRows %d rows %.1f ms", rows.count, Date().timeIntervalSince(started) * 1000)) }
        visibleCache = (key, rows)
        return rows
    }

    /// A stable description (a Set's order isn't).
    static func cacheKey(_ item: SidebarItem) -> String {
        if case .combined(let items, let intersect) = item {
            return "combined[\(intersect)]" + items.map { cacheKey($0) }.sorted().joined(separator: ",")
        }
        return "\(item)"
    }

    /// Sorts by extracting each comparator's key once per row and comparing plain
    /// values. (KeyPathComparator on String uses localized ICU collation for every
    /// comparison; our keys are already folded, so byte order is right and ~40× faster.)
    nonisolated static func sort(_ rows: [EntryRow], by order: [KeyPathComparator<EntryRow>]) -> [EntryRow] {
        guard !order.isEmpty, rows.count > 1 else { return rows }
        enum Key: Comparable {
            case s(String), d(Date), i(Int)
            static func < (a: Key, b: Key) -> Bool {
                switch (a, b) {
                // Keys are folded already: compare UTF-8 bytes, not Unicode-collated Strings.
                case (.s(let x), .s(let y)): return x.utf8.lexicographicallyPrecedes(y.utf8)
                case (.d(let x), .d(let y)): return x < y
                case (.i(let x), .i(let y)): return x < y
                default: return false
                }
            }
        }
        // One key column per comparator; sort indices so the large rows aren't moved.
        let columns: [[Key]] = order.map { c in
            let kp = c.keyPath as PartialKeyPath<EntryRow>
            return rows.map { r -> Key in
                let v = r[keyPath: kp]
                if let s = v as? String { return .s(s) }
                if let d = v as? Date { return .d(d) }
                if let i = v as? Int { return .i(i) }
                return .s(String(describing: v))
            }
        }
        let forward = order.map { $0.order == .forward }
        let idx = rows.indices.sorted { a, b in
            for k in columns.indices {
                let x = columns[k][a], y = columns[k][b]
                if x < y { return forward[k] }
                if y < x { return !forward[k] }
            }
            return a < b
        }
        return idx.map { rows[$0] }
    }

    func externalRows(_ entries: [BibEntry]) -> [EntryRow] {
        entries.map { e in
            if let r = externalRowCache[e.id], r.citeKey == e.citeKey { return r }
            let r = EntryRow(e, macros: macros, settings: settings, external: true)
            externalRowCache[e.id] = r
            return r
        }
    }

    func rows(for item: SidebarItem, query: BibQuery, session: Session? = nil) -> [EntryRow] {
        let base: [EntryRow]
        switch item {
        case .all: base = rows
        case .lastImport:
            let ids = Set(session?.lastImportIDs ?? [])
            base = rows.filter { ids.contains($0.id) }
        case .withFiles: base = rows.filter(\.hasFiles)
        case .withoutFiles: base = rows.filter { !$0.hasFiles }
        case .recentlyAdded:
            let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
            base = rows.filter { $0.dateAdded > cutoff }
        case .duplicates: base = rows.filter { duplicateIDs.contains($0.id) || duplicateKeys.contains($0.citeKey) }
        case .incomplete: base = rows.filter { incompleteIDs.contains($0.id) }
        case .type(let t): base = rows.filter { $0.type == t }
        case .fieldValue(let f, let v):
            let ids = fieldGroups(f).first { $0.value.lowercased() == v.lowercased() }?.ids ?? []
            base = rows.filter { ids.contains($0.id) }
        case .group(let name):
            let keys = Set(staticGroups.first { $0.name == name }?.keys ?? [])
            base = rows.filter { keys.contains($0.citeKey) }
        case .smart(let name):
            let ids = smartMembers(name, sessionStart: session?.sessionStart ?? .distantPast)
            base = rows.filter { ids.contains($0.id) }
        case .url, .script, .search:
            base = externalRows(session?.externalEntries[item] ?? [])
        case .web:
            base = []
        case .combined(let items, let intersect):
            var ids: Set<UUID>? = nil
            for sub in items {
                let s = Set(rows(for: sub, query: BibQuery(""), session: session).map(\.id))
                ids = ids.map { intersect ? $0.intersection(s) : $0.union(s) } ?? s
            }
            let keep = ids ?? []
            base = rows.filter { keep.contains($0.id) }
        }
        guard !query.isEmpty else { return base }
        return base.filter { $0.search.matches(query) }
    }

    func count(for item: SidebarItem, session: Session? = nil) -> Int {
        if !item.isExternal, item != .lastImport, let c = countCache[item] { return c }
        let n = uncachedCount(item, session: session)
        if !item.isExternal, item != .lastImport { countCache[item] = n }
        return n
    }

    private func uncachedCount(_ item: SidebarItem, session: Session?) -> Int {
        switch item {
        case .all: return rows.count
        case .group(let n): return (staticGroups.first { $0.name == n }?.keys ?? []).filter(citeKeySet.contains).count
        case .smart(let n): return smartMembers(n, sessionStart: session?.sessionStart ?? .distantPast).count
        case .incomplete: return incompleteIDs.count
        default: return rows(for: item, query: BibQuery(""), session: session).count
        }
    }
}
