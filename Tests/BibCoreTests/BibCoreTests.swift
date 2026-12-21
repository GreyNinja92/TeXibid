import Foundation
import Testing
@testable import BibCore

func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "bib", subdirectory: "Fixtures"))
    return BibParser.decode(try Data(contentsOf: url))
}

@Suite struct ParserTests {
    @Test func parsesBasicEntry() throws {
        let r = BibParser.parse("""
        @Article{knuth84,
          author = {Donald E. Knuth},
          title = "Literate {P}rogramming",
          journal = cj, year = 1984, month = feb,
        }
        """)
        #expect(r.issues.isEmpty)
        let e = try #require(r.library.entries.first)
        #expect(e.type == "Article")
        #expect(e.citeKey == "knuth84")
        #expect(e.string("title") == "Literate {P}rogramming")
        #expect(e.value("year") == BibValue(parts: [.number("1984")]))
        #expect(e.value("journal") == BibValue(parts: [.macro("cj")]))
        #expect(e.string("month") == "February")
    }

    @Test func stringMacrosAndConcatenation() throws {
        let r = BibParser.parse("""
        @string{acm = "ACM"}
        @string{cacm = acm # " Comms"}
        @misc{x, howpublished = cacm # { 12}}
        """)
        let lib = r.library
        let e = try #require(lib.entries.first)
        #expect(e.string("howpublished", macros: lib.macroResolver) == "ACM Comms 12")
    }

    @Test func parenthesisDelimitersAndNestedBraces() throws {
        let r = BibParser.parse("@book(k1, title = {A {Nested {Deep}} Title}, note = \"say {\"}hi{\"}\")")
        #expect(r.issues.isEmpty)
        let e = try #require(r.library.entries.first)
        #expect(e.string("title") == "A {Nested {Deep}} Title")
        #expect(e.string("note") == "say {\"}hi{\"}")
    }

    @Test func recoversFromBrokenEntryAndKeepsText() throws {
        let text = """
        @article{good1, title = {One}}

        @article{broken, title = {Missing close brace
        @article{good2, title = {Two}}
        """
        let r = BibParser.parse(text)
        #expect(r.issues.count == 1)
        #expect(r.library.entries.map(\.citeKey) == ["good1", "good2"])
        // Nothing is lost: the broken chunk survives a save.
        #expect(BibWriter.write(r.library).contains("@article{broken, title = {Missing close brace"))
    }

    @Test func commentsAndPreamble() throws {
        let r = BibParser.parse(try fixture("preamble"))
        #expect(r.issues.isEmpty, "\(r.issues)")
        #expect(r.library.preamble != nil)
    }

    @Test(arguments: ["tugboat", "grosse-eric", "preamble"])
    func roundTripsFixturesExactly(_ name: String) throws {
        let text = try fixture(name)
        let r = BibParser.parse(text)
        let out = BibWriter.write(r.library)
        let trimmed = text.hasSuffix("\n") ? text : text + "\n"
        #expect(out == trimmed)
    }

    @Test func parsesLargeFixture() throws {
        let r = BibParser.parse(try fixture("tugboat"))
        #expect(r.library.entryCount == 2315)
        #expect(r.issues.isEmpty, "\(r.issues.prefix(5))")
    }
}

@Suite struct WriterTests {
    @Test func editedEntryIsReserializedOthersUntouched() throws {
        let text = "@article{a,title={A}}\n\n@article{b,   title = {B}}\n"
        var lib = BibParser.parse(text).library
        let id = lib.entries[0].id
        lib.updateEntry(id: id) { $0.set("year", string: "2020") }
        let out = BibWriter.write(lib)
        #expect(out == "@article{a,\n  title = {A},\n  year  = {2020}\n}\n\n@article{b,   title = {B}}\n")
    }

