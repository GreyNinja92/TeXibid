import Foundation

/// One condition of a smart group, stored exactly like BibDesk's BDSKCondition:
/// a field key, an integer comparison whose meaning depends on the key's type,
/// and a string value.
public struct SmartCondition: Hashable, Sendable, Identifiable {
    public var id = UUID()
    public var key: String
    public var comparison: Int
    public var value: String

    public init(key: String = "Any Field", comparison: Int = StringComparison.contain.rawValue, value: String = "") {
        self.key = key
        self.comparison = comparison
        self.value = value
    }

    public static func == (a: SmartCondition, b: SmartCondition) -> Bool {
        a.key == b.key && a.comparison == b.comparison && a.value == b.value
    }
    public func hash(into h: inout Hasher) { h.combine(key); h.combine(comparison); h.combine(value) }

    // Special keys (BibDesk's localizable-but-stored constants).
    public static let anyField = "Any Field"
    public static let citeKeyKey = "Cite Key"
    public static let typeKey = "BibTeX Type"
    public static let localFileKey = "Local File"
    public static let remoteURLKey = "Remote URL"
    public static let colorLabelKey = "Color Label"

    public enum KeyType: Sendable { case string, date, attachment, boolean, triState, rating, color }

    public static func keyType(_ key: String, settings: FieldSettings = .standard) -> KeyType {
        switch key {
        case BibSpecialFields.dateAdded, BibSpecialFields.dateModified: return .date
        case localFileKey, remoteURLKey: return .attachment
        case colorLabelKey, "Bdsk-Color": return .color
        default:
            switch settings.kind(of: key) {
            case .boolean: return .boolean
            case .triState: return .triState
            case .rating: return .rating
            default: return .string
            }
        }
    }

    // Comparison codes (must match BibDesk's popup tags).
    public enum StringComparison: Int, CaseIterable, Sendable {
        case groupContain = 0, groupNotContain, contain, notContain, equal, notEqual, startWith, endWith, smaller, larger
        public var label: String {
            ["is in group", "is not in group", "contains", "does not contain", "is", "is not", "starts with", "ends with", "is before", "is after"][rawValue]
        }
    }

    public enum AttachmentComparison: Int, CaseIterable, Sendable {
        case countEqual = 0, countNotEqual, countLarger, countSmaller, contain, notContain, startWith, endWith
        public var label: String {
            ["count is", "count is not", "count is more than", "count is less than", "contains", "does not contain", "starts with", "ends with"][rawValue]
        }
    }

    public enum DateComparison: Int, CaseIterable, Sendable {
        case today = 0, yesterday, thisWeek, lastWeek, exactly, inLast, notInLast, between, date, afterDate, beforeDate, inDateRange, thisSession
        public var label: String {
            ["is today", "is yesterday", "is this week", "is last week", "is exactly", "is in the last", "is not in the last", "is between", "is", "is after", "is before", "is in the range", "is in this session"][rawValue]
        }
    }

    public enum Period: Int, CaseIterable, Sendable {
        case day = 1, week, month, year
        public var label: String { ["days", "weeks", "months", "years"][rawValue - 1] }
        var component: Calendar.Component { [.day, .weekOfYear, .month, .year][rawValue - 1] }
    }
}

public struct SmartGroup: Hashable, Sendable, Identifiable {
    public enum Conjunction: Int, Sendable { case and = 0, or = 1 }

    public var name: String
    public var conditions: [SmartCondition]
    public var conjunction: Conjunction
    public var id: String { name }

    public init(name: String, conditions: [SmartCondition] = [SmartCondition()], conjunction: Conjunction = .and) {
        self.name = name
        self.conditions = conditions
        self.conjunction = conjunction
    }
}

/// Everything a condition needs to know about the library while evaluating.
public struct SmartContext: Sendable {
    public var macros: MacroResolver
    public var settings: FieldSettings
    public var staticGroups: [StaticGroup]
    public var sessionStart: Date
    public var now: Date
    public var calendar: Calendar

    public init(macros: MacroResolver = .standard, settings: FieldSettings = .standard, staticGroups: [StaticGroup] = [],
                sessionStart: Date = .distantPast, now: Date = Date(), calendar: Calendar = .current) {
        self.macros = macros; self.settings = settings; self.staticGroups = staticGroups
        self.sessionStart = sessionStart; self.now = now; self.calendar = calendar
    }
}

extension SmartGroup {
    public func matches(_ entry: BibEntry, context: SmartContext) -> Bool {
        if conditions.isEmpty { return true }
        switch conjunction {
        case .and: return conditions.allSatisfy { $0.matches(entry, context: context) }
        case .or: return conditions.contains { $0.matches(entry, context: context) }
        }
    }
}

