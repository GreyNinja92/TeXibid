import Foundation

/// BibDesk's format-string language (BDSKFormatParser), used for cite keys and
/// for AutoFile paths.
///
/// Specifiers:
/// - `%a[sep][etal]N M` last names of the first N authors, M chars each (`%p` falls back to editors)
/// - `%A[sep][namesep][etal]N` last names with first initial (`%P` falls back to editors)
/// - `%tN` title, first N chars; `%T[small]N` first N title words longer than `small`
/// - `%y` / `%Y` year, `%m` month
/// - `%k[slash][sep]N` first N keywords
/// - `%f{Field}[slash]N` any field (`Cite Key`, `BibTeX Type` too), first N chars
/// - `%w{Field}[sepchars][slash][sep]N` first N words of a field
/// - `%c{Field}` acronym of a field
/// - `%s{Field}[yes][no][mixed]N` boolean / tri-state field
/// - `%i{Key}N` document info value
/// - `%l` / `%L` original file name without / with extension, `%e` / `%E` extension with / without period
/// - `%b` .bib document file name
/// - `%rN` / `%RN` / `%dN` random lowercase / uppercase / digits
/// - `%u[pre][suf]N`, `%U`, `%n` unique suffix (N = 0: only when needed)
/// - `%0`–`%9`, `%%`, `%[`, `%]`, `%-` literal characters
public struct FormatParser: Sendable {
    public enum Purpose: Sendable { case citeKey, localFile }

    public var format: String
    public var purpose: Purpose
    public var lowercase: Bool

    /// Inputs that only some specifiers need.
    public struct Context: Sendable {
        public var macros: MacroResolver = .standard
        public var originalFile: URL? = nil
        public var documentURL: URL? = nil
        public var documentInfo: [String: String] = [:]
        public init(macros: MacroResolver = .standard, originalFile: URL? = nil, documentURL: URL? = nil, documentInfo: [String: String] = [:]) {
            self.macros = macros; self.originalFile = originalFile; self.documentURL = documentURL; self.documentInfo = documentInfo
        }
    }

    public init(format: String, purpose: Purpose = .citeKey, lowercase: Bool = false) {
        self.format = format
        self.purpose = purpose
        self.lowercase = lowercase
    }

    static let keyAllowed: Set<Character> = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_:./+")

    func sanitize(_ s: String) -> String {
        switch purpose {
        case .citeKey:
            return String(TeX.toASCII(s).filter { Self.keyAllowed.contains($0) })
        case .localFile:
            // Keep Unicode letters but drop TeX and characters that are unsafe in file names.
            return TeX.toUnicode(s).filter { !":/\\\0\n\r\t*?\"<>|".contains($0) }
                .trimmingCharacters(in: .whitespaces)
        }
    }

    /// Path components from `[slash]` options are joined with '/' only for files.
    func sanitizeSlash(_ s: String) -> String {
        purpose == .localFile ? s.replacingOccurrences(of: "/", with: "-") : s
    }