    @Test func newEntriesGoBeforeGroupComments() throws {
        let text = "@article{a,title={A}}\n\n@comment{BibDesk Static Groups{\n<plist/>}}\n"
        var lib = BibParser.parse(text).library
        lib.add([BibEntry(type: "book", citeKey: "new", fields: [BibField(name: "title", value: BibValue("N"))])])
        let out = BibWriter.write(lib)
        let newPos = try #require(out.range(of: "@book{new"))
        let groupPos = try #require(out.range(of: "@comment"))
        #expect(newPos.lowerBound < groupPos.lowerBound)
        #expect(BibParser.parse(out).library.entryCount == 2)
    }

    @Test func capitalizedFieldNames() {
        #expect(BibWriter.formatName("date-added", .capitalized) == "Date-Added")
        #expect(BibWriter.formatName("BDSK-FILE-1", .capitalized) == "Bdsk-File-1")
    }

    @Test func complexValuesRoundTripThroughEditor() throws {
        let v = BibValue(parts: [.macro("jan"), .literal(" 1")])
        #expect(v.isComplex)
        #expect(v.editingText == "jan # { 1}")
        #expect(BibValue.fromEditingText(v.editingText, asExpression: true) == v)
        #expect(BibValue.fromEditingText("plain # text", asExpression: false) == BibValue("plain # text"))
    }
}