extension SmartCondition {
    public func matches(_ e: BibEntry, context ctx: SmartContext) -> Bool {
        switch Self.keyType(key, settings: ctx.settings) {
        case .date: return matchDate(e, ctx)
        case .attachment: return matchAttachment(e)
        case .boolean, .triState, .rating, .color:
            let v = fieldString(e, ctx).trimmingCharacters(in: .whitespaces)
            let normalized: String
            switch Self.keyType(key, settings: ctx.settings) {
            case .boolean, .triState: normalized = String(TriState(fieldValue: v).rawValue)
            case .rating: normalized = String(Int(v) ?? 0)
            default: normalized = v
            }
            let target: String
            switch Self.keyType(key, settings: ctx.settings) {
            case .boolean, .triState: target = String(TriState(fieldValue: value).rawValue)
            case .rating: target = String(Int(value) ?? 0)
            default: target = value
            }
            switch StringComparison(rawValue: comparison) ?? .equal {
            case .equal: return normalized == target
            case .notEqual: return normalized != target
            case .smaller: return (Int(normalized) ?? 0) < (Int(target) ?? 0)
            case .larger: return (Int(normalized) ?? 0) > (Int(target) ?? 0)
            default: return matchString(normalized, ctx: ctx, entry: e)
            }
        case .string:
            return matchString(nil, ctx: ctx, entry: e)
        }
    }

    func fieldString(_ e: BibEntry, _ ctx: SmartContext) -> String {
        switch key {
        case Self.citeKeyKey: return e.citeKey
        case Self.typeKey: return e.normalizedType
        default: return e.string(key, macros: ctx.macros) ?? ""
        }
    }

    func matchString(_ override: String?, ctx: SmartContext, entry e: BibEntry) -> Bool {
        let cmp = StringComparison(rawValue: comparison) ?? .contain
        let needle = BibQuery.normalize(value)

        if cmp == .groupContain || cmp == .groupNotContain {
            let inGroup: Bool
            if key == Self.anyField {
                inGroup = e.fields.contains { f in
                    !BibSpecialFields.isManaged(f.name) && FieldGroups.values(of: f.name, in: e, settings: ctx.settings, macros: ctx.macros)
                        .contains { BibQuery.normalize($0) == needle }
                }
            } else {
                inGroup = FieldGroups.values(of: key, in: e, settings: ctx.settings, macros: ctx.macros).contains { BibQuery.normalize($0) == needle }
            }
            return inGroup == (cmp == .groupContain)
        }

        let haystacks: [String]
        if let override { haystacks = [BibQuery.normalize(override)] }
        else if key == Self.anyField {
            haystacks = [e.citeKey] + e.fields.filter { !BibSpecialFields.isManaged($0.name) }.map { BibQuery.normalize($0.value.expanded(with: ctx.macros)) }
        } else {
            haystacks = [BibQuery.normalize(fieldString(e, ctx))]
        }

        func test(_ h: String) -> Bool {
            // An empty value matches everything for contains/starts/ends (as in BibDesk).
            if needle.isEmpty, [.contain, .startWith, .endWith].contains(cmp) { return true }
            if needle.isEmpty, cmp == .notContain { return false }
            switch cmp {
            case .contain: return h.contains(needle)
            case .notContain: return !h.contains(needle)
            case .equal: return h == needle
            case .notEqual: return h != needle
            case .startWith: return h.hasPrefix(needle)
            case .endWith: return h.hasSuffix(needle)
            case .smaller: return h.localizedStandardCompare(needle) == .orderedAscending
            case .larger: return h.localizedStandardCompare(needle) == .orderedDescending
            case .groupContain, .groupNotContain: return false
            }
        }
        // Negative comparisons must hold for every field when searching any field.
        if key == Self.anyField, cmp == .notContain || cmp == .notEqual { return haystacks.allSatisfy(test) }
        return haystacks.contains(where: test)
    }

    func matchAttachment(_ e: BibEntry) -> Bool {
        let items: [String] = key == Self.localFileKey
            ? e.linkedFiles.compactMap(\.relativePath)
            : e.linkedURLs.map(\.absoluteString)
        let cmp = AttachmentComparison(rawValue: comparison) ?? .countNotEqual
        let n = Int(value) ?? 0
        let needle = value.lowercased()
        switch cmp {
        case .countEqual: return items.count == n
        case .countNotEqual: return items.count != n
        case .countLarger: return items.count > n
        case .countSmaller: return items.count < n
        case .contain: return items.contains { $0.lowercased().contains(needle) }
        case .notContain: return !items.contains { $0.lowercased().contains(needle) }
        case .startWith: return items.contains { ($0 as NSString).lastPathComponent.lowercased().hasPrefix(needle) }
        case .endWith: return items.contains { $0.lowercased().hasSuffix(needle) }
        }
    }

