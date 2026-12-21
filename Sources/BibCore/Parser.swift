import Foundation

public struct BibParseIssue: Hashable, Sendable, CustomStringConvertible {
    public var line: Int
    public var message: String
    public var description: String { "line \(line): \(message)" }
}

public struct BibParseResult: Sendable {
    public var library: BibLibrary
    public var issues: [BibParseIssue]
}

public struct BibParseError: Error, LocalizedError, Sendable {
    public var issue: BibParseIssue
    public var errorDescription: String? { issue.description }
}

/// A forgiving BibTeX parser.
///
/// It keeps every byte of the input: text between entries, comments and
/// chunks that fail to parse all become blocks, so saving an unedited file
/// reproduces it exactly.
public enum BibParser {

    public static func parse(_ text: String) -> BibParseResult {
        var p = Scanner(text)
        return p.parseFile()
    }

    public static func parse(data: Data) -> BibParseResult {
        parse(decode(data))
    }

    /// Decodes file data, trying UTF-8 first and falling back to Latin-1 / Mac Roman
    /// (older .bib files are frequently not UTF-8).
    public static func decode(_ data: Data) -> String {
        var d = data
        if d.starts(with: [0xEF, 0xBB, 0xBF]) { d = d.dropFirst(3) }
        if let s = String(data: d, encoding: .utf8) { return s }
        if let s = String(data: d, encoding: .isoLatin1) { return s }
        return String(decoding: d, as: UTF8.self)
    }

    /// Parses a value expression such as `{Foo} # bar # "baz"`.
    public static func parseValueExpression(_ text: String) throws -> BibValue {
        var p = Scanner(text)
        p.skipWhitespace()
        let v = try p.parseValue(closer: nil)
        p.skipWhitespace()
        if !p.atEnd { throw p.error("unexpected text after value") }
        return v
    }

    /// Parses entries from a snippet (e.g. pasted text or a web response).
    public static func parseEntries(_ text: String) -> (entries: [BibEntry], issues: [BibParseIssue]) {
        let r = parse(text)
        return (r.library.entries, r.issues)
    }
}

// MARK: - Scanner

private struct Scanner {
    let bytes: [UInt8]
    var pos = 0
    final class LineCache { var starts: [Int]? }
    let lineCache = LineCache()

    init(_ text: String) { bytes = Array(text.utf8) }

    var atEnd: Bool { pos >= bytes.count }
    var current: UInt8? { pos < bytes.count ? bytes[pos] : nil }

    func string(_ range: Range<Int>) -> String {
        String(decoding: bytes[range], as: UTF8.self)
    }

