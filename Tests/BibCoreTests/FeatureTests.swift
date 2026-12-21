import Foundation
import AppKit
import Testing
@testable import BibCore

@Suite struct CrossrefTests {
    let text = """
    @inproceedings{child, author = {A. Author}, title = {Paper}, crossref = {proc}}
    @proceedings{proc, title = {Proceedings of Things}, booktitle = {Proceedings of Things}, year = 2020, publisher = {ACM}, cites = {x}}
    """

    @Test func inheritsEmptyFields() throws {
        let lib = BibParser.parse(text).library
        let child = try #require(lib.entry(citeKey: "child"))
        let (resolved, inherited) = lib.resolvingCrossref(child)
        #expect(resolved.string("year") == "2020")
        #expect(resolved.string("booktitle") == "Proceedings of Things")
        #expect(resolved.string("title") == "Paper")      // own field wins
        #expect(!inherited.contains("title"))
        #expect(resolved.string("cites") == nil)         // citation fields never inherit
        #expect(lib.crossrefChildren(of: lib.entry(citeKey: "proc")!).map(\.citeKey) == ["child"])
    }

    @Test func sortsParentsAfterChildren() {
        var lib = BibParser.parse("""
        @proceedings{proc, title = {P}}

        @inproceedings{child, crossref = {proc}}
        """).library
        #expect(lib.needsCrossrefSort)
        lib.sortForCrossrefs()
        #expect(lib.entries.map(\.citeKey) == ["child", "proc"])
        #expect(!lib.needsCrossrefSort)
    }

    @Test func incompleteEntriesConsiderCrossref() {
        let lib = BibParser.parse(text + "\n@article{bad, title = {No author}}").library
        #expect(lib.incompleteEntries().map(\.citeKey) == ["bad"])
    }
}

@Suite struct MacroAndInfoTests {
    @Test func setAndRenameMacros() throws {
        var lib = BibParser.parse("@string{acm = {ACM}}\n@article{a, journal = acm}").library
        lib.setMacro("ieee", value: BibValue("IEEE"))
        #expect(lib.stringMacros.map(\.name) == ["acm", "ieee"])
        lib.renameMacro("acm", to: "ACMpress")
        #expect(lib.entries[0].value("journal") == BibValue(parts: [.macro("ACMpress")]))
        #expect(lib.macroResolver.resolve("acmpress") == "ACM")
        lib.setMacro("ieee", value: nil)
        #expect(lib.stringMacros.count == 1)
    }

    @Test func documentInfoIsNotAPublication() {
        var lib = BibParser.parse("@bibdesk_info{document_info, project = {Thesis}}\n@article{a, title = {T}}").library
        #expect(lib.entries.map(\.citeKey) == ["a"])
        #expect(lib.documentInfo("project") == "Thesis")
        lib.setDocumentInfo([BibField(name: "Project", value: BibValue("Book")), BibField(name: "owner", value: BibValue("me"))])
        let re = BibParser.parse(BibWriter.write(lib)).library
        #expect(re.documentInfo("project") == "Book")
        #expect(re.documentInfo("owner") == "me")
        #expect(re.entryCount == 1)
    }

    @Test func preamble() {
        var lib = BibLibrary()
        lib.setPreamble("\\newcommand{\\noop}[1]{}")
        #expect(BibWriter.write(lib).contains("@preamble{{\\newcommand{\\noop}[1]{}}}"))
        lib.setPreamble(nil)
        #expect(lib.preamble == nil)
    }

    @Test func auxFile() {
        let aux = "\\citation{knuth84,lamport94}\n\\citation{knuth84}\n\\abx@aux@cite{0}{godel31}\n\\citation{*}"
        #expect(AuxFile.citedKeys(in: aux) == ["knuth84", "lamport94", "godel31"])
    }
}

@Suite struct SmartGroupTests {
    let entry = BibEntry(type: "article", citeKey: "knuth84", fields: [
        BibField(name: "author", value: BibValue("Donald E. Knuth and Leslie Lamport")),
        BibField(name: "title", value: BibValue("Literate Programming")),
        BibField(name: "year", value: BibValue("1984")),
        BibField(name: "keywords", value: BibValue("tex, programming")),
        BibField(name: "Read", value: BibValue("1")),
        BibField(name: "Rating", value: BibValue("4")),
        BibField(name: "Date-Added", value: BibValue("2026-12-20 10:00:00 +0000")),
        BibField(name: "Bdsk-File-1", value: BibValue(LinkedFileCodec.encodeBibDesk(relativePath: "papers/knuth.pdf", fileURL: nil))),
    ])
    var ctx: SmartContext {
        SmartContext(now: BibSpecialFields.date(from: "2026-12-21 12:00:00 +0000")!, calendar: { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }())
    }

    func check(_ key: String, _ cmp: Int, _ value: String) -> Bool {
        SmartCondition(key: key, comparison: cmp, value: value).matches(entry, context: ctx)
    }

    @Test func stringComparisons() {
        typealias S = SmartCondition.StringComparison
        #expect(check("Title", S.contain.rawValue, "literate"))
        #expect(!check("Title", S.notContain.rawValue, "literate"))
        #expect(check("Title", S.startWith.rawValue, "lit"))
        #expect(check("Title", S.endWith.rawValue, "programming"))
        #expect(check("Year", S.equal.rawValue, "1984"))
        #expect(check("Year", S.larger.rawValue, "1980"))
        #expect(check("Author", S.groupContain.rawValue, "Lamport, Leslie"))
        #expect(check("Keywords", S.groupContain.rawValue, "tex"))
        #expect(!check("Keywords", S.groupContain.rawValue, "te"))
        #expect(check("Any Field", S.contain.rawValue, "lamport"))
        #expect(check("Cite Key", S.equal.rawValue, "knuth84"))
        #expect(check("BibTeX Type", S.equal.rawValue, "article"))
    }

    @Test func typedComparisons() {
        typealias S = SmartCondition.StringComparison
        typealias A = SmartCondition.AttachmentComparison
        typealias D = SmartCondition.DateComparison
        #expect(check("Read", S.equal.rawValue, "1"))
        #expect(check("Rating", S.larger.rawValue, "3"))
        #expect(!check("Rating", S.smaller.rawValue, "3"))
        #expect(check("Local File", A.countEqual.rawValue, "1"))
        #expect(check("Local File", A.endWith.rawValue, ".pdf"))
        #expect(check("Remote URL", A.countEqual.rawValue, "0"))
        #expect(check("Date-Added", D.yesterday.rawValue, ""))
        #expect(check("Date-Added", D.inLast.rawValue, "2 1"))
        #expect(!check("Date-Added", D.inLast.rawValue, "1 1"))
        #expect(check("Date-Added", D.notInLast.rawValue, "1 1"))
        #expect(check("Date-Added", D.thisWeek.rawValue, ""))
        #expect(check("Date-Added", D.afterDate.rawValue, "2026-12-01 00:00:00 +0000"))
        #expect(check("Date-Added", D.inDateRange.rawValue, "2026-12-01 00:00:00 +0000 to 2026-12-31 00:00:00 +0000"))
    }

    @Test func conjunctionAndRoundTrip() throws {
        let g = SmartGroup(name: "Good {TeX}", conditions: [
            SmartCondition(key: "Keywords", comparison: SmartCondition.StringComparison.contain.rawValue, value: "tex"),
            SmartCondition(key: "Rating", comparison: SmartCondition.StringComparison.larger.rawValue, value: "4"),
        ], conjunction: .or)
        #expect(g.matches(entry, context: ctx))
        var and = g; and.conjunction = .and
        #expect(!and.matches(entry, context: ctx))

        var lib = BibLibrary()
        lib.smartGroups = [g]
        let re = BibParser.parse(BibWriter.write(lib)).library
        #expect(re.smartGroups == [g])
        #expect(re.smartGroups[0].conjunction == .or)
    }

    @Test func readsBibDeskSmartGroupComment() {
        let text = """
        @comment{BibDesk Smart Groups{
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <array>
        	<dict>
        		<key>conditions</key>
        		<array>
        			<dict>
        				<key>comparison</key>
        				<integer>2</integer>
        				<key>key</key>
        				<string>AllFields</string>
        				<key>value</key>
        				<string>knuth</string>
        				<key>version</key>
        				<string>1</string>
        			</dict>
        		</array>
        		<key>conjunction</key>
        		<integer>0</integer>
        		<key>group name</key>
        		<string>Knuth</string>
        	</dict>
        </array>
        </plist>
        }}
        """
        let groups = BibParser.parse(text).library.smartGroups
        #expect(groups.count == 1)
        #expect(groups[0].conditions[0].key == "Any Field")
        #expect(groups[0].matches(entry, context: ctx))
    }

    @Test func fieldGroupValuesAndEditing() {
        #expect(FieldGroups.values(of: "Author", in: entry) == ["Knuth, Donald E.", "Lamport, Leslie"])
        #expect(FieldGroups.values(of: "Keywords", in: entry) == ["tex", "programming"])
        #expect(FieldGroups.values(of: "Year", in: entry) == ["1984"])
        var e = entry
        FieldGroups.add("literate", to: "Keywords", in: &e)
        #expect(e.string("keywords") == "tex, programming, literate")
        FieldGroups.remove("tex", from: "Keywords", in: &e)
        #expect(e.string("keywords") == "programming, literate")
        FieldGroups.remove("Lamport, Leslie", from: "Author", in: &e)
        #expect(e.string("author") == "Donald E. Knuth")
    }
}