    /// Evaluates the format. `isTaken` reports collisions for the unique specifier.
    public func evaluate(for entry: BibEntry, context ctx: Context = Context(), isTaken: (String) -> Bool) -> String {
        var s = Substring(format)
        var base = ""
        var unique: (kind: Character, prefix: String, suffix: String, count: Int)? = nil
        var afterUnique = ""
        var rng = SystemRandomNumberGenerator()

        func append(_ str: String) {
            if unique == nil { base += str } else { afterUnique += str }
        }
        func scanOpt() -> String? {
            guard s.first == "[" else { return nil }
            s.removeFirst()
            var out = ""
            while let c = s.first, c != "]" { out.append(c); s.removeFirst() }
            if s.first == "]" { s.removeFirst() }
            return out
        }
        func scanNumber() -> Int? {
            let digits = s.prefix(while: \.isNumber)
            guard !digits.isEmpty else { return nil }
            s.removeFirst(digits.count)
            return Int(digits)
        }
        func scanBraced() -> String? {
            guard s.first == "{" else { return nil }
            s.removeFirst()
            var out = ""
            while let c = s.first, c != "}" { out.append(c); s.removeFirst() }
            if s.first == "}" { s.removeFirst() }
            return out
        }
        func field(_ name: String) -> String? {
            switch name {
            case "Cite Key": return entry.citeKey
            case "BibTeX Type": return entry.normalizedType
            default: return entry.string(name, macros: ctx.macros)
            }
        }
        func random(_ alphabet: String, _ n: Int) -> String {
            String((0..<max(n, 1)).map { _ in alphabet.randomElement(using: &rng)! })
        }

        while let c = s.first {
            s.removeFirst()
            guard c == "%" else {
                append(purpose == .localFile && c == "/" ? "/" : sanitize(String(c)))
                continue
            }
            guard let spec = s.first else { break }
            s.removeFirst()
            switch spec {
            case "a", "p":
                let sep = scanOpt() ?? ""
                let etal = scanOpt() ?? ""
                let n = scanNumber() ?? 0
                let chars = scanNumber() ?? 0
                var people = entry.names("author", macros: ctx.macros)
                if people.isEmpty && spec == "p" { people = entry.names("editor", macros: ctx.macros) }
                people.removeAll(where: \.isOthers)
                guard !people.isEmpty else { break }
                let count = (n == 0 || n > people.count) ? people.count : n
                let names = people.prefix(count).map { p -> String in
                    let last = sanitizeSlash(sanitize(p.plainLastName))
                    return chars > 0 ? String(last.prefix(chars)) : last
                }
                append(names.joined(separator: sep) + (count < people.count ? etal : ""))
            case "A", "P":
                let sep = scanOpt() ?? ";"
                let nameSep = scanOpt() ?? "."
                let etal = scanOpt() ?? ""
                let n = scanNumber() ?? 0
                var people = entry.names("author", macros: ctx.macros)
                if people.isEmpty && spec == "P" { people = entry.names("editor", macros: ctx.macros) }
                people.removeAll(where: \.isOthers)
                guard !people.isEmpty else { break }
                let count = (n == 0 || n > people.count) ? people.count : n
                let names = people.prefix(count).map { p -> String in
                    let last = sanitizeSlash(sanitize(p.plainLastName))
                    let first = sanitize(p.firstName)
                    return first.isEmpty ? last : last + nameSep + String(first.prefix(1))
                }
                append(names.joined(separator: sep) + (count < people.count ? etal : ""))
            case "t":
                let n = scanNumber() ?? 0
                let t = sanitizeSlash(sanitize(entry.title(macros: ctx.macros)))
                append(n > 0 ? String(t.prefix(n)) : t)
            case "T":
                let small = scanOpt().flatMap { Int($0) }
                let n = scanNumber() ?? 0
                var words = entry.title(macros: ctx.macros).split(whereSeparator: \.isWhitespace).map { sanitizeSlash(sanitize(String($0))) }.filter { !$0.isEmpty }
                if let small { words = words.filter { $0.count > small } }
                if n > 0 { words = Array(words.prefix(n)) }
                append(words.joined(separator: purpose == .localFile ? " " : ""))
            case "y":
                let y = entry.year(macros: ctx.macros).filter(\.isNumber)
                if !y.isEmpty { append(String(y.suffix(2))) }
            case "Y":
                let y = entry.year(macros: ctx.macros).filter(\.isNumber)
                if !y.isEmpty { append(String(y.prefix(4))) }
            case "m":
                if let m = entry.string("month", macros: ctx.macros) {
                    append(String(format: "%02d", Self.monthNumber(m) ?? 1))
                }
            case "k":
                let slash = scanOpt() ?? "-"
                let sep = scanOpt() ?? ""
                let n = scanNumber() ?? 0
                var kws = entry.keywords.map { sanitize($0).replacingOccurrences(of: "/", with: slash) }
                if n > 0 { kws = Array(kws.prefix(n)) }
                append(kws.joined(separator: sep))
            case "f":
                let name = scanBraced() ?? ""
                let slash = scanOpt() ?? "-"
                let n = scanNumber() ?? 0
                if let v = field(name) {
                    let t = sanitize(v).replacingOccurrences(of: "/", with: slash)
                    append(n > 0 ? String(t.prefix(n)) : t)
                }
            case "w":
                let name = scanBraced() ?? ""
                let sepChars = scanOpt() ?? " "
                let slash = scanOpt() ?? "-"
                let sep = scanOpt() ?? ""
                let n = scanNumber() ?? 0
                if let v = field(name) {
                    var words = TeX.toUnicode(v).components(separatedBy: CharacterSet(charactersIn: sepChars.isEmpty ? " " : sepChars))
                        .map { sanitize($0).replacingOccurrences(of: "/", with: slash) }.filter { !$0.isEmpty }
                    if n > 0 { words = Array(words.prefix(n)) }
                    append(words.joined(separator: sep))
                }
            case "c":
                let name = scanBraced() ?? ""
                if let v = field(name) {
                    let acronym = TeX.toUnicode(v).split(whereSeparator: { $0.isWhitespace || $0 == "-" })
                        .filter { $0.count > 3 || ($0.first?.isUppercase ?? false) }
                        .compactMap { $0.first }.map { String($0).uppercased() }.joined()
                    append(sanitize(acronym))
                }
            case "s":
                let name = scanBraced() ?? ""
                let yes = scanOpt() ?? ""
                let no = scanOpt() ?? ""
                let mixed = scanOpt() ?? ""
                let n = scanNumber() ?? 0
                let v: String
                switch TriState(fieldValue: field(name)) {
                case .on: v = yes
                case .off: v = no
                case .mixed: v = mixed
                }
                let t = sanitize(v)
                append(n > 0 ? String(t.prefix(n)) : t)
            case "i":
                let key = scanBraced() ?? ""
                let n = scanNumber() ?? 0
                if let v = ctx.documentInfo[key.lowercased()] {
                    let t = sanitize(v)
                    append(n > 0 ? String(t.prefix(n)) : t)
                }
            case "l":
                if let f = ctx.originalFile { append(sanitize(f.deletingPathExtension().lastPathComponent)) }
            case "L":
                if let f = ctx.originalFile { append(sanitize(f.lastPathComponent)) }
            case "e":
                if let f = ctx.originalFile, !f.pathExtension.isEmpty { append("." + f.pathExtension) }
            case "E":
                if let f = ctx.originalFile, !f.pathExtension.isEmpty { append(f.pathExtension) }
            case "b":
                if let d = ctx.documentURL { append(sanitize(d.deletingPathExtension().lastPathComponent)) }
            case "r":
                append(random("abcdefghijklmnopqrstuvwxyz", scanNumber() ?? 1))
            case "R":
                append(random("ABCDEFGHIJKLMNOPQRSTUVWXYZ", scanNumber() ?? 1))
            case "d":
                append(random("0123456789", scanNumber() ?? 1))
            case "u", "U", "n":
                if unique == nil {
                    let pre = scanOpt() ?? ""
                    let suf = scanOpt() ?? ""
                    let n = scanNumber() ?? 1
                    unique = (spec, pre, suf, n)
                }
            case "%", "[", "]", "-", "0", "1", "2", "3", "4", "5", "6", "7", "8", "9":
                append(String(spec))
            default:
                break // unknown specifier: ignored, as in BibDesk
            }
        }

        if lowercase {
            base = base.lowercased()
            afterUnique = afterUnique.lowercased()
            if unique?.kind == "U" { unique?.kind = "u" }
        }
        if purpose == .localFile { while base.hasPrefix("/") { base.removeFirst() } }

        // Never return an empty result.
        if base.isEmpty && afterUnique.isEmpty && unique == nil { unique = ("n", "", "", 0) }

        guard let u = unique else { return base + afterUnique }

        let alphabet: [Character]
        switch u.kind {
        case "U": alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        case "n": alphabet = Array("0123456789")
        default: alphabet = Array("abcdefghijklmnopqrstuvwxyz")
        }

        let plain = base + afterUnique
        if u.count == 0, !plain.isEmpty, !isTaken(plain) { return plain }

        // For numbers, "%n0" counts 1, 2, 3…; letters go a…z, aa…
        if u.kind == "n" && u.count == 0 {
            var i = 1
            while i < 100_000 {
                let candidate = base + u.prefix + String(i) + u.suffix + afterUnique
                if !isTaken(candidate) { return candidate }
                i += 1
            }
        }
        var length = max(u.count, 1)
        while length < 6 {
            var indices = Array(repeating: 0, count: length)
            while true {
                let suffix = String(indices.map { alphabet[$0] })
                let candidate = base + u.prefix + suffix + u.suffix + afterUnique
                if !isTaken(candidate) { return candidate }
                var pos = length - 1
                while pos >= 0 {
                    indices[pos] += 1
                    if indices[pos] < alphabet.count { break }
                    indices[pos] = 0
                    pos -= 1
                }
                if pos < 0 { break }
            }
            length += 1
        }
        return plain + UUID().uuidString.prefix(6)
    }