    /// Line number for an offset via binary search over a precomputed line table
    /// (counting from the start for every error made bad files quadratic).
    func line(at offset: Int) -> Int {
        let starts = lineStarts
        var lo = 0, hi = starts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if starts[mid] <= offset { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    var lineStarts: [Int] {
        if let c = lineCache.starts { return c }
        var starts = [0]
        for (i, b) in bytes.enumerated() where b == UInt8(ascii: "\n") { starts.append(i + 1) }
        lineCache.starts = starts
        return starts
    }

    /// True if a new entry starts on the line after `pos` (a "\n@word{" or "\n@word(").
    /// Used to stop runaway values with unbalanced braces at the next entry.
    func entryStartsAt(_ i: Int) -> Bool {
        var j = i
        while j < bytes.count, bytes[j] == 0x20 || bytes[j] == 0x09 { j += 1 }
        guard j < bytes.count, bytes[j] == UInt8(ascii: "@") else { return false }
        j += 1
        let nameStart = j
        while j < bytes.count, (bytes[j] >= 0x41 && bytes[j] <= 0x5A) || (bytes[j] >= 0x61 && bytes[j] <= 0x7A) || bytes[j] == UInt8(ascii: "_") { j += 1 }
        guard j > nameStart else { return false }
        while j < bytes.count, bytes[j] == 0x20 || bytes[j] == 0x09 { j += 1 }
        return j < bytes.count && (bytes[j] == UInt8(ascii: "{") || bytes[j] == UInt8(ascii: "("))
    }

    func error(_ message: String, at offset: Int? = nil) -> BibParseError {
        BibParseError(issue: BibParseIssue(line: line(at: offset ?? pos), message: message))
    }

    mutating func skipWhitespace() {
        while let c = current, isSpace(c) { pos += 1 }
    }

    func isSpace(_ c: UInt8) -> Bool {
        c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C || c == 0x0B
    }

    /// Identifier characters: anything printable except BibTeX's special characters.
    func isIdentChar(_ c: UInt8) -> Bool {
        if isSpace(c) { return false }
        switch c {
        case UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: "("), UInt8(ascii: ")"),
             UInt8(ascii: ","), UInt8(ascii: "="), UInt8(ascii: "\""), UInt8(ascii: "#"),
             UInt8(ascii: "%"), UInt8(ascii: "'"):
            return false
        default:
            return c >= 0x21
        }
    }

    mutating func scanIdentifier() -> String? {
        let start = pos
        while let c = current, isIdentChar(c) { pos += 1 }
        return pos > start ? string(start..<pos) : nil
    }

    // MARK: File

    mutating func parseFile() -> BibParseResult {
        var blocks: [BibBlock] = []
        var issues: [BibParseIssue] = []
        var textStart = 0

        func flushText(upTo end: Int) {
            if end > textStart { blocks.append(.text(string(textStart..<end))) }
        }

        while !atEnd {
            guard let c = current, c == UInt8(ascii: "@") else { pos += 1; continue }
            let blockStart = pos
            do {
                if let block = try parseBlock() {
                    flushText(upTo: blockStart)
                    blocks.append(block)
                    textStart = pos
                }
            } catch let e as BibParseError {
                issues.append(e.issue)
                // Recover: keep the broken chunk as text and resume at the next
                // '@' that starts a line.
                pos = blockStart + 1
                while !atEnd {
                    if bytes[pos] == UInt8(ascii: "@") && (pos == 0 || bytes[pos - 1] == UInt8(ascii: "\n")) { break }
                    pos += 1
                }
            } catch {
                pos = blockStart + 1
            }
        }
        flushText(upTo: bytes.count)
        return BibParseResult(library: BibLibrary(blocks: blocks), issues: issues)
    }

    /// Parses one `@type{...}` block starting at '@'. Returns nil if the '@' is
    /// not followed by an identifier (BibTeX treats it as plain text).
    mutating func parseBlock() throws -> BibBlock? {
        let start = pos
        pos += 1 // '@'
        skipWhitespace()
        guard let type = scanIdentifier() else { return nil }
        skipWhitespace()
        guard let open = current, open == UInt8(ascii: "{") || open == UInt8(ascii: "(") else {
            throw error("expected '{' or '(' after @\(type)")
        }
        let closer: UInt8 = open == UInt8(ascii: "{") ? UInt8(ascii: "}") : UInt8(ascii: ")")
        pos += 1

        switch type.lowercased() {
        case "comment":
            let bodyStart = pos
            if closer == UInt8(ascii: "}") {
                try skipBalancedBraces(depth: 1)
                let body = string(bodyStart..<(pos - 1))
                return .comment(body: body, raw: string(start..<pos))
            } else {
                while let c = current, c != closer { pos += 1 }
                guard !atEnd else { throw error("unterminated @comment", at: start) }
                let body = string(bodyStart..<pos)
                pos += 1
                return .comment(body: body, raw: string(start..<pos))
            }

        case "preamble":
            skipWhitespace()
            let value = try parseValue(closer: closer)
            skipWhitespace()
            try expect(closer, "expected end of @preamble")
            return .preamble(value, raw: string(start..<pos))

        case "string":
            skipWhitespace()
            guard let name = scanIdentifier() else { throw error("expected macro name in @string") }
            skipWhitespace()
            try expect(UInt8(ascii: "="), "expected '=' in @string")
            skipWhitespace()
            let value = try parseValue(closer: closer)
            skipWhitespace()
            try expect(closer, "expected end of @string")
            return .string(BibStringMacro(name: name, value: value), raw: string(start..<pos))

        default:
            return .entry(try parseEntryBody(type: type, closer: closer, start: start))
        }
    }

    mutating func parseEntryBody(type: String, closer: UInt8, start: Int) throws -> BibEntry {
        skipWhitespace()
        // Cite key: everything up to ',' / whitespace / closer.
        let keyStart = pos
        while let c = current, c != UInt8(ascii: ","), c != closer, !isSpace(c), c != UInt8(ascii: "{"), c != UInt8(ascii: "}") {
            pos += 1
        }
        let citeKey = string(keyStart..<pos)
        skipWhitespace()

        var fields: [BibField] = []
        if current == closer {
            pos += 1
            return BibEntry(type: type, citeKey: citeKey, fields: fields, rawSource: string(start..<pos))
        }
        try expect(UInt8(ascii: ","), "expected ',' after cite key \"\(citeKey)\"")

        while true {
            skipWhitespace()
            if current == closer { pos += 1; break }
            guard !atEnd else { throw error("unterminated entry \"\(citeKey)\"", at: start) }
            let nameOffset = pos
            guard let name = scanIdentifier() else {
                throw error("expected field name in entry \"\(citeKey)\"")
            }
            skipWhitespace()
            guard current == UInt8(ascii: "=") else {
                throw error("expected '=' after field \"\(name)\" in entry \"\(citeKey)\"", at: nameOffset)
            }
            pos += 1
            skipWhitespace()
            let value = try parseValue(closer: closer)
            fields.append(BibField(name: name, value: value))
            skipWhitespace()
            if current == UInt8(ascii: ",") { pos += 1; continue }
            if current == closer { pos += 1; break }
            throw error("expected ',' or end of entry after field \"\(name)\" in \"\(citeKey)\"")
        }
        return BibEntry(type: type, citeKey: citeKey, fields: fields, rawSource: string(start..<pos))
    }

    mutating func expect(_ c: UInt8, _ message: String) throws {
        guard current == c else { throw error(message) }
        pos += 1
    }

    /// Advances past balanced braces. Called just after an opening brace.
    mutating func skipBalancedBraces(depth initial: Int) throws {
        let start = pos
        var depth = initial
        while let c = current {
            pos += 1
            if c == UInt8(ascii: "{") { depth += 1 }
            else if c == UInt8(ascii: "}") { depth -= 1; if depth == 0 { return } }
            else if c == UInt8(ascii: "\n") && entryStartsAt(pos) {
                throw error("unbalanced braces (missing '}' before the next entry)", at: start)
            }
        }
        throw error("unbalanced braces", at: start)
    }

    // MARK: Values

    mutating func parseValue(closer: UInt8?) throws -> BibValue {
        var parts: [BibValuePart] = []
        while true {
            skipWhitespace()
            guard let c = current else { throw error("expected a value") }
            if c == UInt8(ascii: "{") {
                pos += 1
                let s = pos
                try skipBalancedBraces(depth: 1)
                parts.append(.literal(string(s..<(pos - 1))))
            } else if c == UInt8(ascii: "\"") {
                pos += 1
                let s = pos
                var depth = 0
                while true {
                    guard let ch = current else { throw error("unterminated quoted value", at: s) }
                    if ch == UInt8(ascii: "\n") && entryStartsAt(pos + 1) { throw error("unterminated quoted value", at: s) }
                    if ch == UInt8(ascii: "{") { depth += 1 }
                    else if ch == UInt8(ascii: "}") { depth -= 1 }
                    else if ch == UInt8(ascii: "\"") && depth <= 0 { break }
                    pos += 1
                }
                parts.append(.literal(string(s..<pos)))
                pos += 1
            } else if c >= UInt8(ascii: "0") && c <= UInt8(ascii: "9") {
                let s = pos
                while let d = current, d >= UInt8(ascii: "0") && d <= UInt8(ascii: "9") { pos += 1 }
                parts.append(.number(string(s..<pos)))
            } else if let name = scanIdentifier() {
                parts.append(.macro(name))
            } else {
                throw error("unexpected character '\(Character(UnicodeScalar(c)))' in value")
            }
            skipWhitespace()
            if current == UInt8(ascii: "#") { pos += 1; continue }
            return BibValue(parts: parts)
        }
    }
}
