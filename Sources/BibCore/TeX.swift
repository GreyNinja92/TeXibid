import Foundation

/// Converts TeX markup in field values into plain Unicode text for display,
/// searching and sorting. This is deliberately lossy: the stored value is never changed.
public enum TeX {

    /// `{\"o}`, `\'{e}`, `--`, `\emph{x}` → `ö`, `é`, `–`, `x`.
    public static func toUnicode(_ input: String) -> String {
        // Fast path: nothing TeX-like in the bytes (the common case for most fields).
        guard input.utf8.contains(where: { specialBytes[Int($0)] }) else { return input }
        var input = input
        // The user's own conversions come first (Settings ▸ TeX ▸ Character Conversions).
        let custom = TeXConverter.custom
        if !custom.isEmpty, input.contains("\\") {
            for (ch, tex) in custom.sorted(by: { $0.value.count > $1.value.count }) where input.contains(tex) {
                input = input.replacingOccurrences(of: tex, with: String(ch))
            }
            guard input.utf8.contains(where: { specialBytes[Int($0)] }) else { return input }
        }
        var p = Converter(Array(input.unicodeScalars))
        let out = p.convert()
        // Precomposition is only needed when accent commands produced combining marks.
        return p.usedAccent ? out.precomposedStringWithCanonicalMapping : out
    }

    /// Bytes that can start TeX markup: \ { } ~ - ` ' $ and whitespace control characters.
    static let specialBytes: [Bool] = {
        var t = [Bool](repeating: false, count: 256)
        for c in "\\{}~-`'$\n\r\t".utf8 { t[Int(c)] = true }
        return t
    }()

    /// Strips TeX and folds diacritics to ASCII, e.g. for cite keys: `Gödel` → `Godel`.
    public static func toASCII(_ input: String) -> String {
        let u = toUnicode(input)
        if u.utf8.allSatisfy({ $0 < 0x80 }) { return u }
        var s = u.applyingTransform(.toLatin, reverse: false) ?? u
        s = s.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let special: [Character: String] = ["ß": "ss", "æ": "ae", "Æ": "AE", "œ": "oe", "Œ": "OE", "ø": "o", "Ø": "O", "ł": "l", "Ł": "L", "đ": "d", "Đ": "D", "ı": "i", "þ": "th", "Þ": "Th"]
        return String(s.flatMap { special[$0].map(Array.init) ?? [$0] })
    }

    // Combining marks for accent commands.
    static let accents: [String: Unicode.Scalar] = [
        "`": "\u{0300}", "'": "\u{0301}", "^": "\u{0302}", "~": "\u{0303}", "=": "\u{0304}",
        "u": "\u{0306}", ".": "\u{0307}", "\"": "\u{0308}", "r": "\u{030A}", "H": "\u{030B}",
        "v": "\u{030C}", "d": "\u{0323}", "c": "\u{0327}", "k": "\u{0328}", "b": "\u{0331}",
    ]

    // Letter-like commands.
    static let symbols: [String: String] = [
        "ss": "ß", "SS": "SS", "o": "ø", "O": "Ø", "ae": "æ", "AE": "Æ", "oe": "œ", "OE": "Œ",
        "aa": "å", "AA": "Å", "l": "ł", "L": "Ł", "i": "ı", "j": "ȷ", "dh": "ð", "DH": "Ð",
        "th": "þ", "TH": "Þ", "ng": "ŋ", "NG": "Ŋ",
        "&": "&", "%": "%", "$": "$", "#": "#", "_": "_", "{": "{", "}": "}", " ": " ",
        "textendash": "–", "textemdash": "—", "textellipsis": "…", "ldots": "…", "dots": "…",
        "textquoteleft": "‘", "textquoteright": "’", "textquotedblleft": "“", "textquotedblright": "”",
        "guillemotleft": "«", "guillemotright": "»", "S": "§", "P": "¶", "copyright": "©",
        "textregistered": "®", "texttrademark": "™", "textdegree": "°", "pounds": "£", "euro": "€",
        "TeX": "TeX", "LaTeX": "LaTeX", "LaTeXe": "LaTeX2ε", "BibTeX": "BibTeX", "AmS": "AMS",
        "slash": "/", "textbackslash": "\\", "textasciitilde": "~", "textbar": "|",
        // Common math symbols seen in titles.
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε",
        "zeta": "ζ", "eta": "η", "theta": "θ", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν",
        "xi": "ξ", "pi": "π", "rho": "ρ", "sigma": "σ", "tau": "τ", "phi": "φ", "varphi": "φ",
        "chi": "χ", "psi": "ψ", "omega": "ω", "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ",
        "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        "infty": "∞", "times": "×", "cdot": "·", "pm": "±", "leq": "≤", "le": "≤", "geq": "≥",
        "ge": "≥", "neq": "≠", "ne": "≠", "approx": "≈", "sim": "∼", "to": "→", "rightarrow": "→",
        "leftarrow": "←", "in": "∈", "subset": "⊂", "cup": "∪", "cap": "∩", "sqrt": "√",
        "sum": "∑", "prod": "∏", "int": "∫", "partial": "∂", "nabla": "∇", "ell": "ℓ",
        "log": "log", "exp": "exp", "sin": "sin", "cos": "cos", "max": "max", "min": "min",
    ]

