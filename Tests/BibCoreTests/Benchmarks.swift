import Foundation
import Testing
@testable import BibCore

/// Timings on a ~20k-entry library. Run with BIBCORE_BENCH=1 swift test --filter Benchmarks
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BIBCORE_BENCH"] != nil), .serialized)
struct Benchmarks {
    static let big: String = {
        let base = try! fixture("tugboat")
        var out = ""
        for i in 0..<9 {
            // Make keys unique per copy.
            out += base.replacingOccurrences(of: #"(?m)^(@(?!string|String|STRING|preamble|comment)\w+\{)([^,\s{}]+),"#, with: "$1$2-\(i),", options: .regularExpression)
            out += "\n"
        }
        return out
    }()

    static func time(_ label: String, _ n: Int = 1, _ body: () -> Void) -> Double {
        let clock = ContinuousClock()
        let d = clock.measure { for _ in 0..<n { body() } }
        let ms = Double(d.components.attoseconds) / 1e15 / Double(n) + Double(d.components.seconds) * 1000 / Double(n)
        print(String(format: "BENCH %-38@ %9.2f ms", label as NSString, ms))
        return ms
    }

    @Test func run() {
        let text = Self.big
        var lib = BibLibrary()
        _ = Self.time("parse (\(text.utf8.count / 1024) KB)") { lib = BibParser.parse(text).library }
        print("entries:", lib.entryCount)
        #expect(lib.entryCount > 20_000)
        // A broken file must not be quadratic: 200 unbalanced entries in a 2 MB file.
        let broken = String(repeating: "@article{x, title = {unbalanced\n\n", count: 200) + String(text.prefix(2_000_000))
        _ = Self.time("parse 2 MB with 200 broken entries") { _ = BibParser.parse(broken) }
        _ = Self.time("write") { _ = BibWriter.write(lib) }
        let entries = lib.entries
        _ = Self.time("library.entries") { _ = lib.entries }
        _ = Self.time("library == copy (unchanged)") { _ = lib == lib }
        var copy = lib
        copy.updateEntry(id: entries[entries.count / 2].id) { $0.set("note", string: "x") }
        _ = Self.time("library == edited copy") { _ = lib == copy }
        _ = Self.time("single edit (updateEntry)", 20) { copy.updateEntry(id: entries[100].id) { $0.set("note", string: UUID().uuidString) } }
        _ = Self.time("TeX.toUnicode all titles") { for e in entries { _ = e.title() } }
        let allValues = entries.flatMap { $0.fields.map { $0.value.expanded(with: .standard) } }
        print("field values:", allValues.count)
        _ = Self.time("  expand values") { for e in entries { for f in e.fields { _ = f.value.expanded(with: .standard) } } }
        var uni: [String] = []
        _ = Self.time("  toUnicode all values") { uni = allValues.map(TeX.toUnicode) }
        _ = Self.time("  fold all values") { for u in uni { _ = BibQuery.foldUnicode(u) } }
        _ = Self.time("  isManaged all fields") { for e in entries { for f in e.fields { _ = BibSpecialFields.isManaged(f.name) } } }
        _ = Self.time("SearchableEntry all") { for e in entries { _ = SearchableEntry(e) } }
        let s = entries.map { SearchableEntry($0) }
        let q = BibQuery("knuth tex")
        _ = Self.time("search 'knuth tex'", 5) { _ = s.filter { $0.matches(q) } }
        _ = Self.time("names all") { for e in entries { _ = e.people() } }
        let g = SmartGroup(name: "g", conditions: [SmartCondition(key: "Author", comparison: SmartCondition.StringComparison.contain.rawValue, value: "knuth")])
        _ = Self.time("smart group eval") { _ = entries.filter { g.matches($0, context: SmartContext()) } }
        _ = Self.time("field groups (Author)") { for e in entries { _ = FieldGroups.values(of: "Author", in: e) } }
        _ = Self.time("crossrefParent × 200") { for e in entries.prefix(200) { _ = lib.crossrefParent(of: e) } }
        _ = Self.time("entry(citeKey:) × 200") { for e in entries.prefix(200) { _ = lib.entry(citeKey: e.citeKey) } }
        _ = Self.time("citeKeys") { _ = lib.citeKeys }
        _ = Self.time("macroResolver") { _ = lib.macroResolver }
        _ = Self.time("staticGroups decode") { _ = lib.staticGroups }
        _ = Self.time("bibTeX export 500") { _ = ReferenceExporter.bibTeX(Array(entries.prefix(500)), from: lib) }
        _ = Self.time("TemplateDocument init 2000") { _ = TemplateDocument(entries: Array(entries.prefix(2000)), library: lib, fileURL: nil) }
        _ = Self.time("generate 50 keys") { var l = lib; for e in entries.prefix(50) { let keys = l.citeKeys; l.updateEntry(id: e.id) { $0.citeKey = CiteKeyGenerator().generate(for: $0, existingKeys: keys) } } }
        _ = Self.time("duplicates") { _ = DuplicateFinder.findDuplicates(in: entries) }
        _ = Self.time("sort by normalized title") { _ = entries.sorted { BibQuery.normalize($0.title()) < BibQuery.normalize($1.title()) } }
    }
}