@Suite struct TeXTests {
    @Test(arguments: [
        (#"G{\"o}del"#, "Gödel"),
        (#"Erd\H{o}s"#, "Erdős"),
        (#"\'{E}cole"#, "École"),
        (#"Stra{\ss}e"#, "Straße"),
        (#"{\AA}ngstr{\"o}m"#, "Ångström"),
        (#"pages 1--10"#, "pages 1–10"),
        (#"A---B"#, "A—B"),
        (#"\emph{very} {\bf bold}"#, "very bold"),
        (#"$\alpha$-helix"#, "α-helix"),
        (#"Na\"{\i}ve"#, "Naïve"),
        (#"\v{C}ech"#, "Čech"),
        (#"50\% of \LaTeX"#, "50% of LaTeX"),
        (#"``quoted''"#, "“quoted”"),
    ])
    func toUnicode(_ input: String, _ expected: String) {
        #expect(TeX.toUnicode(input) == expected)
    }

    @Test func toASCII() {
        #expect(TeX.toASCII(#"G{\"o}del Stra{\ss}e"#) == "Godel Strasse")
    }
}

@Suite struct NameTests {
    @Test func firstVonLast() throws {
        let n = try #require(BibNameParser.parseName("Ludwig van Beethoven"))
        #expect(n.first == "Ludwig")
        #expect(n.von == "van")
        #expect(n.last == "Beethoven")
    }

    @Test func vonLastCommaFirst() throws {
        let n = try #require(BibNameParser.parseName("de la Fontaine, Jean"))
        #expect(n.von == "de la")
        #expect(n.last == "Fontaine")
        #expect(n.first == "Jean")
    }

    @Test func jrForm() throws {
        let n = try #require(BibNameParser.parseName("King, Jr, Martin Luther"))
        #expect(n.last == "King")
        #expect(n.jr == "Jr")
        #expect(n.first == "Martin Luther")
        #expect(n.abbreviated == "King, Jr, M. L.")
    }

    @Test func bracedCorporateName() throws {
        let names = BibNameParser.parseList("{Barnes and Noble} and Smith, John and others")
        #expect(names.count == 3)
        #expect(names[0].last == "{Barnes and Noble}")
        #expect(names[0].lastName == "Barnes and Noble")
        #expect(names[2].isOthers)
    }

    @Test func accentedVonIsUppercaseAware() throws {
        let n = try #require(BibNameParser.parseName(#"Kurt G{\"o}del"#))
        #expect(n.last == #"G{\"o}del"#)
        #expect(n.plainLastName == "Gödel")
        let m = try #require(BibNameParser.parseName(#"Jean {\'e}tienne Martin"#))
        #expect(m.von == #"{\'e}tienne"#)
    }

    @Test func initials() throws {
        #expect(BibNameParser.parseName("Jean-Paul Sartre")?.initials == "J.-P.")
    }
}

@Suite struct CiteKeyTests {
    let entry = BibEntry(type: "article", citeKey: "", fields: [
        BibField(name: "author", value: BibValue(#"Kurt G{\"o}del and Alan Turing and others"#)),
        BibField(name: "title", value: BibValue("On Formally Undecidable Propositions")),
        BibField(name: "year", value: BibValue("1931")),
        BibField(name: "month", value: BibValue(parts: [.macro("mar")])),
    ])

    @Test func defaultFormat() {
        let g = CiteKeyGenerator()
        #expect(g.generate(for: entry, existingKeys: []) == "Godel:1931")
        #expect(g.generate(for: entry, existingKeys: ["Godel:1931"]) == "Godel:1931a")
        #expect(g.generate(for: entry, existingKeys: ["Godel:1931", "Godel:1931a"]) == "Godel:1931b")
    }

    @Test(arguments: [
        ("%a2", "GodelTuring"),
        ("%a[-][+]1", "Godel+"),
        ("%A1", "Godel.K"),
        ("%y%m", "3103"),
        ("%T[3]2", "FormallyUndecidable"),
        ("%t5", "OnFor"),
        ("%f{journal}x", "x"),
        ("%a1%Y%u2", "Godel1931aa"),
    ])
    func formats(_ format: String, _ expected: String) {
        #expect(CiteKeyGenerator(format: format).generate(for: entry, existingKeys: []) == expected)
    }

    @Test func lowercaseOption() {
        #expect(CiteKeyGenerator(format: "%a1%Y", lowercase: true).generate(for: entry, existingKeys: []) == "godel1931")
    }

    @Test func emptyFormatNeverYieldsEmptyKey() {
        let e = BibEntry(type: "misc", citeKey: "")
        #expect(!CiteKeyGenerator(format: "%a1").generate(for: e, existingKeys: []).isEmpty)
    }
}

@Suite struct LinkedFileTests {
    @Test func bibDeskEncodingRoundTrips() throws {
        let encoded = LinkedFileCodec.encodeBibDesk(relativePath: "papers/knuth.pdf", fileURL: nil)
        #expect(encoded.hasPrefix("YnBsaXN0"))
        let (rel, _) = LinkedFileCodec.decodeBibDesk(encoded)
        #expect(rel == "papers/knuth.pdf")
    }

    @Test func decodesKeyedArchive() throws {
        // BibDesk can also store an NSKeyedArchiver archive of a dictionary.
        let dict: NSDictionary = ["relativePath": "a/b.pdf"]
        let data = try NSKeyedArchiver.archivedData(withRootObject: dict, requiringSecureCoding: false)
        let (rel, _) = LinkedFileCodec.decodeBibDesk(data.base64EncodedString())
        #expect(rel == "a/b.pdf")
    }

    @Test func jabRefFileField() {
        #expect(LinkedFileCodec.parseJabRef(":papers/a.pdf:PDF;Slides:talk.key:Keynote") == ["papers/a.pdf", "talk.key"])
        #expect(LinkedFileCodec.parseJabRef("papers/plain.pdf") == ["papers/plain.pdf"])
        #expect(LinkedFileCodec.parseJabRef(#":C\:\\x.pdf:PDF"#) == [#"C:\x.pdf"#])
    }

    @Test func relativePaths() {
        let base = URL(fileURLWithPath: "/Users/me/thesis")
        #expect(LinkedFileCodec.relativePath(for: URL(fileURLWithPath: "/Users/me/thesis/pdf/a.pdf"), from: base) == "pdf/a.pdf")
        #expect(LinkedFileCodec.relativePath(for: URL(fileURLWithPath: "/Users/me/papers/a.pdf"), from: base) == "../papers/a.pdf")
    }

    @Test func attachAndRemoveRenumbers() throws {
        var e = BibEntry(type: "misc", citeKey: "k")
        e.attachFile(URL(fileURLWithPath: "/tmp/one.pdf"), relativeTo: URL(fileURLWithPath: "/tmp"))
        e.attachFile(URL(fileURLWithPath: "/tmp/two.pdf"), relativeTo: URL(fileURLWithPath: "/tmp"))
        #expect(e.linkedFiles.map(\.relativePath) == ["one.pdf", "two.pdf"])
        e.removeLinkedFile(e.linkedFiles[0])
        #expect(e.linkedFiles.map(\.relativePath) == ["two.pdf"])
        #expect(e.hasField("Bdsk-File-1"))
        #expect(!e.hasField("Bdsk-File-2"))
    }

    @Test func linkedURLs() {
        let e = BibEntry(type: "misc", citeKey: "k", fields: [
            BibField(name: "doi", value: BibValue("https://doi.org/10.1000/xyz")),
            BibField(name: "eprint", value: BibValue("1706.03762")),
            BibField(name: "archivePrefix", value: BibValue("arXiv")),
        ])
        #expect(e.linkedURLs.map(\.absoluteString) == ["https://doi.org/10.1000/xyz", "https://arxiv.org/abs/1706.03762"])
    }
}

@Suite struct GroupTests {
    @Test func staticGroupsRoundTrip() throws {
        var lib = BibLibrary()
        lib.staticGroups = [StaticGroup(name: "To {read} <soon> @home", keys: ["a", "b"])]
        let text = BibWriter.write(lib)
        #expect(text.contains("%7Bread%7D"))
        let reparsed = BibParser.parse(text).library
        #expect(reparsed.staticGroups == [StaticGroup(name: "To {read} <soon> @home", keys: ["a", "b"])])
    }

    @Test func renameKeyUpdatesGroups() {
        var lib = BibLibrary()
        lib.staticGroups = [StaticGroup(name: "G", keys: ["old", "x"])]
        lib.renameCiteKeyInGroups(from: "old", to: "new")
        #expect(lib.staticGroups[0].keys == ["new", "x"])
    }

    @Test func removingAllGroupsRemovesComment() {
        var lib = BibLibrary()
        lib.staticGroups = [StaticGroup(name: "G", keys: ["a"])]
        lib.staticGroups = []
        #expect(!BibWriter.write(lib).contains("@comment"))
    }
}

@Suite struct SearchTests {
    let e = BibEntry(type: "article", citeKey: "godel31", fields: [
        BibField(name: "author", value: BibValue(#"Kurt G{\"o}del"#)),
        BibField(name: "title", value: BibValue("Undecidable Propositions")),
        BibField(name: "year", value: BibValue("1931")),
    ])

    @Test(arguments: [
        ("godel", true), ("Gödel 1931", true), ("author:godel", true), ("title:godel", false),
        ("\"undecidable prop\"", true), ("-1931", false), ("y:1931 t:undec", true), ("key:godel31", true),
    ])
    func query(_ q: String, _ expected: Bool) {
        #expect(SearchableEntry(e).matches(BibQuery(q)) == expected)
    }

    @Test func duplicates() {
        let a = BibEntry(type: "article", citeKey: "a", fields: [BibField(name: "doi", value: BibValue("10.1/X"))])
        let b = BibEntry(type: "article", citeKey: "b", fields: [BibField(name: "doi", value: BibValue("https://doi.org/10.1/x"))])
        let c = BibEntry(type: "article", citeKey: "c", fields: [BibField(name: "title", value: BibValue("Something Long Enough")), BibField(name: "year", value: BibValue("2000"))])
        let d = BibEntry(type: "misc", citeKey: "d", fields: [BibField(name: "title", value: BibValue("{S}omething long enough")), BibField(name: "year", value: BibValue("2000"))])
        let groups = DuplicateFinder.findDuplicates(in: [a, b, c, d])
        #expect(Set(groups.map(Set.init)) == [Set([a.id, b.id]), Set([c.id, d.id])])
    }
}

@Suite struct ImporterTests {
    @Test func detectsIdentifiers() {
        let text = "See doi:10.1093/comjnl/27.2.97. and arXiv:1706.03762v5, plus https://arxiv.org/abs/hep-th/9901001"
        #expect(ReferenceIdentifier.detectAll(in: text) == [
            .doi("10.1093/comjnl/27.2.97"), .arXiv("1706.03762"), .arXiv("hep-th/9901001"),
        ])
    }

    @Test func cleansCrossrefQuirks() throws {
        var e = try #require(BibParser.parseEntries("@Article{K, DOI={10.1/x}, pages={97–111}, url={http://dx.doi.org/10.1/x}, month=Sept}").entries.first)
        ReferenceFetcher.clean(&e)
        #expect(e.string("pages") == "97--111")
        #expect(e.field("doi")?.name == "doi")
        #expect(e.string("url") == "https://doi.org/10.1/x")
        #expect(e.type == "article")
        #expect(e.value("month") == BibValue(parts: [.macro("sep")]))
    }
}

@Suite struct FieldCaseTests {
    @Test func newFieldsMatchEntryStyle() {
        var lower = BibEntry(type: "article", citeKey: "a", fields: [BibField(name: "title", value: BibValue("T"))])
        lower.set("Date-Modified", string: "x")
        #expect(lower.fields.last?.name == "date-modified")

        var caps = BibEntry(type: "article", citeKey: "a", fields: [BibField(name: "Title", value: BibValue("T")), BibField(name: "Date-Added", value: BibValue("d"))])
        caps.set("bdsk-file-1", string: "x")
        #expect(caps.fields.last?.name == "Bdsk-File-1")

        var upper = BibEntry(type: "article", citeKey: "a", fields: [BibField(name: "TITLE", value: BibValue("T"))])
        upper.set("year", string: "1")
        #expect(upper.fields.last?.name == "YEAR")
    }
}

/// Hits doi.org, arxiv.org and api.crossref.org. Run with BIBCORE_NETWORK_TESTS=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BIBCORE_NETWORK_TESTS"] != nil))
struct NetworkTests {
    @Test func fetchesDOI() async throws {
        let e = try await ReferenceFetcher().fetch(.doi("10.1093/comjnl/27.2.97"))
        #expect(e.title() == "Literate Programming")
        #expect(e.string("pages") == "97--111")
    }

    @Test func fetchesArXiv() async throws {
        let e = try await ReferenceFetcher().fetch(.arXiv("1706.03762"))
        #expect(e.title() == "Attention Is All You Need")
        #expect(e.string("eprint") == "1706.03762")
    }

    @Test func searchesCrossref() async throws {
        let hits = try await ReferenceFetcher().searchCrossref("Knuth literate programming 1984")
        #expect(hits.contains { $0.doi.lowercased() == "10.1093/comjnl/27.2.97" })
    }

    @Test func searchServers() async throws {
        let c = SearchClient()
        let pubmed = try await c.search(SearchServerInfo.defaults[0], query: "crispr cas9 review", count: 3)
        #expect(pubmed.entries.count == 3)
        #expect(pubmed.entries.allSatisfy { $0.string("pmid") != nil && $0.string("title") != nil })
        let arxiv = try await c.search(SearchServerInfo.defaults[1], query: "attention is all you need", count: 3)
        #expect(arxiv.entries.contains { $0.string("eprint") == "1706.03762" })
        let crossref = try await c.search(SearchServerInfo.defaults[2], query: "Knuth literate programming", count: 5)
        #expect(crossref.entries.contains { $0.string("doi")?.lowercased() == "10.1093/comjnl/27.2.97" })
        let loc = try await c.search(SearchServerInfo.defaults[4], query: "lamport latex", count: 3)
        #expect(!loc.entries.isEmpty)
        #expect(loc.total > 0)
    }
}


@Suite struct IndexTests {
    @Test func keyIndexFollowsEdits() {
        var lib = BibParser.parse("@article{a, title={1}}\n@article{b, title={2}}\n@article{A, title={dup}}").library
        #expect(lib.entry(citeKey: "a")?.string("title") == "1")
        let first = lib.entries[0].id
        lib.updateEntry(id: first) { $0.citeKey = "z" }
        #expect(lib.entry(citeKey: "z")?.id == first)
        #expect(lib.entry(citeKey: "a")?.string("title") == "dup")   // the other "A" takes over
        lib.removeEntries(ids: [first])
        #expect(lib.entry(citeKey: "z") == nil)
        lib.add([BibEntry(type: "misc", citeKey: "new")])
        #expect(lib.entry(citeKey: "NEW") != nil)
    }
}
