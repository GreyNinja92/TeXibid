import Foundation

/// Text encodings for .bib files, as BibDesk handles them: a file is read in
/// the encoding it was written in and saved back in it, with characters the
/// encoding can't hold written as TeX (ö → {\"o}).
public enum TextEncodings {
    static func cf(_ e: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(e.rawValue)))
    }

    /// The encodings offered in menus and settings.
    public static let choices: [String.Encoding] = [
        .utf8, .utf16,
        .macOSRoman, .windowsCP1252, .isoLatin1,
        .isoLatin2, .windowsCP1250,
        cf(.isoLatin9), cf(.isoLatin7),
        .windowsCP1251, cf(.KOI8_R), cf(.isoLatinCyrillic),
        .windowsCP1253, cf(.isoLatinGreek),
        .windowsCP1254,
        .shiftJIS, .japaneseEUC, .iso2022JP,
        cf(.GB_18030_2000), cf(.big5),
        cf(.EUC_KR),
    ]

    public static func name(_ e: String.Encoding) -> String { String.localizedName(of: e) }

    public struct Decoded: Sendable {
        public var text: String
        public var encoding: String.Encoding
    }

    /// Reads file data: a Unicode byte-order mark, then UTF-8, then the encoding
    /// named in BibDesk's "Saved with string encoding …" header, then `fallback`,
    /// then Windows Latin 1 and ISO Latin 1 (which accepts any bytes).
    public static func decode(_ data: Data, fallback: String.Encoding = .windowsCP1252) -> Decoded {
        if data.starts(with: [0xEF, 0xBB, 0xBF]), let s = String(data: data.dropFirst(3), encoding: .utf8) { return Decoded(text: s, encoding: .utf8) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let s = String(data: data, encoding: .utf16) {
            return Decoded(text: s, encoding: .utf16)
        }
        if let s = String(data: data, encoding: .utf8) { return Decoded(text: s, encoding: .utf8) }
        if let named = encodingNamedInHeader(data), let s = String(data: data, encoding: named) { return Decoded(text: s, encoding: named) }
        for e in [fallback, .windowsCP1252, .isoLatin1] {
            if let s = String(data: data, encoding: e) { return Decoded(text: s, encoding: e) }
        }
        return Decoded(text: String(decoding: data, as: UTF8.self), encoding: .utf8)
    }

    /// BibDesk writes "%% Saved with string encoding Western (Mac OS Roman)" near the top.
    static func encodingNamedInHeader(_ data: Data) -> String.Encoding? {
        let head = String(decoding: data.prefix(4096).filter { $0 < 0x80 }, as: UTF8.self)
        guard let r = head.range(of: #"Saved with string encoding ([^\n\r]+)"#, options: .regularExpression) else { return nil }
        let name = head[r].replacingOccurrences(of: "Saved with string encoding", with: "").trimmingCharacters(in: .whitespaces)
        return choices.first { self.name($0).caseInsensitiveCompare(name) == .orderedSame }
            ?? allNamed[name.lowercased()]
    }

    /// Every encoding macOS knows, by localized name (for headers naming a rarer one).
    static let allNamed: [String: String.Encoding] = {
        var out: [String: String.Encoding] = [:]
        var p = CFStringGetListOfAvailableEncodings()
        while let e = p?.pointee, e != kCFStringEncodingInvalidId {
            let ns = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(e))
            out[String.localizedName(of: ns).lowercased()] = ns
            p = p?.advanced(by: 1)
        }
        return out
    }()

    public struct UnencodableError: LocalizedError, Sendable {
        public var encoding: String.Encoding
        public var characters: [Character]
        public var errorDescription: String? {
            let list = characters.prefix(8).map { "“\($0)”" }.joined(separator: ", ") + (characters.count > 8 ? "…" : "")
            return "The library contains characters that \(TextEncodings.name(encoding)) can’t store and that have no TeX form: \(list). Save it as Unicode (UTF-8) with Library ▸ Text Encoding, or remove them."
        }
    }

    /// Encodes text for saving. Characters the encoding can't hold are written as
    /// TeX, as BibDesk does; any left over make it throw.
    public static func encode(_ text: String, as encoding: String.Encoding) throws -> Data {
        if let d = text.data(using: encoding, allowLossyConversion: false) { return d }
        var out = ""
        var missing: [Character] = []
        for ch in text {
            let s = String(ch)
            if s.canBeConverted(to: encoding) { out += s; continue }
            let tex = TeXConverter.toTeX(s)
            if tex != s, tex.canBeConverted(to: encoding) { out += tex } else if !missing.contains(ch) { missing.append(ch) }
        }
        guard missing.isEmpty, let d = out.data(using: encoding, allowLossyConversion: false) else {
            throw UnencodableError(encoding: encoding, characters: missing)
        }
        return d
    }
}