    // Commands whose single argument is kept and the command dropped.
    static let passthrough: Set<String> = [
        "emph", "textit", "textbf", "textsc", "texttt", "textrm", "textsf", "textup", "textsl",
        "mathrm", "mathit", "mathbf", "mathsf", "mathtt", "mathcal", "mathbb", "mathfrak",
        "text", "mbox", "hbox", "textnormal", "url", "uppercase", "lowercase", "MakeUppercase",
        "MakeLowercase", "enquote", "noopsort", "bibnamefont", "textsuperscript", "textsubscript",
        "boldsymbol", "operatorname", "ensuremath", "NoCaseChange", "nocite",
    ]

    // Commands dropped together with their argument.
    static let dropWithArg: Set<String> = ["noop", "SortNoop", "sortnoop", "hspace", "vspace", "label"]

    // Declarations dropped without arguments.
    static let dropBare: Set<String> = [
        "em", "it", "bf", "sc", "tt", "rm", "sf", "sl", "relax", "protect", "/", ",", ";",
        "!", "quad", "qquad", "displaystyle", "normalfont", "itshape", "bfseries", "scshape",
        "upshape", "mdseries", "small", "footnotesize", "large", "Large", "selectlanguage",
    ]

    private struct Converter {
        let s: [Unicode.Scalar]
        var i = 0
        var usedAccent = false
        init(_ s: [Unicode.Scalar]) { self.s = s }

        var cur: Unicode.Scalar? { i < s.count ? s[i] : nil }
        func peek(_ k: Int = 1) -> Unicode.Scalar? { i + k < s.count ? s[i + k] : nil }

        mutating func convert() -> String {
            var out = String.UnicodeScalarView()
            while let c = cur {
                switch c {
                case "\\":
                    out.append(contentsOf: command().unicodeScalars)
                case "{", "}", "$":
                    i += 1
                case "~":
                    out.append(" "); i += 1
                case "-":
                    if peek() == "-" && peek(2) == "-" { out.append("—"); i += 3 }
                    else if peek() == "-" { out.append("–"); i += 2 }
                    else { out.append("-"); i += 1 }
                case "`" where peek() == "`":
                    out.append("“"); i += 2
                case "'" where peek() == "'":
                    out.append("”"); i += 2
                case "\n", "\r", "\t":
                    if out.last != " " { out.append(" ") }
                    i += 1
                case " ":
                    if out.last != " " { out.append(" ") }
                    i += 1
                default:
                    out.append(c); i += 1
                }
            }
            // Trim spaces without bridging to Foundation.
            while out.first == " " { out.removeFirst() }
            while out.last == " " { out.removeLast() }
            return String(out)
        }

        /// Reads `{...}` or a single character; returns the converted argument.
        mutating func argument() -> String {
            while cur == " " { i += 1 }
            guard let c = cur else { return "" }
            if c == "{" {
                i += 1
                let start = i
                var depth = 1
                while let ch = cur {
                    if ch == "{" { depth += 1 } else if ch == "}" { depth -= 1; if depth == 0 { break } }
                    i += 1
                }
                let inner = Array(s[start..<min(i, s.count)])
                i += 1
                var sub = Converter(inner)
                let r = sub.convert()
                if sub.usedAccent { usedAccent = true }
                return r
            }
            if c == "\\" { return command() }
            i += 1
            return String(c)
        }

        mutating func skipArgument() { _ = argument() }

        mutating func command() -> String {
            i += 1 // backslash
            guard let c = cur else { return "" }
            var name: String
            if c.properties.isAlphabetic && c.isASCII {
                var n = String.UnicodeScalarView()
                while let ch = cur, ch.isASCII, ch.properties.isAlphabetic { n.append(ch); i += 1 }
                name = String(n)
                // A space after a control word is swallowed.
                if cur == " " && !TeX.accents.keys.contains(name) { i += 1 }
            } else {
                name = String(c)
                i += 1
            }

            if let mark = TeX.accents[name] {
                usedAccent = true
                let arg = argument()
                guard var first = arg.unicodeScalars.first else { return String(Character(mark)) }
                if first == "ı" { first = "i" } else if first == "ȷ" { first = "j" }
                var view = String.UnicodeScalarView([first, mark])
                view.append(contentsOf: arg.unicodeScalars.dropFirst())
                return String(view)
            }
            if let sym = TeX.symbols[name] { return sym }
            if TeX.passthrough.contains(name) { return argument() }
            if TeX.dropWithArg.contains(name) { skipArgument(); return "" }
            if TeX.dropBare.contains(name) { return "" }
            if name == "href" { skipArgument(); return argument() }
            // Unknown command: drop the command name, keep any argument text.
            return ""
        }
    }
}