    func matchDate(_ e: BibEntry, _ ctx: SmartContext) -> Bool {
        guard let date = e.string(key).flatMap(BibSpecialFields.date) else { return false }
        let cal = ctx.calendar
        let startOfToday = cal.startOfDay(for: ctx.now)
        let parts = value.split(separator: " ").compactMap { Int($0) }
        func ago(_ n: Int, _ p: Period) -> Date { cal.date(byAdding: p.component, value: -n, to: startOfToday) ?? startOfToday }

        switch DateComparison(rawValue: comparison) ?? .today {
        case .today: return cal.isDate(date, inSameDayAs: ctx.now)
        case .yesterday: return cal.isDate(date, inSameDayAs: ago(1, .day))
        case .thisWeek: return cal.isDate(date, equalTo: ctx.now, toGranularity: .weekOfYear)
        case .lastWeek: return cal.isDate(date, equalTo: ago(1, .week), toGranularity: .weekOfYear)
        case .exactly:
            guard parts.count >= 2, let p = Period(rawValue: parts[1]) else { return false }
            let start = ago(parts[0], p)
            let end = cal.date(byAdding: .day, value: 1, to: start)!
            return date >= start && date < end
        case .inLast, .notInLast:
            // "in the last N days" counts today as the first of the N.
            guard parts.count >= 2, let p = Period(rawValue: parts[1]) else { return false }
            let inLast = parts[0] > 0 && date >= ago(parts[0] - 1, p)
            return (DateComparison(rawValue: comparison) == .inLast) == inLast
        case .between:
            guard parts.count >= 3, let p = Period(rawValue: parts[2]) else { return false }
            let lo = min(parts[0], parts[1]), hi = max(parts[0], parts[1])
            return date >= ago(hi, p) && date < ago(lo - 1, p)
        case .date: return BibSpecialFields.date(from: value).map { cal.isDate(date, inSameDayAs: $0) } ?? false
        case .afterDate: return BibSpecialFields.date(from: value).map { date > cal.startOfDay(for: $0).addingTimeInterval(86_400) } ?? false
        case .beforeDate: return BibSpecialFields.date(from: value).map { date < cal.startOfDay(for: $0) } ?? false
        case .inDateRange:
            let range = value.components(separatedBy: " to ").compactMap(BibSpecialFields.date)
            guard range.count == 2 else { return false }
            return date >= cal.startOfDay(for: range[0]) && date < cal.startOfDay(for: range[1]).addingTimeInterval(86_400)
        case .thisSession: return date >= ctx.sessionStart
        }
    }
}

// MARK: - Serialization (BibDesk Smart Groups comment)

public enum SmartGroupCodec {
    public static let commentPrefix = "BibDesk Smart Groups{"

    public static func decode(commentBody body: String) -> [SmartGroup] {
        guard body.hasPrefix(commentPrefix) else { return [] }
        var xml = String(body.dropFirst(commentPrefix.count))
        if xml.hasSuffix("}") { xml.removeLast() }
        guard let data = xml.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let array = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [[String: Any]] else { return [] }
        return array.compactMap { d in
            guard let name = d["group name"] as? String else { return nil }
            let conds = (d["conditions"] as? [[String: Any]] ?? []).map { c in
                var key = c["key"] as? String ?? SmartCondition.anyField
                if key == "AllFields" { key = SmartCondition.anyField }
                let cmp = (c["comparison"] as? Int) ?? Int(c["comparison"] as? String ?? "") ?? SmartCondition.StringComparison.contain.rawValue
                return SmartCondition(key: key, comparison: cmp, value: StaticGroupCodec.unescape(c["value"] as? String ?? ""))
            }
            let conj = SmartGroup.Conjunction(rawValue: (d["conjunction"] as? Int) ?? Int(d["conjunction"] as? String ?? "") ?? 0) ?? .and
            return SmartGroup(name: StaticGroupCodec.unescape(name), conditions: conds, conjunction: conj)
        }
    }