    static func monthNumber(_ s: String) -> Int? {
        if let n = Int(s.trimmingCharacters(in: .whitespaces)), (1...12).contains(n) { return n }
        let prefix = s.lowercased().prefix(3)
        let names = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        return names.firstIndex(of: String(prefix)).map { $0 + 1 }
    }
}

/// Generates cite keys (BibDesk's default format is `%a1:%Y%u2`; ours `%a1:%Y%u0`).
public struct CiteKeyGenerator: Sendable {
    public var format: String
    public var lowercase: Bool

    public static let defaultFormat = "%a1:%Y%u0"
    /// BibDesk's preset cite-key formats.
    public static let bibDeskPresets = ["%a1:%Y%u2", "%a1:%Y%u0", "%a33%y%m", "%a1%Y%t15"]

    public init(format: String = CiteKeyGenerator.defaultFormat, lowercase: Bool = false) {
        self.format = format
        self.lowercase = lowercase
    }

    public static func sanitize(_ s: String) -> String { FormatParser(format: "").sanitize(s) }

    /// Generates a key for `entry` that does not collide with `existingKeys`.
    /// The entry's own current key is never treated as a collision.
    public func generate(for entry: BibEntry, existingKeys: Set<String>, macros: MacroResolver = .standard) -> String {
        var taken = existingKeys
        taken.remove(entry.citeKey)
        return FormatParser(format: format, purpose: .citeKey, lowercase: lowercase)
            .evaluate(for: entry, context: .init(macros: macros)) { taken.contains($0) }
    }

