import Foundation
import Synchronization

/// BibDesk's global macros: definitions every document can use without its own
/// `@string`, from the user's own list and from `.bib` / `.bst` macro files.
/// A document's `@string` definitions take precedence over global ones.
public struct GlobalMacros: Sendable, Equatable {
    /// Name → BibTeX expression (e.g. `jan # " 1"`, or `{Journal of Things}`).
    public var definitions: [String: String]
    /// `.bib` files (their `@string`s) and `.bst` styles (their `MACRO {…}{"…"}`s).
    public var files: [URL]

    public init(definitions: [String: String] = [:], files: [URL] = []) {
        self.definitions = definitions
        self.files = files
    }

    /// Builds the resolver: months, then file macros in order, then the user's definitions.
    public func resolver() -> MacroResolver {
        var r = MacroResolver()
        for url in files {
            guard let data = try? Data(contentsOf: url) else { continue }
            for (name, value) in Self.macros(inFile: url, text: BibParser.decode(data)) {
                r.definitions[name.lowercased()] = value.expanded(with: r)
            }
        }
        for (name, expr) in definitions.sorted(by: { $0.key < $1.key }) {
            let v = Self.parseExpression(expr)
            // Ignore definitions that refer to themselves (BibDesk does the same).
            if v.macroNames.contains(where: { $0.lowercased() == name.lowercased() }) { continue }
            r.definitions[name.lowercased()] = v.expanded(with: r)
        }
        return r
    }

    /// Parses a user-entered definition: a BibTeX expression, or plain text.
    public static func parseExpression(_ expr: String) -> BibValue {
        let t = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        if let v = try? BibParser.parseValueExpression(t) { return v }
        return BibValue(t)
    }

    /// Macro definitions in a `.bib` or `.bst` file, in file order.
    public static func macros(inFile url: URL, text: String) -> [(String, BibValue)] {
        switch url.pathExtension.lowercased() {
        case "bst": return macros(fromStyle: text).map { ($0.0, BibValue($0.1)) }
        default: return BibParser.parse(text).library.stringMacros.map { ($0.name, $0.value) }
        }
    }

    /// `MACRO {name} {"value"}` commands of a BibTeX style.
    public static func macros(fromStyle text: String) -> [(String, String)] {
        var out: [(String, String)] = []
        let ns = text as NSString
        guard let re = try? NSRegularExpression(pattern: #"MACRO\s*\{\s*([^{}\s]+)\s*\}\s*\{\s*"([^"]*)"\s*\}"#, options: [.caseInsensitive]) else { return out }
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out.append((ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2))))
        }
        return out
    }
}

extension MacroResolver {
    private static let globalStorage = Mutex(MacroResolver())

    /// Global macros applied beneath every library's own `@string`s. The app sets
    /// this from its preferences; it defaults to the month names only.
    public static var global: MacroResolver {
        get { globalStorage.withLock { $0 } }
        set { globalStorage.withLock { $0 = newValue } }
    }
}

extension BibLibrary {
    /// This library's `@string` definitions layered over `base` (later
    /// definitions may use earlier ones, and global ones).
    public func macroResolver(base: MacroResolver) -> MacroResolver {
        var resolver = base
        for m in stringMacros {
            resolver.definitions[m.name.lowercased()] = m.value.expanded(with: resolver)
        }
        return resolver
    }

    /// Macros used in fields that neither the document nor the global macros define.
    public func undefinedMacros(base: MacroResolver = .global) -> Set<String> {
        let r = macroResolver(base: base)
        var out = Set<String>()
        for e in entries {
            for f in e.fields {
                for n in f.value.macroNames where r.resolve(n) == nil { out.insert(n) }
            }
        }
        return out
    }
}
