import Foundation

/// BibDesk's "Match Files": finds the publications an unlinked file (usually a
/// PDF) most likely belongs to, from the file's text and metadata.
///
/// BibDesk searched a SearchKit index of the files for each publication's title
/// AND first author. This scores the same evidence directly: a DOI in the file
/// that matches the publication decides it; otherwise the share of the title's
/// significant words found in the file, plus its first author and year.
public struct FileMatcher: Sendable {
    public struct Match: Sendable, Hashable {
        public let entryID: UUID
        /// 0…1. Above ~0.6 is a likely match; 1 is a DOI match or every title word plus author.
        public let score: Double
        public let reason: String
    }

    struct Candidate: Sendable {
        let id: UUID
        let doi: String?
        let arXiv: String?
        let titleWords: [String]
        let titlePhrase: String
        let author: String?
        let year: String?
    }

    let candidates: [Candidate]
    let byWord: [String: [Int]]

    public init(entries: [BibEntry], macros: MacroResolver = .standard) {
        var cands: [Candidate] = []
        var byWord: [String: [Int]] = [:]
        for e in entries {
            let title = e.title(macros: macros)
            let words = Self.significantWords(title)
            let phrase = Self.words(title).joined(separator: " ")
            let author = e.people(macros: macros).first(where: { !$0.isOthers }).map { BibQuery.foldUnicode($0.plainLastName) }
            let year = e.year(macros: macros)
            let doi = e.string("doi", macros: .none).map(BibQuery.normalizedDOI)
            let arXiv = e.string("eprint", macros: .none).map(Self.normalizedArXiv)
            guard !words.isEmpty || doi != nil || arXiv != nil else { continue }
            let i = cands.count
            cands.append(Candidate(id: e.id, doi: doi, arXiv: arXiv, titleWords: words, titlePhrase: phrase,
                                   author: author.flatMap { $0.isEmpty ? nil : $0 }, year: year.isEmpty ? nil : year))
            for w in Set(words) { byWord[w, default: []].append(i) }
        }
        candidates = cands
        self.byWord = byWord
    }

    /// The best matches for a file, most likely first. `text` is the file's text
    /// (the first pages are enough) and `title` its metadata title, if any.
    public func matches(text: String, title: String? = nil, limit: Int = 5, threshold: Double = 0.45) -> [Match] {
        let body = [title ?? "", text].joined(separator: "\n")
        let tokens = Self.words(body)
        let tokenSet = Set(tokens)
        let joined = " " + tokens.joined(separator: " ") + " "
        let ids = ReferenceIdentifier.detectAll(in: body)
        let dois = Set(ids.compactMap { id -> String? in
            if case .doi(let d) = id { return BibQuery.normalizedDOI(d) } else { return nil }
        })
        let arXivs = Set(ids.compactMap { id -> String? in
            if case .arXiv(let a) = id { return Self.normalizedArXiv(a) } else { return nil }
        })

        // Only publications sharing at least one significant word, or a DOI, can match.
        var pool = Set<Int>()
        for w in tokenSet { if let l = byWord[w] { pool.formUnion(l) } }
        if !dois.isEmpty || !arXivs.isEmpty {
            for (i, c) in candidates.enumerated() where c.doi.map(dois.contains) == true || c.arXiv.map(arXivs.contains) == true { pool.insert(i) }
        }

        var out: [Match] = []
        for i in pool {
            let c = candidates[i]
            if let d = c.doi, dois.contains(d) {
                out.append(Match(entryID: c.id, score: 1, reason: "DOI \(d)"))
                continue
            }
            if let a = c.arXiv, arXivs.contains(a) {
                out.append(Match(entryID: c.id, score: 1, reason: "arXiv:\(a)"))
                continue
            }
            guard !c.titleWords.isEmpty else { continue }
            let found = c.titleWords.filter(tokenSet.contains).count
            var titleScore = Double(found) / Double(c.titleWords.count)
            // The whole title as a phrase is much stronger than scattered words.
            let phrase = c.titlePhrase.count >= 12 && joined.contains(" \(c.titlePhrase) ")
            if phrase { titleScore = 1 }
            // Short titles match by chance: require the phrase.
            if c.titleWords.count < 3 && !phrase { continue }
            let hasAuthor = c.author.map { a in Self.words(a).allSatisfy(tokenSet.contains) } ?? false
            let hasYear = c.year.map(tokenSet.contains) ?? false
            var score = titleScore * 0.75 + (hasAuthor ? 0.2 : 0) + (hasYear ? 0.05 : 0)
            if titleScore < 0.6 { score *= 0.5 }
            guard score >= threshold else { continue }
            var why = phrase ? "title" : "\(found) of \(c.titleWords.count) title words"
            if hasAuthor { why += ", author" }
            if hasYear { why += ", year" }
            out.append(Match(entryID: c.id, score: min(1, score), reason: why))
        }
        return Array(out.sorted { $0.score != $1.score ? $0.score > $1.score : $0.entryID.uuidString < $1.entryID.uuidString }.prefix(limit))
    }

    /// Matches many files at once, giving each publication to at most the file
    /// that matches it best (so two files don't both claim one publication).
    public func assign(_ files: [(key: String, text: String, title: String?)]) -> [String: Match] {
        var all: [(String, Match)] = []
        for f in files { for m in matches(text: f.text, title: f.title) { all.append((f.key, m)) } }
        all.sort { $0.1.score > $1.1.score }
        var used = Set<UUID>(), done = Set<String>(), out: [String: Match] = [:]
        for (k, m) in all where !done.contains(k) && !used.contains(m.entryID) {
            out[k] = m; done.insert(k); used.insert(m.entryID)
        }
        return out
    }

    // MARK: Text

    static func normalizedArXiv(_ s: String) -> String {
        var a = s.trimmingCharacters(in: .whitespaces).lowercased()
        if a.hasPrefix("arxiv:") { a.removeFirst(6) }
        if let r = a.range(of: #"v\d+$"#, options: .regularExpression) { a.removeSubrange(r) }
        return a
    }

    static let stopWords: Set<String> = [
        "a", "an", "the", "of", "and", "or", "in", "on", "for", "to", "with", "by", "from", "at", "as",
        "is", "are", "its", "into", "via", "using", "towards", "toward", "about", "between", "under", "over",
        "der", "die", "das", "und", "le", "la", "les", "de", "des", "du", "et", "en", "un", "une",
    ]

    /// Folded words of letters and digits.
    static func words(_ s: String) -> [String] {
        var out: [String] = []
        var cur = String.UnicodeScalarView()
        for u in BibQuery.foldUnicode(s).unicodeScalars {
            if u.properties.isAlphabetic || u.properties.numericType != nil { cur.append(u) }
            else if !cur.isEmpty { out.append(String(cur)); cur = String.UnicodeScalarView() }
        }
        if !cur.isEmpty { out.append(String(cur)) }
        return out
    }

    static func significantWords(_ s: String) -> [String] {
        words(s).filter { $0.count > 2 && !stopWords.contains($0) }
    }
}