    /// The fields the format reads (author/editor for %a/%A/%p/%P, title for %t/%T, …).
    public var fieldsUsed: [[String]] {
        var out: [[String]] = []
        let chars = Array(format)
        var i = 0
        while i < chars.count {
            if chars[i] == "%", i + 1 < chars.count {
                switch chars[i + 1] {
                case "a", "A": out.append(["author"])
                case "p", "P": out.append(["author", "editor"])
                case "t", "T": out.append(["title"])
                case "y", "Y": out.append(["year", "date"])
                case "m": out.append(["month"])
                case "k": out.append(["keywords"])
                case "f", "w", "c", "s":
                    if i + 2 < chars.count, chars[i + 2] == "{", let close = chars[(i + 3)...].firstIndex(of: "}") {
                        let name = String(chars[(i + 3)..<close])
                        if name != "Cite Key" && name != "BibTeX Type" { out.append([name.lowercased()]) }
                    }
                default: break
                }
                i += 2
            } else { i += 1 }
        }
        return out
    }

    /// BibDesk's "autogenerate the cite key when enough fields are supplied":
    /// every field the format uses has a value.
    public func hasEnoughFields(_ entry: BibEntry) -> Bool {
        let needed = fieldsUsed
        return !needed.isEmpty && needed.allSatisfy { alternatives in alternatives.contains { !(entry.value($0)?.isEmpty ?? true) } }
    }

    /// The key an edited entry should get automatically, or nil to keep its key.
    /// Only keys that were themselves generated (or placeholders) are replaced, so
    /// hand-written keys are never touched.
    public func autoKey(before: BibEntry, after: BibEntry, existingKeys: Set<String>, macros: MacroResolver = .standard) -> String? {
        guard hasEnoughFields(after) else { return nil }
        var keys = existingKeys
        keys.remove(before.citeKey)
        // Like BibDesk: only an empty/default key, or one this format produced, is
        // replaced. A key typed by hand is kept even if fields were missing.
        let wasGenerated = Self.isPlaceholder(before.citeKey) || generate(for: before, existingKeys: keys, macros: macros) == before.citeKey
        guard wasGenerated, after.citeKey == before.citeKey else { return nil }
        let new = generate(for: after, existingKeys: keys, macros: macros)
        return new == before.citeKey ? nil : new
    }

    /// True if the key is empty or looks like a placeholder that should be regenerated.
    public static func isPlaceholder(_ key: String) -> Bool {
        key.isEmpty || key.hasPrefix("cite-key") || key.hasPrefix("NewEntry")
    }
}