    public static func encode(_ groups: [SmartGroup]) -> String? {
        guard !groups.isEmpty else { return nil }
        let array: [[String: Any]] = groups.map { g in
            [
                "group name": StaticGroupCodec.escape(g.name),
                "conjunction": g.conjunction.rawValue,
                "conditions": g.conditions.map { c -> [String: Any] in
                    ["key": c.key, "comparison": c.comparison, "value": StaticGroupCodec.escape(c.value), "version": "1"]
                },
            ]
        }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: array, format: .xml, options: 0),
              let xml = String(data: data, encoding: .utf8) else { return nil }
        return commentPrefix + "\n" + xml + "}"
    }
}

extension BibLibrary {
    public var smartGroups: [SmartGroup] {
        get { comment(withPrefix: SmartGroupCodec.commentPrefix).map(SmartGroupCodec.decode) ?? [] }
        set { setComment(withPrefix: SmartGroupCodec.commentPrefix, body: SmartGroupCodec.encode(newValue)) }
    }
}

// MARK: - Field ("category") groups

public enum FieldGroups {
    /// The group values an entry contributes for a field: each person for person
    /// fields, each separated item for list fields (keywords), else the whole value.
    public static func values(of field: String, in e: BibEntry, settings: FieldSettings = .standard, macros: MacroResolver = .standard) -> [String] {
        switch field {
        case SmartCondition.typeKey: return [e.normalizedType]
        case SmartCondition.citeKeyKey: return [e.citeKey]
        default: break
        }
        guard let raw = e.string(field, macros: macros) else { return [] }
        if settings.kind(of: field) == .person {
            return BibNameParser.parseList(raw).filter { !$0.isOthers }.map(\.sortName)
        }
        let seps = CharacterSet(charactersIn: settings.groupSeparators)
        let isList = field.lowercased() == "keywords" || settings.defaultFields.contains { $0.caseInsensitiveCompare(field) == .orderedSame }
        if isList, raw.rangeOfCharacter(from: seps) != nil {
            return raw.components(separatedBy: seps).map { TeX.toUnicode($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
        }
        return [TeX.toUnicode(raw.trimmingCharacters(in: .whitespacesAndNewlines))]
    }

    /// Adds `value` to a field on an entry (used when dropping onto a field group).
    public static func add(_ value: String, to field: String, in e: inout BibEntry, settings: FieldSettings = .standard) {
        let current = e.string(field, macros: .none) ?? ""
        if current.isEmpty { e.set(field, string: value); return }
        if values(of: field, in: e, settings: settings, macros: .none).contains(value) { return }
        let sep = settings.kind(of: field) == .person ? " and " : ", "
        e.set(field, string: current + sep + value)
    }

    public static func remove(_ value: String, from field: String, in e: inout BibEntry, settings: FieldSettings = .standard) {
        guard let current = e.string(field, macros: .none) else { return }
        if settings.kind(of: field) == .person {
            let kept = BibNameParser.splitAnd(current).filter { BibNameParser.parseName($0)?.sortName != value }
            e.set(field, string: kept.isEmpty ? nil : kept.joined(separator: " and "))
        } else {
            let seps = CharacterSet(charactersIn: settings.groupSeparators)
            let items = current.components(separatedBy: seps).map { $0.trimmingCharacters(in: .whitespaces) }
            let kept = items.filter { !$0.isEmpty && TeX.toUnicode($0) != value }
            e.set(field, string: kept.isEmpty ? nil : kept.joined(separator: ", "))
        }
    }
}

extension SmartGroup {
    /// Ready-made smart groups offered when creating one.
    public static let suggestions: [(icon: String, group: SmartGroup)] = {
        typealias S = SmartCondition
        func g(_ name: String, _ c: [S], _ j: Conjunction = .and) -> SmartGroup { SmartGroup(name: name, conditions: c, conjunction: j) }
        return [
            ("calendar.badge.plus", g("Added This Month", [S(key: BibSpecialFields.dateAdded, comparison: S.DateComparison.inLast.rawValue, value: "1 3")])),
            ("doc.badge.ellipsis", g("No PDF", [S(key: S.localFileKey, comparison: S.AttachmentComparison.countEqual.rawValue, value: "0")])),
            ("book", g("Unread", [S(key: "Read", comparison: S.StringComparison.notEqual.rawValue, value: "1")])),
            ("star", g("Rated 4 or More", [S(key: "Rating", comparison: S.StringComparison.larger.rawValue, value: "3")])),
            ("number", g("Missing DOI", [S(key: "Doi", comparison: S.StringComparison.equal.rawValue, value: "")])),
            ("clock.arrow.circlepath", g("Edited This Week", [S(key: BibSpecialFields.dateModified, comparison: S.DateComparison.inLast.rawValue, value: "1 2")])),
        ]
    }()
}