@Suite struct FormatParserTests {
    let entry = BibEntry(type: "article", citeKey: "Godel:1931", fields: [
        BibField(name: "author", value: BibValue(#"Kurt G{\"o}del"#)),
        BibField(name: "title", value: BibValue("On Formally Undecidable Propositions")),
        BibField(name: "year", value: BibValue("1931")),
        BibField(name: "keywords", value: BibValue("logic, incompleteness")),
        BibField(name: "journal", value: BibValue("Monatshefte f{\\\"u}r Mathematik")),
        BibField(name: "read", value: BibValue("1")),
    ])

    func local(_ f: String, file: String = "/tmp/scan 01.PDF", taken: Set<String> = []) -> String {
        FormatParser(format: f, purpose: .localFile).evaluate(
            for: entry, context: .init(originalFile: URL(fileURLWithPath: file), documentURL: URL(fileURLWithPath: "/x/thesis.bib"), documentInfo: ["project": "PhD"])
        ) { taken.contains($0) }
    }

    @Test func autoFilePresets() {
        #expect(local("%l%n0%e") == "scan 01.PDF")
        #expect(local("%l%n0%e", taken: ["scan 01.PDF"]) == "scan 011.PDF")
        #expect(local("%a1/%Y%u0%e") == "Gödel/1931.PDF")
        #expect(local("%a1/%T5%n0%e") == "Gödel/On Formally Undecidable Propositions.PDF")
    }

    @Test func otherSpecifiers() {
        #expect(local("%L") == "scan 01.PDF")
        #expect(local("%E") == "PDF")
        #expect(local("%b") == "thesis")
        #expect(local("%k[-][+]") == "logic+incompleteness")
        #expect(local("%f{Cite Key}") == "Godel1931")   // ":" is not allowed in file names
        #expect(local("%c{Journal}") == "MM")
        #expect(local("%s{Read}[read][unread]") == "read")
        #expect(local("%i{Project}") == "PhD")
        #expect(local("%w{Title}[ ][-][_]2") == "On_Formally")
        #expect(local("%d4").count == 4)
    }

    @Test func autoFilerUsesFolderAndAvoidsCollisions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("autofile-\(UUID())")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Gödel"), withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent("Gödel/1931.pdf"))
        let src = dir.appendingPathComponent("download.pdf")
        try Data("x".utf8).write(to: src)
        let filer = AutoFiler(papersFolder: dir, format: "%a1/%Y%u0%e")
        let dest = filer.destination(for: src, entry: entry, documentURL: nil)
        #expect(dest.lastPathComponent == "1931a.pdf")
        let moved = try AutoFiler.move(src, to: dest)
        #expect(FileManager.default.fileExists(atPath: moved.path))
    }
}

@Suite struct ImportFormatTests {
    @Test func detectsFormats() {
        #expect(ReferenceFormat.detect("@article{a,title={T}}") == .bibtex)
        #expect(ReferenceFormat.detect("TY  - JOUR\nTI  - T\nER  - ") == .ris)
        #expect(ReferenceFormat.detect("PMID- 123\nTI  - T") == .medline)
        #expect(ReferenceFormat.detect("%0 Journal Article\n%T Title") == .refer)
        #expect(ReferenceFormat.detect("FN Clarivate Analytics Web of Science\nVR 1.0\nPT J\nAU X") == .webOfScience)
        #expect(ReferenceFormat.detect(#"[{"type":"article-journal","title":"T"}]"#) == .cslJSON)
        #expect(ReferenceFormat.detect("<html><head><meta name=\"citation_title\" content=\"T\"></head></html>") == .html)
    }

    @Test func ris() throws {
        let ris = """
        TY  - JOUR
        AU  - Knuth, Donald E.
        AU  - Lamport, Leslie
        TI  - Literate Programming
        T2  - The Computer Journal
        PY  - 1984/02/01/
        VL  - 27
        IS  - 2
        SP  - 97
        EP  - 111
        DO  - 10.1093/comjnl/27.2.97
        KW  - tex
        KW  - programming
        ER  -

        TY  - BOOK
        AU  - Lamport, Leslie
        TI  - LaTeX
        PB  - Addison-Wesley
        PY  - 1994
        ER  -
        """
        let es = ReferenceImporter.parse(ris)
        #expect(es.count == 2)
        let e = es[0]
        #expect(e.type == "article")
        #expect(e.string("author") == "Knuth, Donald E. and Lamport, Leslie")
        #expect(e.string("journal") == "The Computer Journal")
        #expect(e.string("pages") == "97--111")
        #expect(e.string("year") == "1984")
        #expect(e.value("month") == BibValue(parts: [.macro("feb")]))
        #expect(e.string("doi") == "10.1093/comjnl/27.2.97")
        #expect(e.string("keywords") == "tex, programming")
        #expect(es[1].type == "book")
        #expect(es[1].string("publisher") == "Addison-Wesley")

        // Export back to RIS and re-import.
        var keyed = e; keyed.citeKey = "Knuth:1984"
        let out = ReferenceExporter.ris(keyed)
        #expect(out.contains("TY  - JOUR"))
        #expect(out.contains("SP  - 97"))
        #expect(out.contains("EP  - 111"))
        let back = try #require(ReferenceImporter.parse(out).first)
        #expect(back.string("journal") == "The Computer Journal")
        #expect(back.string("author") == e.string("author"))
    }

    @Test func medline() throws {
        let nbib = """
        PMID- 30382198
        TI  - CRISPR-Cas9: a review of the
              technique.
        FAU - Smith, John A
        AU  - Smith JA
        FAU - Doe, Jane
        AU  - Doe J
        TA  - Nat Rev
        JT  - Nature Reviews Genetics
        DP  - 2018 Nov 12
        VI  - 19
        IP  - 11
        PG  - 701-712
        AB  - An abstract.
        AID - 10.1038/s41576-018-0059-1 [doi]
        PT  - Journal Article
        PT  - Review
        MH  - *Gene Editing
        """
        let e = try #require(ReferenceImporter.parse(nbib).first)
        #expect(e.type == "article")
        #expect(e.string("title") == "CRISPR-Cas9: a review of the technique.")
        #expect(e.string("author") == "Smith, John A and Doe, Jane")
        #expect(e.string("journal") == "Nature Reviews Genetics")
        #expect(e.string("pages") == "701--712")
        #expect(e.string("year") == "2018")
        #expect(e.value("month") == BibValue(parts: [.macro("nov")]))
        #expect(e.string("doi") == "10.1038/s41576-018-0059-1")
        #expect(e.string("pmid") == "30382198")
        #expect(e.keywords == ["Gene Editing"])
    }

    @Test func refer() throws {
        let e = try #require(ReferenceImporter.parse("""
        %0 Journal Article
        %A Knuth, Donald E.
        %T Literate Programming
        %J The Computer Journal
        %D 1984
        %P 97-111
        %V 27
        """).first)
        #expect(e.type == "article")
        #expect(e.string("journal") == "The Computer Journal")
        #expect(e.string("pages") == "97--111")
        #expect(e.string("volume") == "27")
        #expect(ReferenceExporter.refer([e]).contains("%0 Journal Article"))
    }

    @Test func webOfScience() throws {
        let e = try #require(ReferenceImporter.parse("""
        FN Clarivate Analytics Web of Science
        VR 1.0
        PT J
        AU Knuth, DE
           Lamport, L
        AF Knuth, Donald E.
           Lamport, Leslie
        TI Literate programming and
           other essays
        SO COMPUTER JOURNAL
        PY 1984
        VL 27
        BP 97
        EP 111
        DI 10.1093/comjnl/27.2.97
        DE literate programming; WEB
        UT WOS:000123
        ER

        EF
        """).first)
        #expect(e.type == "article")
        #expect(e.string("author") == "Knuth, Donald E. and Lamport, Leslie")
        #expect(e.string("title") == "Literate programming and other essays")
        #expect(e.string("journal") == "COMPUTER JOURNAL")
        #expect(e.string("pages") == "97--111")
        #expect(e.string("isi") == "WOS:000123")
        #expect(e.keywords == ["literate programming", "WEB"])
    }

    @Test func pubmedXML() throws {
        let xml = """
        <?xml version="1.0"?>
        <PubmedArticleSet><PubmedArticle><MedlineCitation><PMID>123</PMID><Article>
        <Journal><ISSN>1234-5678</ISSN><JournalIssue><Volume>5</Volume><Issue>2</Issue><PubDate><Year>2020</Year><Month>Mar</Month></PubDate></JournalIssue><Title>Journal of Things</Title></Journal>
        <ArticleTitle>Some <i>italic</i> finding.</ArticleTitle>
        <Pagination><MedlinePgn>10-20</MedlinePgn></Pagination>
        <Abstract><AbstractText Label="BACKGROUND">Why.</AbstractText><AbstractText Label="RESULTS">What.</AbstractText></Abstract>
        <AuthorList><Author><LastName>Smith</LastName><ForeName>John</ForeName></Author><Author><CollectiveName>The Consortium</CollectiveName></Author></AuthorList>
        </Article></MedlineCitation><PubmedData><ArticleIdList><ArticleId IdType="doi">10.1/abc</ArticleId></ArticleIdList></PubmedData></PubmedArticle></PubmedArticleSet>
        """
        let e = try #require(ReferenceImporter.parse(xml).first)
        #expect(e.string("title") == "Some italic finding")
        #expect(e.string("author") == "Smith, John and {The Consortium}")
        #expect(e.string("journal") == "Journal of Things")
        #expect(e.string("pages") == "10--20")
        #expect(e.string("doi") == "10.1/abc")
        #expect(e.string("abstract") == "BACKGROUND: Why.\n\nRESULTS: What.")
        #expect(e.value("month") == BibValue(parts: [.macro("mar")]))
    }

    @Test func modsRoundTrip() throws {
        var e = BibEntry(type: "article", citeKey: "k", fields: [
            BibField(name: "author", value: BibValue("Knuth, Donald E.")),
            BibField(name: "title", value: BibValue("Literate Programming")),
            BibField(name: "journal", value: BibValue("The Computer Journal")),
            BibField(name: "volume", value: BibValue("27")),
            BibField(name: "pages", value: BibValue("97--111")),
            BibField(name: "year", value: BibValue("1984")),
            BibField(name: "doi", value: BibValue("10.1093/comjnl/27.2.97")),
        ])
        e.citeKey = "Knuth:1984"
        let xml = ReferenceExporter.mods([e])
        let back = try #require(ReferenceImporter.parse(xml).first)
        #expect(back.type == "article")
        #expect(back.string("title") == "Literate Programming")
        #expect(back.string("author") == "Knuth, Donald E.")
        #expect(back.string("journal") == "The Computer Journal")
        #expect(back.string("pages") == "97--111")
        #expect(back.string("doi") == "10.1093/comjnl/27.2.97")
    }

    @Test func dublinCoreAndMARC() throws {
        let dc = try #require(ReferenceImporter.parse("""
        <oai_dc:dc xmlns:oai_dc="http://www.openarchives.org/OAI/2.0/oai_dc/" xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:title>A Thesis</dc:title><dc:creator>Doe, Jane</dc:creator><dc:date>2019-05-01</dc:date><dc:type>Thesis</dc:type>
        <dc:identifier>https://doi.org/10.5555/xyz</dc:identifier><dc:subject>physics</dc:subject></oai_dc:dc>
        """).first)
        #expect(dc.type == "phdthesis")
        #expect(dc.string("title") == "A Thesis")
        #expect(dc.string("year") == "2019")
        #expect(dc.string("doi") == "10.5555/xyz")

        let marc = try #require(ReferenceImporter.parse("""
        <record xmlns="http://www.loc.gov/MARC21/slim"><leader>00000cam a2200000 a 4500</leader>
        <datafield tag="020" ind1=" " ind2=" "><subfield code="a">0201529831</subfield></datafield>
        <datafield tag="100" ind1="1" ind2=" "><subfield code="a">Lamport, Leslie.</subfield></datafield>
        <datafield tag="245" ind1="1" ind2="0"><subfield code="a">LaTeX :</subfield><subfield code="b">a document preparation system /</subfield></datafield>
        <datafield tag="260" ind1=" " ind2=" "><subfield code="a">Reading, Mass. :</subfield><subfield code="b">Addison-Wesley,</subfield><subfield code="c">c1994.</subfield></datafield>
        </record>
        """).first)
        #expect(marc.type == "book")
        #expect(marc.string("author") == "Lamport, Leslie")
        #expect(marc.string("title") == "LaTeX: a document preparation system")
        #expect(marc.string("isbn") == "0201529831")
        #expect(marc.string("year") == "1994")
    }

    @Test func cslJSONRoundTrip() throws {
        let json = #"[{"id":"knuth84","type":"article-journal","title":"Literate Programming","author":[{"family":"Knuth","given":"Donald E."}],"container-title":"The Computer Journal","volume":"27","page":"97-111","DOI":"10.1093/comjnl/27.2.97","issued":{"date-parts":[[1984,2]]}}]"#
        let e = try #require(ReferenceImporter.parse(json).first)
        #expect(e.citeKey == "knuth84")
        #expect(e.type == "article")
        #expect(e.string("author") == "Knuth, Donald E.")
        #expect(e.string("journal") == "The Computer Journal")
        #expect(e.string("pages") == "97--111")
        let out = ReferenceExporter.cslJSON([e])
        let back = try #require(ReferenceImporter.parse(out).first)
        #expect(back.string("title") == "Literate Programming")
        #expect(back.string("year") == "1984")
    }

    @Test func webPageMetaTags() throws {
        let html = """
        <html><head>
        <meta name="citation_title" content="Deep Residual Learning &amp; Things">
        <meta name="citation_author" content="He, Kaiming"><meta name="citation_author" content="Zhang, Xiangyu">
        <meta name="citation_conference_title" content="CVPR">
        <meta name="citation_publication_date" content="2016/06/27">
        <meta name="citation_firstpage" content="770"><meta name="citation_lastpage" content="778">
        <meta name="citation_doi" content="10.1109/CVPR.2016.90">
        <meta name="citation_pdf_url" content="https://example.org/paper.pdf">
        </head></html>
        """
        let e = try #require(ReferenceImporter.parse(html, baseURL: URL(string: "https://example.org/abs"))).first
        #expect(e?.type == "inproceedings")
        #expect(e?.string("title") == "Deep Residual Learning \\& Things")
        #expect(e?.string("author") == "He, Kaiming and Zhang, Xiangyu")
        #expect(e?.string("booktitle") == "CVPR")
        #expect(e?.string("pages") == "770--778")
        #expect(e?.string("doi") == "10.1109/CVPR.2016.90")
        #expect(e?.string("url") == "https://example.org/abs")
    }

    @Test func coins() throws {
        let e = try #require(WebPageMetadata.coins("ctx_ver=Z39.88-2004&rft_val_fmt=info%3Aofi%2Ffmt%3Akev%3Amtx%3Ajournal&rft.atitle=Literate+Programming&rft.jtitle=The+Computer+Journal&rft.aulast=Knuth&rft.aufirst=Donald&rft.date=1984&rft.spage=97&rft.epage=111&rft_id=info%3Adoi%2F10.1093%2Fcomjnl%2F27.2.97"))
        #expect(e.type == "article")
        #expect(e.string("author") == "Knuth, Donald")
        #expect(e.string("pages") == "97--111")
        #expect(e.string("doi") == "10.1093/comjnl/27.2.97")
    }

    @Test func amsrefsAndMinimal() {
        let e = BibEntry(type: "article", citeKey: "k", fields: [
            BibField(name: "author", value: BibValue("Donald E. Knuth")),
            BibField(name: "title", value: BibValue("T")),
            BibField(name: "abstract", value: BibValue("long")),
            BibField(name: "Date-Added", value: BibValue("2026-01-01 00:00:00 +0000")),
        ])
        #expect(ReferenceExporter.amsrefs([e]).contains("author={Knuth, Donald E.}"))
        let minimal = ReferenceExporter.minimalBibTeX([e])
        #expect(minimal.contains("title"))
        #expect(!minimal.contains("abstract"))
        #expect(!minimal.contains("Date-Added"))
    }

    @Test func bibTeXExportIncludesMacrosAndParents() {
        let lib = BibParser.parse("""
        @string{cj = {The Computer Journal}}
        @article{a, journal = cj, crossref = {p}}
        @proceedings{p, title = {P}}
        @article{b, title = {B}}
        """).library
        let out = ReferenceExporter.bibTeX([lib.entry(citeKey: "a")!], from: lib)
        #expect(out.contains("@string{cj"))
        #expect(out.contains("@proceedings{p"))
        #expect(!out.contains("@article{b"))
    }
}

@Suite struct TemplateTests {
    let lib = BibParser.parse("""
    @article{knuth84, author = {Donald E. Knuth and Leslie Lamport and others}, title = {Literate {P}rogramming}, journal = {CJ}, year = 1984, volume = 27, number = 2, pages = {97--111}, url = {https://example.org}}
    @book{lamport94, author = {Leslie Lamport}, title = {{\\LaTeX}}, year = 1994}
    """).library

    func render(_ t: String, escaping: BibTemplate.Escaping = .none) -> String {
        let doc = TemplateDocument(entries: lib.entries, library: lib, fileURL: URL(fileURLWithPath: "/x/refs.bib"), escaping: escaping)
        return BibTemplate(t, escaping: escaping).render(.document(doc))
    }

    @Test func bibDeskTextServiceTemplate() {
        let t = """
        <$publications>
        <$authors.abbreviatedNormalizedName.stringByRemovingTeX.@componentsJoinedByCommaAndAnd/> (<$fields.Year/>).  <$fields.Title.stringByRemovingTeX/>, <$fields.Journal.stringByRemovingTeX/>, <$fields.Volume/>(<$fields.Number/>), <$fields.Pages/>
        </$publications>
        """
        let out = render(t)
        #expect(out.contains("Knuth, D. E. and Lamport, L. (1984).  Literate Programming, CJ, 27(2), 97--111"))
        #expect(out.contains("Lamport, L. (1994).  LaTeX"))
    }

    @Test func citeServiceTemplate() {
        #expect(render(#"\cite{<$publications.citeKey.@componentsJoinedByComma/>}"#) == #"\cite{knuth84, lamport94}"#)
    }

    @Test func conditionalsSeparatorsAndEscaping() {
        let t = "<$publications><$citeKey/>:<$fields.Url?> [<$fields.Url/>]<?$fields.Url?> (no url)</$fields.Url?><$pubType=book?> BOOK</$pubType?><?$publications>; </$publications>"
        #expect(render(t) == "knuth84: [https://example.org]; lamport94: (no url) BOOK")
        #expect(render("<$publications><$fields.Title.stringByRemovingTeX/></$publications>", escaping: .html).contains("Literate Programming"))
        #expect(render("<$fileName.lastPathComponent/>") == "refs.bib")
    }

    @Test func htmlItemTemplateViaPublicationsUsingTemplate() {
        let doc = TemplateDocument(entries: lib.entries, library: lib, fileURL: nil, itemTemplate: "<li><$citeKey/></li>", escaping: .html)
        #expect(BibTemplate("<ul><$publicationsUsingTemplate/></ul>", escaping: .html).render(.document(doc)) == "<ul><li>knuth84</li><li>lamport94</li></ul>")
    }

    @Test func rtfEscaping() {
        #expect(BibTemplate("x", escaping: .rtf).escape("Gödel {x}") == "G\\uc0\\u246 del \\{x\\}")
    }
}

@Suite struct ToolTests {
    @Test func unicodeToTeX() {
        #expect(TeXConverter.toTeX("Gödel") == #"G{\"o}del"#)
        #expect(TeXConverter.toTeX("Čech") == #"{\v C}ech"#)   // BibDesk's table form
        #expect(TeXConverter.toTeX("plain") == "plain")
        // And back.
        #expect(TeX.toUnicode(TeXConverter.toTeX("Erdős Ångström naïve")) == "Erdős Ångström naïve")
    }

    @Test func findAndReplace() {
        var lib = BibParser.parse("""
        @article{a, journal = {J. Comp.}, title = {Graph Theory}}
        @article{b, journal = {J. Comp.}, title = {graphs}}
        @article{c, journal = jcomp}
        """).library
        let r = lib.findAndReplace(FindReplace(find: "J. Comp.", replace: "Journal of Computing", field: "Journal", mode: .wholeField))
        #expect(r.entries == 2)
        #expect(lib.entry(citeKey: "a")?.string("journal") == "Journal of Computing")
        lib.findAndReplace(FindReplace(find: #"graph(s?)"#, replace: "network$1", field: "Any Field", mode: .regex))
        #expect(lib.entry(citeKey: "a")?.string("title") == "network Theory")
        #expect(lib.entry(citeKey: "b")?.string("title") == "networks")
        #expect(lib.entry(citeKey: "c")?.value("journal") == BibValue(parts: [.macro("jcomp")]))  // macros untouched
        lib.renameField("journal", to: "journaltitle")
        #expect(lib.entry(citeKey: "a")?.hasField("journaltitle") == true)
    }

    @Test func mergeEntries() {
        var a = BibEntry(type: "article", citeKey: "a", fields: [BibField(name: "title", value: BibValue("T")), BibField(name: "keywords", value: BibValue("x"))])
        let b = BibEntry(type: "article", citeKey: "b", fields: [BibField(name: "title", value: BibValue("Other")), BibField(name: "year", value: BibValue("2000")),
                                                                  BibField(name: "keywords", value: BibValue("y")), BibField(name: "Bdsk-Url-1", value: BibValue("https://x"))])
        a.merge(from: b)
        #expect(a.string("title") == "T")
        #expect(a.string("year") == "2000")
        #expect(a.keywords == ["x", "y"])
        #expect(a.string("Bdsk-Url-1") == "https://x")
    }

    @Test func exactDuplicates() {
        let lib = BibParser.parse("@article{a, title={T}}\n@article{b, title={T}}\n@article{c, title={U}}").library
        #expect(lib.exactDuplicates().first?.count == 2)
    }

    @Test func externalGroupCodecsRoundTrip() throws {
        var lib = BibLibrary()
        lib.urlGroups = [URLGroup(name: "Lab {refs}", url: URL(string: "https://example.org/lab.bib")!)]
        lib.scriptGroups = [ScriptGroup(name: "Script", scriptPath: "/usr/local/bin/refs", arguments: "--all \"my file\"")]
        lib.searchGroups = [SearchGroup(name: "CRISPR", server: SearchServerInfo.defaults[0], query: "crispr")]
        let re = BibParser.parse(BibWriter.write(lib)).library
        #expect(re.urlGroups == lib.urlGroups)
        #expect(re.scriptGroups == lib.scriptGroups)
        #expect(re.scriptGroups[0].argumentList == ["--all", "my file"])
        #expect(re.searchGroups.first?.query == "crispr")
    }

    @Test func scriptGroupRunsScript() async throws {
        let entries = try await ExternalSources.run(script: URL(fileURLWithPath: "/bin/echo"), arguments: ["@misc{x, title = {From a script}}"])
        #expect(entries.first?.string("title") == "From a script")
    }

    @Test func urlGroupLoadsLocalFile() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("g-\(UUID()).ris")
        try "TY  - BOOK\nTI  - Local\nER  - \n".write(to: f, atomically: true, encoding: .utf8)
        #expect(try await ExternalSources.load(url: f).first?.string("title") == "Local")
    }

    @Test(.enabled(if: TeXPreview().isAvailable)) func texPreviewTypesets() async throws {
        let bib = "@article{k, author = {Donald E. Knuth}, title = {Literate Programming}, journal = {CJ}, year = 1984}"
        let out = try await TeXPreview(style: "plain").run(citeKeys: ["k"], bibTeX: bib)
        #expect(out.pdf != nil)
        #expect(out.bbl.contains("\\bibitem{k}"))
    }

    @Test func typesComeFromBibDeskTable() {
        #expect(BibEntryType.named("conference")?.required == ["author", "title", "booktitle", "year"])
        #expect(BibEntryType.named("webpage")?.required == ["url"])
        #expect(BibEntryType.named("article")?.optional.contains("doi") == true)
        #expect(BibEntryType.all.count >= 25)
    }
}

@Suite struct BibDeskLinkTests {
    @Test func mirrorsURLAndDOIOnce() throws {
        var e = BibEntry(type: "article", citeKey: "k", fields: [
            BibField(name: "url", value: BibValue("https://example.org/paper")),
            BibField(name: "doi", value: BibValue("doi:10.1093/comjnl/27.2.97")),
        ])
        let first = e.addBibDeskLinkFields()
        #expect(first)
        #expect(e.string("Bdsk-Url-1") == "https://example.org/paper")
        #expect(e.string("Bdsk-Url-2") == "https://doi.org/10.1093/comjnl/27.2.97")
        #expect(e.string("url") == "https://example.org/paper")      // originals kept, as in BibDesk
        let again = e.addBibDeskLinkFields()
        #expect(!again)                                                // already has links
        #expect(e.linkedURLs.count == 2)                               // no duplicate links shown
    }

    @Test func doiSameAsURLIsNotDuplicated() {
        var e = BibEntry(type: "article", citeKey: "k", fields: [
            BibField(name: "url", value: BibValue("https://doi.org/10.1/x")),
            BibField(name: "doi", value: BibValue("10.1/x")),
        ])
        e.addBibDeskLinkFields()
        #expect(e.string("Bdsk-Url-1") == "https://doi.org/10.1/x")
        #expect(!e.hasField("Bdsk-Url-2"))
    }

    @Test func localFilesOnlyWhenTheyExist() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lf-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent("a.pdf"))
        var e = BibEntry(type: "misc", citeKey: "k", fields: [BibField(name: "Local-Url", value: BibValue("a.pdf"))])
        e.addBibDeskLinkFields(baseDirectory: dir)
        #expect(e.linkedFiles.contains { $0.relativePath == "a.pdf" && $0.source == .bibDesk(field: "Bdsk-File-1") })
        var missing = BibEntry(type: "misc", citeKey: "m", fields: [BibField(name: "Local-Url", value: BibValue("nope.pdf"))])
        let added = missing.addBibDeskLinkFields(baseDirectory: dir)
        #expect(!added)
    }
}

/// Renders the BibDesk templates the app bundles (App/Templates) end to end.
@Suite struct BundledTemplateTests {
    static let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../App/Templates").standardizedFileURL
    static func read(_ name: String) throws -> String { try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) }

    let lib = BibParser.parse("""
    @string{cj = {The Computer Journal}}
    @article{knuth84, author = {Donald E. Knuth}, title = {Literate {P}rogramming}, journal = cj, year = 1984, volume = 27, number = 2, pages = {97--111}, abstract = {Programs & <docs>}, url = {https://doi.org/10.1093/comjnl/27.2.97}}
    @book{lamport94, author = {Leslie Lamport}, title = {{\\LaTeX}: A Document Preparation System}, publisher = {Addison-Wesley}, year = 1994}
    """).library

    /// Word and RTFD export: the RTF export, converted by AppKit as the app does.
    @Test func wordAndRTFDFromRTFExport() throws {
        let doc = TemplateDocument(entries: lib.entries, library: lib, fileURL: nil, escaping: .rtf)
        let rtf = BibTemplate(try Self.read("rtfExportTemplate.rtf"), escaping: .rtf).render(.document(doc))
        let rich = try NSAttributedString(data: Data(rtf.utf8), options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        let range = NSRange(location: 0, length: rich.length)
        #expect(rich.string.contains("Literate Programming"))
        for type in [NSAttributedString.DocumentType.docFormat, .officeOpenXML] {
            let data = try rich.data(from: range, documentAttributes: [.documentType: type])
            let back = try NSAttributedString(data: data, options: [.documentType: type], documentAttributes: nil)
            #expect(back.string.contains("Literate Programming"), "\(type.rawValue)")
            #expect(back.string.contains("Lamport"), "\(type.rawValue)")
        }
        let rtfd = try rich.fileWrapper(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        #expect(rtfd.isDirectory)
        #expect(rtfd.fileWrappers?["TXT.rtf"] != nil)
    }

    @Test func htmlExport() throws {
        let doc = TemplateDocument(entries: lib.entries, library: lib, fileURL: URL(fileURLWithPath: "/x/refs.bib"),
                                   itemTemplate: try Self.read("htmlItemExportTemplate.html"), escaping: .html)
        let html = BibTemplate(try Self.read("htmlExportTemplate.html"), escaping: .html).render(.document(doc))
        #expect(html.contains("<title>refs.bib</title>"))
        #expect(html.contains(#"<dt class="Key" id="knuth84">knuth84</dt>"#))
        #expect(html.contains("The Computer Journal"))                     // macro expanded
        #expect(html.contains("Programs &amp; &lt;docs&gt;"))              // escaped
        #expect(html.contains(#"<a href="https://doi.org/10.1093/comjnl/27.2.97">"#))
        #expect(!html.contains("<$"))                                       // no unrendered tags
        #expect(html.contains("LaTeX: A Document Preparation System"))     // TeX converted for HTML
        #expect(html.contains("97–111"))
    }

    @Test func rssTextCiteAndRTF() throws {
        let doc = TemplateDocument(entries: lib.entries, library: lib, fileURL: URL(fileURLWithPath: "/x/refs.bib"), escaping: .html)
        let rss = BibTemplate(try Self.read("rssExportTemplate.rss"), escaping: .html).render(.document(doc))
        #expect(rss.contains("<title>Literate {P}rogramming</title>") || rss.contains("<title>Literate Programming</title>"))
        #expect(rss.contains("<link>https://doi.org/10.1093/comjnl/27.2.97</link>"))
        #expect(!rss.contains("<$"))

        let plain = TemplateDocument(entries: lib.entries, library: lib, fileURL: nil)
        let text = BibTemplate(try Self.read("textServiceTemplate.txt")).render(.document(plain))
        #expect(text.contains("Knuth, D. E. (1984).  Literate Programming, The Computer Journal, 27(2), 97--111"))
        #expect(BibTemplate(try Self.read("citeServiceTemplate.txt")).render(.document(plain)).contains("\\cite{knuth84, lamport94}"))

        let rtfDoc = TemplateDocument(entries: lib.entries, library: lib, fileURL: nil, escaping: .rtf)
        let rtf = BibTemplate(try Self.read("rtfExportTemplate.rtf"), escaping: .rtf).render(.document(rtfDoc))
        #expect(rtf.hasPrefix("{\\rtf1"))
        #expect(rtf.contains("knuth84"))
        #expect(!rtf.contains("<$"))
        // The result must still be valid RTF.
        let attr = try NSAttributedString(data: Data(rtf.utf8), options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        #expect(attr.string.contains("Literate Programming"))
    }
}

@Suite struct FinalPassTests {
    @Test func findReplaceModesAndActions() {
        func run(_ v: String, _ fr: FindReplace) -> String? { fr.apply(to: v) }
        #expect(run("Journal of Things", FindReplace(find: "journal of", replace: "J.", field: "Journal", mode: .startsWith)) == "J. Things")
        #expect(run("Things Journal", FindReplace(find: "journal", replace: "J.", field: "Journal", mode: .endsWith)) == "Things J.")
        #expect(run("Things Journal", FindReplace(find: "journal", replace: "", field: "Journal", mode: .startsWith)) == nil)
        #expect(run("Smith", FindReplace(find: "", replace: "Dr. ", field: "Author", action: .prepend)) == "Dr. Smith")
        #expect(run("1984", FindReplace(find: "19", replace: "a", field: "Year", mode: .startsWith, action: .append)) == "1984a")
        var e = BibEntry(type: "misc", citeKey: "k")
        let n = FindReplace(find: "", replace: "draft", field: "Note", action: .overwriteOrAdd).apply(to: &e)
        #expect(n == 1)
        #expect(e.string("note") == "draft")
    }

    @Test func wildcardSearch() {
        let s = SearchableEntry(BibEntry(type: "article", citeKey: "k", fields: [
            BibField(name: "title", value: BibValue("Knowledge representation")), BibField(name: "year", value: BibValue("1984")),
        ]))
        #expect(s.matches(BibQuery("know*tion")))
        #expect(s.matches(BibQuery("year:19?4")))
        #expect(!s.matches(BibQuery("year:19?5")))
        #expect(s.matches(BibQuery("rep*")))
        #expect(!s.matches(BibQuery("xyz*")))
    }

    @Test func autoGeneratesKeysOnlyWhenFieldsSuffice() {
        let g = CiteKeyGenerator(format: "%a1:%Y%u0")
        #expect(g.fieldsUsed == [["author"], ["year", "date"]])
        let empty = BibEntry(type: "article", citeKey: "cite-key")
        var named = empty; named.set("author", string: "Donald E. Knuth")
        #expect(g.autoKey(before: empty, after: named, existingKeys: ["cite-key"]) == nil)          // year still missing
        var full = named; full.set("year", string: "1984")
        #expect(g.autoKey(before: named, after: full, existingKeys: ["cite-key"]) == "Knuth:1984")
        // A typed key on a publication missing fields stays (e.g. a crossref child).
        var child = BibEntry(type: "inproceedings", citeKey: "Child:2020"); child.set("author", string: "Ada Lovelace")
        var dated = child; dated.set("year", string: "2021")
        #expect(g.autoKey(before: child, after: dated, existingKeys: ["Child:2020"]) == nil)
        // A hand-written key is left alone.
        var mine = full; mine.citeKey = "my-key"
        var edited = mine; edited.set("year", string: "1985")
        #expect(g.autoKey(before: mine, after: edited, existingKeys: ["my-key"]) == nil)
        // A generated key follows the data.
        var gen = full; gen.citeKey = "Knuth:1984"
        var gen2 = gen; gen2.set("year", string: "1985")
        #expect(g.autoKey(before: gen, after: gen2, existingKeys: ["Knuth:1984"]) == "Knuth:1985")
    }
}

@Suite struct GlobalMacroTests {
    @Test func layersFilesDefinitionsAndDocument() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let bib = dir.appendingPathComponent("abbrev.bib")
        try #"@string{jcp = "J. Comp. Phys."} @string{acm = "ACM"}"#.write(to: bib, atomically: true, encoding: .utf8)
        let bst = dir.appendingPathComponent("style.bst")
        try #"MACRO {tcs} {"Theoretical Computer Science"} MACRO{ieee}{"IEEE"}"#.write(to: bst, atomically: true, encoding: .utf8)

        let global = GlobalMacros(definitions: ["acmpress": #"acm # " Press""#, "self": "self # x"], files: [bib, bst]).resolver()
        #expect(global.resolve("JCP") == "J. Comp. Phys.")
        #expect(global.resolve("tcs") == "Theoretical Computer Science")
        #expect(global.resolve("acmpress") == "ACM Press")        // a definition can use a file macro
        #expect(global.resolve("self") == nil)                    // self-reference ignored
        #expect(global.resolve("jan") == "January")

        // The document's own @string wins, and can build on global ones.
        let lib = BibParser.parse(#"@string{ieee = "IEEE Press"} @string{tr = ieee # " Trans."} @article{a, journal = jcp # tcs, publisher = nope}"#).library
        let r = lib.macroResolver(base: global)
        #expect(r.resolve("ieee") == "IEEE Press")
        #expect(r.resolve("tr") == "IEEE Press Trans.")
        #expect(lib.entries[0].string("journal", macros: r) == "J. Comp. Phys.Theoretical Computer Science")
        #expect(lib.undefinedMacros(base: global) == ["nope"])
        #expect(lib.undefinedMacros(base: .standard).contains("jcp"))
    }

    @Test func styleMacros() {
        let m = GlobalMacros.macros(fromStyle: "FUNCTION {x} { }\nMACRO {jan} {\"January\"}\n  macro {acta}{\"Acta Informatica\"}")
        #expect(m.map(\.0) == ["jan", "acta"])
        #expect(m.last?.1 == "Acta Informatica")
    }
}

@Suite struct FileMatcherTests {
    let lib = BibParser.parse("""
    @article{knuth, author = {Donald E. Knuth}, title = {Literate Programming}, journal = {The Computer Journal}, year = 1984}
    @article{turing, author = {Alan M. Turing}, title = {On Computable Numbers, with an Application to the {E}ntscheidungsproblem}, year = 1937}
    @inproceedings{he, author = {Kaiming He and others}, title = {Deep Residual Learning for Image Recognition}, year = 2016, doi = {10.1109/CVPR.2016.90}}
    @misc{vaswani, author = {Ashish Vaswani}, title = {Attention Is All You Need}, eprint = {1706.03762}, year = 2017}
    @article{short, author = {A. Nobody}, title = {Programming}, year = 1984}
    """).library

    func id(_ key: String) -> UUID { lib.entry(citeKey: key)!.id }

    @Test func matchesByTitleAuthorAndIdentifiers() {
        let m = FileMatcher(entries: lib.entries, macros: lib.macroResolver(base: .standard))
        let turingText = "ON COMPUTABLE NUMBERS, WITH AN APPLICATION TO THE ENTSCHEIDUNGSPROBLEM\nBy A. M. TURING.\n[Received 28 May, 1936.] The computable numbers may be described…"
        let best = m.matches(text: turingText).first
        #expect(best?.entryID == id("turing"))
        #expect((best?.score ?? 0) > 0.9)

        // DOI anywhere in the file decides it, even without title words.
        #expect(m.matches(text: "Proceedings, pp. 770–778. doi:10.1109/cvpr.2016.90").first?.entryID == id("he"))
        // arXiv id from the PDF's header, with a version suffix.
        #expect(m.matches(text: "arXiv:1706.03762v7 [cs.CL] 2 Aug 2023").first?.entryID == id("vaswani"))
        // Metadata title alone.
        #expect(m.matches(text: "", title: "Literate programming").first?.entryID == id("knuth"))
        // A one-word title never matches on a stray word.
        #expect(!m.matches(text: "Programming in 1984 by Nobody").contains { $0.entryID == id("short") })
        // Unrelated text matches nothing.
        #expect(m.matches(text: "A recipe for banana bread with walnuts and cinnamon.").isEmpty)
    }

    @Test func assignsEachPublicationOnce() {
        let m = FileMatcher(entries: lib.entries)
        let a = m.assign([
            (key: "copy.pdf", text: "Deep residual learning for image recognition", title: nil),
            (key: "paper.pdf", text: "Deep Residual Learning for Image Recognition. Kaiming He, Xiangyu Zhang. 2016", title: nil),
        ])
        #expect(a["paper.pdf"]?.entryID == id("he"))
        #expect(a["copy.pdf"] == nil)
    }
}

@Suite struct ScriptHookTests {
    func script(_ body: String, ext: String = "sh") throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("hook-\(UUID().uuidString).\(ext)")
        try body.write(to: u, atomically: true, encoding: .utf8)
        return u
    }

    @Test func passesEventAndUpdatesFromOutput() async throws {
        let u = try script("""
        #!/bin/sh
        input=$(cat)
        echo "$BIBSTUDIO_EVENT|$BIBSTUDIO_FIELD|$BIBSTUDIO_CITE_KEYS|$1" >&2
        case "$input" in *knuth*) echo '@misc{knuth, note = {checked}, year = {}}';; esac
        """)
        defer { try? FileManager.default.removeItem(at: u) }
        let e = BibEntry(type: "article", citeKey: "knuth", fields: [BibField(name: "title", value: BibValue("T")), BibField(name: "year", value: BibValue("1984"))])
        let ctx = ScriptHookContext(event: .changeField, citeKeys: ["knuth"], field: "Title", bibTeX: BibWriter.write(e))
        let r = try await ScriptHookRunner.run(script: u, context: ctx)   // not executable: runs through /bin/sh
        #expect(r.status == 0)
        #expect(r.errorOutput.trimmingCharacters(in: .newlines) == "Change Field|Title|knuth|Change Field")
        let updated = ScriptHookRunner.updates(from: r.entries, for: [e])
        #expect(updated.count == 1)
        #expect(updated[0].id == e.id)
        #expect(updated[0]["note"] == "checked")
        #expect(updated[0]["title"] == "T")          // fields the script left out are kept
        #expect(updated[0]["year"] == nil)           // an empty field removes it
        #expect(updated[0].type == "article")        // the printed type doesn't matter
    }

    @Test func timesOutAndIgnoresUnreadInput() async throws {
        let u = try script("#!/bin/sh\nsleep 5\n")
        defer { try? FileManager.default.removeItem(at: u) }
        let big = String(repeating: "@misc{x, note = {padding}}\n", count: 20_000)   // larger than a pipe buffer
        let start = Date()
        let r = try await ScriptHookRunner.run(script: u, context: ScriptHookContext(event: .saveDocument, bibTeX: big), timeout: 0.5)
        #expect(r.timedOut)
        #expect(Date().timeIntervalSince(start) < 4)
        #expect(r.entries.isEmpty)
    }

    @Test func commandsByKind() {
        #expect(ScriptHookRunner.command(for: URL(fileURLWithPath: "/x/a.scpt")).executable.path == "/usr/bin/osascript")
        #expect(ScriptHookRunner.command(for: URL(fileURLWithPath: "/x/a.js")).arguments.prefix(2) == ["-l", "JavaScript"])
        #expect(ScriptHookRunner.command(for: URL(fileURLWithPath: "/bin/echo")).executable.path == "/bin/echo")
    }
}

@Suite struct SavingOptionTests {
    let text = """
    %% This BibTeX bibliography file was created using BibDesk.
    %% https://bibdesk.sourceforge.io/

    @article{a,
      abstract = {Long text},
      author = {Donald E. Knuth and Ludwig van Beethoven and others},
      title = {T}}

    @book{b, author = {Knuth, Donald E.}, title = {U}}
    """

    @Test func longFieldsLastAndNormalizedNames() {
        let lib = BibParser.parse(text).library
        var o = BibWriterOptions()
        o.longFieldsLast = true
        o.normalizeNames = true
        let out = BibWriter.write(lib, options: o)
        #expect(out.contains("author   = {Knuth, Donald E. and van Beethoven, Ludwig and others}"))
        #expect(out.range(of: "title")!.lowerBound < out.range(of: "abstract")!.lowerBound)
        // An entry the options don't change keeps its original text.
        #expect(out.contains("@book{b, author = {Knuth, Donald E.}, title = {U}}"))
        // Off by default: byte-identical.
        #expect(BibWriter.write(lib) == text + "\n")
    }

    @Test func headerReplacesThePreviousOne() {
        let lib = BibParser.parse(text).library
        var o = BibWriterOptions()
        o.header = BibWriter.header(template: "My bibliography\n%% keep this", user: "Ada@Lovelace", date: Date(timeIntervalSince1970: 0))
        let once = BibWriter.write(lib, options: o)
        #expect(once.hasPrefix("% My bibliography\n%% keep this\n\n%% Created for AdaLovelace at 1970-01-01"))
        #expect(!once.contains("created using BibDesk"))
        #expect(once.contains("@article{a,"))
        // Saving again replaces the header instead of stacking a second one.
        let twice = BibWriter.write(BibParser.parse(once).library, options: o)
        #expect(twice == once)
    }

    @Test func customCharacterConversions() {
        #expect(TeXConverter.toTeX("Ω", custom: ["Ω": "{\\textohm}"]) == "{\\textohm}")
        #expect(TeXConverter.toTeX("ö", custom: ["ö": "{\\\"{o}}"]) == "{\\\"{o}}")
        #expect(TeXConverter.builtInTeX(for: "ö") != nil)
    }

    @Test func shellFilter() async throws {
        let out = try await ShellFilter.run(command: "tr a-z A-Z", input: Data("@misc{x}".utf8))
        #expect(out == "@MISC{X}")
        await #expect(throws: ImportError.self) { try await ShellFilter.run(command: "echo nope >&2; exit 3", input: Data()) }
    }
}

@Suite struct ServiceQueryTests {
    let lib = BibParser.parse("""
    @string{cj = "The Computer Journal"}
    @article{Knuth:1984, author = {Donald E. Knuth}, title = {Literate Programming}, journal = cj, year = 1984}
    @book{Knuth:1997, author = {Donald E. Knuth}, title = {The Art of Computer Programming}, year = 1997}
    @article{Godel:1931, author = {Kurt G{\\"o}del}, title = {{\\"U}ber formal unentscheidbare S{\\"a}tze}, year = 1931}
    """).library

    func keys(_ q: ServiceQuery) -> [String] { q.publications(in: lib.entries, macros: lib.macroResolver(base: .standard)).map(\.citeKey) }

    @Test func plainTextMatchesTitles() {
        #expect(keys(ServiceQuery("literate programming")) == ["Knuth:1984"])
        #expect(keys(ServiceQuery("uber formal")) == ["Godel:1931"])          // TeX and accents folded
        #expect(keys(ServiceQuery("   ")).isEmpty)
    }

    @Test func fieldConditionsMustAllMatch() {
        #expect(keys(ServiceQuery("author=knuth")) == ["Knuth:1984", "Knuth:1997"])
        #expect(keys(ServiceQuery("author=knuth & year=1997")) == ["Knuth:1997"])
        #expect(keys(ServiceQuery("journal: computer journal")) == ["Knuth:1984"])   // macros expanded
        #expect(keys(ServiceQuery("type=book")) == ["Knuth:1997"])
        #expect(keys(ServiceQuery("all fields=1931")) == ["Godel:1931"])
        #expect(keys(ServiceQuery("cite key=godel")) == ["Godel:1931"])
    }

    @Test func citeKeyLookupPutsExactMatchFirst() {
        #expect(keys(.citeKey("knuth")) == ["Knuth:1984", "Knuth:1997"])
        #expect(keys(.citeKey("knuth:1997")) == ["Knuth:1997"])
        #expect(keys(.citeKey("nobody")).isEmpty)
    }
}

@Suite struct SiteImporterTests {
    func src(_ s: String, html: String? = nil) -> SiteImporters.Source? { SiteImporters.source(for: URL(string: s)!, html: html)?.source }
    func bib(_ s: String) -> SiteImporters.Source { .bibtex(URL(string: s)!) }

    @Test func addressRules() {
        #expect(src("https://arxiv.org/abs/1706.03762v7") == .arXiv("1706.03762"))
        #expect(src("https://arxiv.org/pdf/1706.03762.pdf") == .arXiv("1706.03762"))
        #expect(src("https://arxiv.org/abs/hep-th/9711200") == .arXiv("hep-th/9711200"))
        #expect(src("https://doi.org/10.1093/comjnl/27.2.97") == .doi("10.1093/comjnl/27.2.97"))
        #expect(src("https://dblp.org/rec/conf/nips/VaswaniSPUJGKP17.html") == bib("https://dblp.org/rec/conf/nips/VaswaniSPUJGKP17.bib"))
        #expect(src("https://aclanthology.org/2020.acl-main.463/") == bib("https://aclanthology.org/2020.acl-main.463.bib"))
        #expect(src("https://aclanthology.org/N19-1423.pdf") == bib("https://aclanthology.org/N19-1423.bib"))
        #expect(src("https://openreview.net/forum?id=YicbFdNTTy") == .openReview("YicbFdNTTy"))
        #expect(src("https://proceedings.neurips.cc/paper_files/paper/2017/hash/3f5ee243547dee91fbd053c1c4a845aa-Abstract.html")
                == bib("https://proceedings.neurips.cc/paper_files/paper/2017/file/3f5ee243547dee91fbd053c1c4a845aa-Bibtex.bib"))
        #expect(src("https://pubmed.ncbi.nlm.nih.gov/31452104/") == .pubmed("31452104"))
        #expect(src("https://www.nature.com/articles/nature14539") == .doi("10.1038/nature14539"))
        #expect(src("https://www.jstor.org/stable/2236101") == .doi("10.2307/2236101"))
        #expect(src("https://hal.science/hal-01234567v2") == bib("https://hal.science/hal-01234567v2/bibtex"))
        #expect(src("https://inspirehep.net/literature/451647") == bib("https://inspirehep.net/api/literature/451647?format=bibtex"))
        #expect(src("https://zbmath.org/?q=an:0948.68001") == bib("https://zbmath.org/bibtex/0948.68001.bib"))
        #expect(src("https://zenodo.org/records/1234567") == .doi("10.5281/zenodo.1234567"))
        #expect(src("https://papers.ssrn.com/sol3/papers.cfm?abstract_id=1234567") == .doi("10.2139/ssrn.1234567"))
        #expect(src("https://www.biorxiv.org/content/10.1101/2020.03.22.002386v3.full") == .doi("10.1101/2020.03.22.002386"))
        #expect(src("https://www.semanticscholar.org/paper/Attention-is-All-you-Need-Vaswani/204e3073870fae3d05bcbc2f6a8e263d9b72e776")
                == .semanticScholar("204e3073870fae3d05bcbc2f6a8e263d9b72e776"))
        // Publishers whose addresses carry the DOI.
        #expect(src("https://dl.acm.org/doi/abs/10.1145/3442188.3445922") == .doi("10.1145/3442188.3445922"))
        #expect(src("https://link.springer.com/article/10.1007/s10994-021-05961-4") == .doi("10.1007/s10994-021-05961-4"))
        #expect(src("https://onlinelibrary.wiley.com/doi/full/10.1002/andp.19053221004") == .doi("10.1002/andp.19053221004"))
        #expect(src("https://epubs.siam.org/doi/pdf/10.1137/1.9781611971446") == .doi("10.1137/1.9781611971446"))
        #expect(src("https://pubs.acs.org/doi/10.1021/jacs.0c01234") == .doi("10.1021/jacs.0c01234"))
        // Nothing to go on.
        #expect(src("https://example.com/blog/post") == nil)
        #expect(src("https://ieeexplore.ieee.org/document/7780459") == nil)
    }

    @Test func pageRules() {
        let ieee = #"<script>xplGlobal.document.metadata={"title":"Deep Residual Learning","doi":"10.1109/CVPR.2016.90","isbn":[]};</script>"#
        #expect(src("https://ieeexplore.ieee.org/document/7780459", html: ieee) == .doi("10.1109/CVPR.2016.90"))
        let page = #"<a href="/rec/conf/x.bib">BibTeX</a> <a href="cite?format=bibtex&amp;id=3">cite</a> <a href="/about">About</a> <a href="javascript:void(0)">BibTeX</a>"#
        let links = SiteImporters.bibTeXLinks(in: page, base: URL(string: "https://example.org/papers/1")!).map(\.absoluteString)
        #expect(links == ["https://example.org/rec/conf/x.bib", "https://example.org/papers/cite?format=bibtex&id=3"])
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["BIBCORE_NETWORK_TESTS"] != nil))
struct SiteImporterNetworkTests {
    func titles(_ s: String) async throws -> [String] {
        try await SiteImporters.entries(url: URL(string: s)!).map { TeX.toUnicode($0["title"] ?? "") }
    }

    @Test func dblp() async throws {
        // DBLP serves a browser check to some networks (see README, Known issues).
        let found = (try? await titles("https://dblp.org/rec/conf/nips/VaswaniSPUJGKP17.html")) ?? []
        withKnownIssue("DBLP may show a browser check instead of BibTeX", isIntermittent: true) {
            #expect(found.first?.contains("Attention") == true)
        }
    }
    @Test func acl() async throws { #expect(try await titles("https://aclanthology.org/N19-1423/").first?.contains("BERT") == true) }
    @Test func pubmed() async throws { #expect(try await titles("https://pubmed.ncbi.nlm.nih.gov/31452104/").isEmpty == false) }
    @Test func inspire() async throws { #expect(try await titles("https://inspirehep.net/literature/451647").first?.contains("Large N") == true) }
    @Test func nature() async throws { #expect(try await titles("https://www.nature.com/articles/nature14539").first?.contains("Deep learning") == true) }
    @Test func acm() async throws { #expect(try await titles("https://dl.acm.org/doi/10.1145/3442188.3445922").first?.contains("Stochastic Parrots") == true) }
    @Test func neurips() async throws {
        #expect(try await titles("https://proceedings.neurips.cc/paper_files/paper/2017/hash/3f5ee243547dee91fbd053c1c4a845aa-Abstract.html").first?.contains("Attention") == true)
    }
}

@Suite struct WebOfScienceTests {
    @Test func queries() {
        #expect(SearchClient.webOfScienceQuery("literate programming") == "TS=(literate programming)")
        #expect(SearchClient.webOfScienceQuery("AU=Knuth AND PY=1984") == "AU=Knuth AND PY=1984")
        #expect(SearchClient.webOfScienceQuery("DO=10.1093/comjnl/27.2.97") == "DO=10.1093/comjnl/27.2.97")
    }

    @Test func parsesStarterAPIResults() throws {
        let json = """
        {"metadata": {"total": 2, "page": 1, "limit": 10},
         "hits": [
          {"uid": "WOS:A1984SN12300001", "title": "LITERATE PROGRAMMING", "types": ["Article"], "sourceTypes": ["Article"],
           "source": {"sourceTitle": "COMPUTER JOURNAL", "publishYear": 1984, "publishMonth": "MAY", "volume": "27", "issue": "2",
                      "pages": {"range": "97-111", "begin": "97", "end": "111", "count": 15}},
           "names": {"authors": [{"displayName": "Knuth, Donald E.", "wosStandard": "Knuth, DE"}]},
           "links": {"record": "https://www.webofscience.com/wos/woscc/full-record/WOS:A1984SN12300001"},
           "citations": [{"db": "WOS", "count": 1234}],
           "identifiers": {"doi": "10.1093/comjnl/27.2.97", "issn": "0010-4620"},
           "keywords": {"authorKeywords": ["literate programming", "WEB"]}},
          {"uid": "WOS:000400000000001", "title": "Attention Is All You Need", "types": ["Proceedings Paper"],
           "source": {"sourceTitle": "ADVANCES IN NEURAL INFORMATION PROCESSING SYSTEMS 30", "publishYear": 2017},
           "names": {"authors": [{"displayName": "Vaswani, Ashish"}, {"displayName": "Shazeer, Noam"}]},
           "identifiers": {}}
         ]}
        """
        let r = SearchClient.webOfScienceResults(Data(json.utf8))
        #expect(r.total == 2)
        #expect(r.entries.count == 2)
        let k = r.entries[0]
        #expect(k.type == "article")
        #expect(k["author"] == "Knuth, Donald E.")
        #expect(k["journal"] == "Computer Journal")
        #expect(k["year"] == "1984")
        #expect(k.value("month")?.macroNames == ["may"])
        #expect(k["pages"] == "97--111")
        #expect(k["doi"] == "10.1093/comjnl/27.2.97")
        #expect(k["wok-uid"] == "WOS:A1984SN12300001")      // BibDesk's field names
        #expect(k["times-cited"] == "1234")
        #expect(k["keywords"]?.contains("WEB") == true)
        let v = r.entries[1]
        #expect(v.type == "inproceedings")
        #expect(v["booktitle"] == "Advances in Neural Information Processing Systems 30")
        #expect(v["author"] == "Vaswani, Ashish and Shazeer, Noam")
    }

    @Test func errorsAndKey() async {
        #expect(SearchClient.webOfScienceError(status: 401, body: Data(#"{"error":"invalid_request","error_description":"The access token is missing"}"#.utf8)).contains("API key"))
        #expect(SearchClient.webOfScienceError(status: 400, body: Data(#"{"error":{"status":400,"title":"Bad","details":"Invalid field tag XX"}}"#.utf8)).contains("Invalid field tag XX"))
        #expect(SearchClient.webOfScienceError(status: 429, body: Data()).contains("limit"))
        // Without a key, nothing is sent.
        let server = SearchServerInfo(name: "Web of Science", kind: .webOfScience, database: "WOS")
        #expect(server.needsAPIKey)
        await #expect(throws: ImportError.self) { try await SearchClient().search(server, query: "knuth") }
        // The key is never part of a server's saved settings (which go into .bib files).
        let saved = String(decoding: try! JSONEncoder().encode(server), as: UTF8.self)
        #expect(!saved.lowercased().contains("key"))
    }
}

@Suite struct TextEncodingTests {
    @Test func latin1FileRoundTripsByteForByte() throws {
        let text = "@article{g, author = {Kurt Gödel}, title = {Über formal unentscheidbare Sätze}}\n"
        let data = try #require(text.data(using: .windowsCP1252))
        let d = TextEncodings.decode(data)
        #expect(d.encoding == .windowsCP1252)
        #expect(d.text == text)
        let lib = BibParser.parse(d.text).library
        #expect(try TextEncodings.encode(BibWriter.write(lib), as: d.encoding) == data)   // unchanged bytes
    }

    @Test func detection() throws {
        // UTF-8 (and plain ASCII) first.
        #expect(TextEncodings.decode(Data("@misc{a, title = {Gödel}}".utf8)).encoding == .utf8)
        // A BibDesk header naming Mac OS Roman wins over the Windows Latin 1 fallback.
        let roman = "%% Saved with string encoding \(TextEncodings.name(.macOSRoman)) \n@misc{a, title = {Gödel}}"
        let d = TextEncodings.decode(try #require(roman.data(using: .macOSRoman)))
        #expect(d.encoding == .macOSRoman)
        #expect(d.text.contains("Gödel"))
        // UTF-16 with a byte-order mark.
        let u16 = try #require("@misc{a, title = {日本}}".data(using: .utf16))
        #expect(TextEncodings.decode(u16).encoding == .utf16)
        // Undecodable as the fallback: ISO Latin 1 always works.
        #expect(TextEncodings.decode(Data([0x40, 0x81, 0x8D]), fallback: .windowsCP1252).encoding == .isoLatin1)
    }

    @Test func savingConvertsToTeXOrRefuses() throws {
        // Latin 1 holds ö but not ł: ł is written as TeX.
        let d = try TextEncodings.encode("Gödel and Łukasz", as: .isoLatin1)
        #expect(String(data: d, encoding: .isoLatin1) == "Gödel and {\\L}ukasz")
        // No TeX form: refused, with the characters named.
        #expect(throws: TextEncodings.UnencodableError.self) { try TextEncodings.encode("Title 日本語", as: .isoLatin1) }
        do { _ = try TextEncodings.encode("日本語", as: .macOSRoman) } catch let e as TextEncodings.UnencodableError {
            #expect(e.characters == ["日", "本", "語"])
            #expect(e.errorDescription?.contains("UTF-8") == true)
        }
        // The header names the encoding, so the file is read back the same way.
        let h = BibWriter.header(template: "", user: "x", date: Date(), encodingName: TextEncodings.name(.windowsCP1250))
        #expect(TextEncodings.encodingNamedInHeader(Data(h.utf8)) == .windowsCP1250)
    }
}

@Suite struct MoreSiteImporterTests {
    func src(_ s: String) -> SiteImporters.Source? { SiteImporters.source(for: URL(string: s)!)?.source }

    @Test func rules() {
        #expect(src("https://ui.adsabs.harvard.edu/abs/2016Natur.529..484S/abstract") == .ads("2016Natur.529..484S"))
        #expect(src("https://ui.adsabs.harvard.edu/abs/2017arXiv170603762V") == .ads("2017arXiv170603762V"))
        #expect(src("https://ui.adsabs.harvard.edu/abs/2019A%26A...623A..60W/abstract") == .ads("2019A&A...623A..60W"))
        #expect(src("https://mathscinet.ams.org/mathscinet/article?mr=1234567") == .mathSciNet("1234567"))
        #expect(src("https://mathscinet.ams.org/mathscinet-getitem?mr=MR0123456") == .mathSciNet("123456"))
        #expect(src("https://www.researchgate.net/publication/284882064_Deep_Residual_Learning_for_Image_Recognition")
                == .titleSearch("Deep Residual Learning for Image Recognition"))
        #expect(SiteImporters.arXivID(fromBibcode: "2017arXiv170603762V") == "1706.03762")
        #expect(SiteImporters.arXivID(fromBibcode: "2009arXiv0901.1234A") == "0901.1234")
        #expect(SiteImporters.arXivID(fromBibcode: "2016Natur.529..484S") == nil)
    }

    @Test func mathSciNetResponse() throws {
        let json = #"[{"bib":"@article {MR1234567,\n    AUTHOR = {Smith, A.},\n     TITLE = {On things},\n   JOURNAL = {Ann. Math.},\n      YEAR = {1991},\n  MRNUMBER = {1234567},\n}","tex":null,"end":null}]"#
        let e = try SiteImporters.parse(.mathSciNet("1234567"), text: json)
        #expect(e.first?["title"] == "On things")
        #expect(throws: ImportError.self) { try SiteImporters.parse(.mathSciNet("1"), text: "<html>Sign in</html>") }
    }

    @Test func pageTitles() {
        let html = #"<head><meta property="og:title" content="Deep Residual Learning for Image Recognition | Request PDF"><title>Deep Residual Learning for Image Recognition - ResearchGate</title></head>"#
        let t = SiteImporters.pageTitles(html)
        #expect(t.contains("Deep Residual Learning for Image Recognition"))
        #expect(!t.contains("ResearchGate"))
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["BIBCORE_NETWORK_TESTS"] != nil))
struct MoreSiteImporterNetworkTests {
    func titles(_ s: String) async throws -> [String] {
        try await SiteImporters.entries(url: URL(string: s)!).map { TeX.toUnicode($0["title"] ?? "") }
    }
    @Test func adsWithoutToken() async throws {
        #expect(try await titles("https://ui.adsabs.harvard.edu/abs/2016Natur.529..484S/abstract").first?.contains("Go") == true)
        #expect(try await titles("https://ui.adsabs.harvard.edu/abs/2017arXiv170603762V/abstract").first?.contains("Attention") == true)
    }
    @Test func mathSciNet() async throws {
        // Needs MathSciNet access from this network.
        let found = (try? await titles("https://mathscinet.ams.org/mathscinet/article?mr=1234567")) ?? []
        withKnownIssue("MathSciNet needs a subscription", isIntermittent: true) { #expect(!found.isEmpty) }
    }
    @Test func researchGateByTitle() async throws {
        #expect(try await titles("https://www.researchgate.net/publication/284882064_Deep_Residual_Learning_for_Image_Recognition").first?.contains("Residual") == true)
    }
    @Test func ambiguousTitleImportsNothing() async throws {
        #expect(try await SiteImporters.crossrefTitleMatch("Deep Learning") == nil)
    }
}

/// A fake site: a bot-check page unless the request carries the cookie a browser got.
final class CheckingSite: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "check.example" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let passed = request.value(forHTTPHeaderField: "Cookie") == "anubis-auth=ok"
            && request.value(forHTTPHeaderField: "User-Agent") == "TestBrowser/1"
        let body = passed ? "@article{a, title = {Behind the check}}" : "<html><head><title>Making sure you&#39;re not a bot!</title></head></html>"
        let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite(.serialized) struct BrowserCheckTests {
    let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [CheckingSite.self]
        return URLSession(configuration: c)
    }()
    let url = URL(string: "https://check.example/rec/a.bib")!

    @Test func withoutABrowserSessionItSaysWhatToDo() async {
        BibNetwork.browserSessionProvider = nil
        await #expect(throws: BrowserCheckError.self) { try await BibNetwork.text(url, session: session) }
        await #expect(throws: BrowserCheckError.self) { try await SiteImporters.entries(url: url, session: session) }
        #expect(BrowserCheckError(host: "dblp.org").errorDescription?.contains("Web group") == true)
    }

    @Test func retriesWithTheWebGroupSession() async throws {
        BibNetwork.browserSessionProvider = { host in host == "check.example" ? ("anubis-auth=ok", "TestBrowser/1") : nil }
        defer { BibNetwork.browserSessionProvider = nil }
        #expect(try await BibNetwork.text(url, session: session).contains("Behind the check"))
        #expect(try await SiteImporters.entries(url: url, session: session).first?["title"] == "Behind the check")
    }

    @Test func detection() {
        #expect(BibNetwork.isBrowserCheck("<title>Just a moment...</title>"))
        #expect(!BibNetwork.isBrowserCheck("@article{a, title = {Making sure}}"))
    }
}

@Suite struct TextAssignmentTests {
    func v(_ s: String, _ f: String, _ existing: String? = nil) -> String? { TextAssignment.value(s, for: f, existing: existing) }

    @Test func people() {
        #expect(v("A. Vaswani, N. Shazeer, and N. Parmar.", "author") == "A. Vaswani and N. Shazeer and N. Parmar")
        #expect(v("Knuth, Donald E.", "author") == "Knuth, Donald E.")
        #expect(v("Smith, J.; Jones, K.", "author") == "Smith, J. and Jones, K.")
        #expect(v("Kernighan & Ritchie", "author") == "Kernighan and Ritchie")
        #expect(v("Leslie Lamport", "author", "Donald E. Knuth") == "Donald E. Knuth and Leslie Lamport")
    }

    @Test func fields() {
        #expect(v("  Literate\n  Programming. ", "title") == "Literate Programming")
        #expect(v("“Attention Is All You Need”,", "title") == "Attention Is All You Need")
        #expect(v("27(2):97-111, 1984.", "year") == "1984")
        #expect(v("pp. 97 – 111.", "pages") == "97--111")
        #expect(v("Vol. 27", "volume") == "27")
        #expect(v("(2)", "number") == "2")
        #expect(v("https://doi.org/10.1093/comjnl/27.2.97", "doi") == "10.1093/comjnl/27.2.97")
        #expect(v("TeX; typesetting", "keywords", "literate programming") == "literate programming, TeX, typesetting")
        #expect(v("   ", "title") == nil)
    }
}

@Suite struct FieldValidatorTests {
    func i(_ f: String, _ v: String) -> FieldValidator.Issue? { FieldValidator.issue(field: f, value: v) }

    @Test func fixes() {
        #expect(i("pages", "97-111")?.fix == "97--111")
        #expect(i("pages", "97 – 111")?.fix == "97--111")
        #expect(i("pages", "pp. 97-111")?.fix == "97--111")
        #expect(i("pages", "97--111") == nil)
        #expect(i("pages", "e1002") == nil)
        #expect(i("year", "1984") == nil)
        #expect(i("year", "1984/85") == nil)
        #expect(i("year", "Spring 1984")?.fix == "1984")
        #expect(i("doi", "https://doi.org/10.1093/comjnl/27.2.97")?.fix == "10.1093/comjnl/27.2.97")
        #expect(i("doi", "10.1093/comjnl/27.2.97") == nil)
        #expect(i("doi", "not a doi")?.fix == nil)
        #expect(i("url", "www.example.org/paper")?.fix == "https://www.example.org/paper")
        #expect(i("url", "https://example.org") == nil)
        #expect(i("isbn", "978-0-201-52983-8") == nil)
        #expect(i("isbn", "0-201-52983-1") == nil)
        #expect(i("isbn", "978-0-201-52983-9") != nil)
        #expect(i("issn", "00104620")?.fix == "0010-4620")
        #expect(i("month", "January")?.fix == "1")
        #expect(i("month", "jan") == nil)
    }

    @Test func missing() {
        var e = BibEntry(type: "book", citeKey: "k")
        e.set("editor", string: "Ada Lovelace")
        e.set("title", string: "Notes")
        let missing = FieldValidator.missingRequired(e)
        #expect(!missing.contains("author") && missing.contains("publisher") && missing.contains("year"))
        #expect(BibNameParser.splitNames("Knuth, Donald and {Barnes and Noble} and Lamport") == ["Knuth, Donald", "{Barnes and Noble}", "Lamport"])
    }
}

@Suite struct FindReplacePreviewTests {
    @Test func previewAndApplySome() throws {
        var lib = BibParser.parse("""
        @article{a, title = {Deep Nets}, journal = {J. Mach. Learn.}}
        @article{b, title = {Shallow Nets}, journal = {J. Mach. Learn.}}
        """).library
        let fr = FindReplace(find: "J. Mach. Learn.", replace: "Journal of Machine Learning", field: "Journal")
        let changes = fr.changes(in: lib.entries)
        #expect(changes.count == 2)
        #expect(changes[0].old == "J. Mach. Learn." && changes[0].new == "Journal of Machine Learning")
        // Apply only the first one.
        let r = lib.apply([changes[0]])
        #expect(r == (1, 1))
        #expect(lib.entry(citeKey: "a")?.string("journal", macros: .none) == "Journal of Machine Learning")
        #expect(lib.entry(citeKey: "b")?.string("journal", macros: .none) == "J. Mach. Learn.")
        // Cite keys are renamed too.
        let keys = FindReplace(find: "a", replace: "alpha", field: SmartCondition.citeKeyKey, mode: .wholeField).changes(in: lib.entries)
        #expect(keys.count == 1 && keys[0].new == "alpha")
    }
}

@Suite struct SmartGroupSuggestionTests {
    @Test func suggestionsMatchWhatTheySay() {
        let lib = BibParser.parse("""
        @article{withdoi, title = {A}, doi = {10.1/x}, read = {1}, rating = {5}}
        @article{bare, title = {B}, rating = {2}}
        """).library
        let ctx = SmartContext()
        func names(_ title: String) -> [String] {
            let g = SmartGroup.suggestions.first { $0.group.name == title }!.group
            return lib.entries.filter { g.matches($0, context: ctx) }.map(\.citeKey)
        }
        #expect(names("Missing DOI") == ["bare"])
        #expect(names("Unread") == ["bare"])
        #expect(names("Rated 4 or More") == ["withdoi"])
        #expect(names("No PDF") == ["withdoi", "bare"])
    }
}

@Suite struct UpdateCheckerTests {
    @Test func versions() throws {
        let v = { (s: String) in try #require(AppVersion(s)) }
        #expect(try v("v0.2.0") < v("0.3.0"))
        #expect(try v("0.10.0") > v("0.9.9"))
        #expect(try v("1.0") == v("1.0.0"))
        #expect(try v("1.0.0-beta.2") < v("1.0.0"))
        #expect(try v("1.0.0-beta.2") < v("1.0.0-beta.10"))
        #expect(AppVersion("nightly") == nil)
    }

    @Test func parsesGitHubRelease() throws {
        let json = """
        {"tag_name": "v0.3.0", "name": "BibStudio 0.3.0", "html_url": "https://github.com/GreyNinja92/BibStudio/releases/tag/v0.3.0",
         "body": "## Highlights\\n- New editor", "published_at": "2026-12-20T10:00:00Z",
         "assets": [{"name": "BibStudio-0.3.0.zip.sha256", "browser_download_url": "https://example.org/a.sha256"},
                    {"name": "BibStudio-0.3.0.zip", "browser_download_url": "https://example.org/BibStudio-0.3.0.zip"}]}
        """
        let r = try #require(UpdateChecker.parse(Data(json.utf8)))
        #expect(r.version.description == "0.3.0")
        #expect(r.name == "BibStudio 0.3.0")
        #expect(r.downloadURL?.lastPathComponent == "BibStudio-0.3.0.zip")
        #expect(r.notes.hasPrefix("## Highlights"))
        #expect(r.published != nil)
    }
}
