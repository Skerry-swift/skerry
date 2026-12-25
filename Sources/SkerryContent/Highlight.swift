#if Content
import Skerry

/// Code with its keywords, strings and comments in `<span>`s for the stylesheet to color.
/// The work happens while the page is built, so it needs no JavaScript. Fenced code in
/// ``Markdown`` gets the same treatment; use this for code in a page's Swift:
///
///     HighlightedCode("let answer = 42", language: "swift")
///
/// The classes are `tok-keyword`, `tok-type`, `tok-string`, `tok-comment`, `tok-number` and
/// `tok-property`. Knows `swift`, `bash`, `json`, `yaml`, `html`, `xml`, `css` and `sql`; code in
/// any other language is shown as it is.
public struct HighlightedCode: HTML, Sendable {
    let source: String
    let language: String?

    public init(_ source: String, language: String?) {
        self.source = source
        self.language = language
    }

    public var body: some HTML { RawHTML(unsafe: Self.render(source, language: language)) }

    /// `tabindex` lets the keyboard scroll a line that is wider than the page.
    static func render(_ source: String, language: String?) -> String {
        "<pre tabindex=\"0\"><code\(language.map { " class=\"language-\(MarkdownWriter.escape($0))\"" } ?? "")>"
            + highlight(source, language: language) + "</code></pre>"
    }

    static func highlight(_ source: String, language: String?) -> String {
        guard let language, let grammar = Grammar.named(language) else { return MarkdownWriter.escape(source) }
        var scanner = Scanner(source, grammar: grammar)
        return scanner.html()
    }
}

/// What the scanner needs to know about a language.
struct Grammar: Sendable {
    enum Shape: Sendable { case code, markup }

    var shape = Shape.code
    var keywords: Set<String> = []
    /// SQL is written in either case.
    var ignoresCase = false
    var lineComment: String?
    /// A shell's `#` starts a comment only after a space: `$#` and `a#b` are not one.
    var commentNeedsSpace = false
    var blockComment: (open: String, close: String)?
    var nestsComments = false
    var quotes: Set<UInt8> = [UInt8(ascii: "\"")]
    /// Swift's `"""`, `#"…"#` and `\(…)`.
    var hasSwiftStrings = false
    /// Strings that run over a line's end.
    var hasMultilineStrings = false
    var hasCapitalizedTypes = false
    /// `@State` and `#expect`.
    var hasAttributes = false
    var hasNumbers = true
    /// A word or string before a colon: a key in YAML and JSON, a property in CSS.
    var hasProperties = false
    /// Letters, digits and `_`, and these.
    var wordBytes: Set<UInt8> = []

    static func named(_ name: String) -> Grammar? {
        switch name.lowercased() {
        case "swift": swift
        case "bash", "sh", "shell", "zsh": shell
        case "json": json
        case "yaml", "yml": yaml
        case "html", "xml", "svg": Grammar(shape: .markup)
        case "css": css
        case "sql": sql
        default: nil
        }
    }

    static let swift = Grammar(
        keywords: [
            "actor", "any", "as", "associatedtype", "async", "await", "borrowing", "break", "case", "catch", "class",
            "consuming", "continue", "default", "defer", "deinit", "do", "else", "enum", "extension", "fallthrough", "false",
            "fileprivate", "final", "for", "func", "guard", "if", "import", "in", "indirect", "init", "inout", "internal",
            "is", "lazy", "let", "mutating", "nil", "nonisolated", "nonmutating", "open", "override", "package", "private",
            "protocol", "public", "repeat", "rethrows", "return", "self", "Self", "some", "static", "struct", "subscript",
            "super", "switch", "throw", "throws", "true", "try", "typealias", "unowned", "var", "weak", "where", "while",
        ],
        lineComment: "//", blockComment: ("/*", "*/"), nestsComments: true,
        hasSwiftStrings: true, hasCapitalizedTypes: true, hasAttributes: true, wordBytes: [UInt8(ascii: "$")]
    )
    static let shell = Grammar(
        keywords: ["case", "do", "done", "elif", "else", "esac", "export", "fi", "for", "function", "if", "in", "then", "until", "while"],
        lineComment: "#", commentNeedsSpace: true, quotes: [UInt8(ascii: "\""), UInt8(ascii: "'")],
        hasMultilineStrings: true, hasNumbers: false, wordBytes: Set("-./:=".utf8)
    )
    static let json = Grammar(keywords: ["true", "false", "null"], hasProperties: true)
    static let yaml = Grammar(
        keywords: ["true", "false", "null"], lineComment: "#", commentNeedsSpace: true,
        quotes: [UInt8(ascii: "\""), UInt8(ascii: "'")], hasProperties: true, wordBytes: Set("-./".utf8)
    )
    static let css = Grammar(
        blockComment: ("/*", "*/"), quotes: [UInt8(ascii: "\""), UInt8(ascii: "'")],
        hasAttributes: true, hasProperties: true, wordBytes: [UInt8(ascii: "-")]
    )
    static let sql = Grammar(
        keywords: [
            "add", "all", "alter", "and", "as", "asc", "begin", "between", "by", "cascade", "check", "column", "commit",
            "constraint", "create", "default", "delete", "desc", "distinct", "drop", "exists", "false", "foreign", "from",
            "group", "having", "if", "in", "index", "inner", "insert", "into", "is", "join", "key", "left", "like", "limit",
            "not", "null", "offset", "on", "or", "order", "outer", "primary", "references", "returning", "rollback",
            "select", "set", "table", "true", "union", "unique", "update", "values", "view", "where", "with",
        ],
        ignoresCase: true, lineComment: "--", blockComment: ("/*", "*/"), quotes: [UInt8(ascii: "'")], hasMultilineStrings: true
    )
}

/// Cuts code into tokens. It never drops or changes a byte: every branch moves forward and
/// writes what it passed.
private struct Scanner {
    private enum Kind: String { case plain, keyword, type, string, comment, number, property }

    private let bytes: [UInt8]
    private let grammar: Grammar
    private var at = 0
    private var out = ""
    private var plain = ""
    /// Braces around the current place, which tell CSS's `color: red` from `a:hover`.
    private var braces = 0

    init(_ source: String, grammar: Grammar) {
        bytes = Array(source.utf8)
        self.grammar = grammar
    }

    mutating func html() -> String {
        if grammar.shape == .markup { markup() } else { code(untilParenthesis: false, depth: 0) }
        flush()
        return out
    }

    // MARK: Output

    private mutating func flush() {
        out += MarkdownWriter.escape(plain)
        plain = ""
    }

    private mutating func emit(_ kind: Kind, from start: Int) {
        // The rest of a character that takes several bytes.
        while let next = byte(at), next & 0xC0 == 0x80 { at += 1 }
        guard at > start else { return }
        let text = String(decoding: bytes[start..<at], as: UTF8.self)
        guard kind != .plain else { plain += text; return }
        flush()
        out += "<span class=\"tok-\(kind.rawValue)\">\(MarkdownWriter.escape(text))</span>"
    }

    // MARK: Looking

    private func byte(_ index: Int) -> UInt8? { index >= 0 && index < bytes.count ? bytes[index] : nil }
    private func has(_ text: String, at index: Int) -> Bool { bytes[min(index, bytes.count)...].starts(with: text.utf8) }

    private static func isLetter(_ byte: UInt8) -> Bool {
        byte | 0x20 >= UInt8(ascii: "a") && byte | 0x20 <= UInt8(ascii: "z") || byte == UInt8(ascii: "_") || byte >= 0x80
    }
    private static func isDigit(_ byte: UInt8) -> Bool { byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") }
    private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x0A || byte == 0x09 }
    private func isWord(_ byte: UInt8) -> Bool { Self.isLetter(byte) || Self.isDigit(byte) || grammar.wordBytes.contains(byte) }

    // MARK: Code

    /// Scans to the end, or to the parenthesis that closes a string's `\(`.
    private mutating func code(untilParenthesis: Bool, depth: Int) {
        var parentheses = 0
        while let next = byte(at) {
            let start = at
            if untilParenthesis {
                if next == UInt8(ascii: "(") { parentheses += 1 }
                if next == UInt8(ascii: ")") {
                    if parentheses == 0 { return }
                    parentheses -= 1
                }
            }
            if comment() {
                emit(.comment, from: start)
            } else if grammar.hasSwiftStrings, next == UInt8(ascii: "\"") || next == UInt8(ascii: "#") {
                swiftString(depth: depth)
            } else if grammar.quotes.contains(next) {
                string(quote: next)
                emit(grammar.hasProperties && isBeforeColon() ? .property : .string, from: start)
            } else if grammar.hasAttributes, next == UInt8(ascii: "@") {
                at += 1
                skipWord()
                emit(.keyword, from: start)
            } else if Self.isDigit(next), grammar.hasNumbers {
                number()
                emit(.number, from: start)
            } else if isWord(next) {
                skipWord()
                emit(kindOfWord(from: start), from: start)
            } else {
                if next == UInt8(ascii: "{") { braces += 1 }
                if next == UInt8(ascii: "}") { braces -= 1 }
                at += 1
                emit(.plain, from: start)
            }
        }
    }

    private mutating func skipWord() {
        while let next = byte(at), isWord(next) { at += 1 }
    }

    private func kindOfWord(from start: Int) -> Kind {
        let word = String(decoding: bytes[start..<at], as: UTF8.self)
        // `.default` is a member and `in:` a label, whatever their names.
        let isName = grammar.hasSwiftStrings && (byte(start - 1) == UInt8(ascii: ".") || byte(at) == UInt8(ascii: ":") && !["default", "nil", "true", "false", "self"].contains(word))
        if !isName, grammar.keywords.contains(grammar.ignoresCase ? word.lowercased() : word) { return .keyword }
        if grammar.hasCapitalizedTypes, let first = byte(start), first >= UInt8(ascii: "A"), first <= UInt8(ascii: "Z") { return .type }
        return grammar.hasProperties && isBeforeColon() ? .property : .plain
    }

    private func isBeforeColon() -> Bool {
        var index = at
        while byte(index) == 0x20 { index += 1 }
        guard byte(index) == UInt8(ascii: ":") else { return false }
        if grammar.blockComment != nil { return braces > 0 }  // CSS
        // YAML's `a:b` is one value; its keys, and JSON's, have a space or a line's end after them.
        return byte(index + 1).map { Self.isSpace($0) || grammar.lineComment == nil } ?? true
    }

    /// A number with its unit or suffix: `0xFF`, `1_000`, `2.5rem`, `1e-3` up to the sign.
    private mutating func number() {
        while let next = byte(at) {
            if isWord(next) || next == UInt8(ascii: ".") && byte(at + 1).map(Self.isDigit) == true { at += 1 } else { return }
        }
    }

    private mutating func comment() -> Bool {
        if let mark = grammar.lineComment, has(mark, at: at), !grammar.commentNeedsSpace || byte(at - 1).map(Self.isSpace) ?? true {
            while let next = byte(at), next != 0x0A { at += 1 }
            return true
        }
        guard let (open, close) = grammar.blockComment, has(open, at: at) else { return false }
        at += open.utf8.count
        var depth = 1
        while at < bytes.count, depth > 0 {
            if has(close, at: at) {
                depth -= 1
                at += close.utf8.count
            } else if grammar.nestsComments, has(open, at: at) {
                depth += 1
                at += open.utf8.count
            } else {
                at += 1
            }
        }
        return true
    }

    /// To the closing quote, or to the line's end when there is none.
    private mutating func string(quote: UInt8) {
        at += 1
        while let next = byte(at), next != 0x0A || grammar.hasMultilineStrings {
            at += next == UInt8(ascii: "\\") && at + 1 < bytes.count ? 2 : 1
            if next == quote { return }
        }
    }

    /// `"…"`, `"""…"""` and both with `#`s around them, with the code inside `\(…)` scanned as code.
    private mutating func swiftString(depth: Int) {
        var start = at
        while byte(at) == UInt8(ascii: "#") { at += 1 }
        let pounds = String(repeating: "#", count: at - start)
        guard byte(at) == UInt8(ascii: "\"") else {  // `#expect`, `#if`
            skipWord()
            emit(.keyword, from: start)
            return
        }
        let isMultiline = has("\"\"\"", at: at)
        let quotes = isMultiline ? "\"\"\"" : "\""
        let close = quotes + pounds, escape = "\\" + pounds
        at += quotes.utf8.count
        while let next = byte(at) {
            if has(close, at: at) {
                at += close.utf8.count
                break
            }
            if next == 0x0A, !isMultiline { break }
            guard next == UInt8(ascii: "\\"), has(escape, at: at) else { at += 1; continue }
            at += escape.utf8.count
            if byte(at) == UInt8(ascii: "("), depth < 8 {
                at += 1
                emit(.string, from: start)
                code(untilParenthesis: true, depth: depth + 1)
                start = at
            } else if let escaped = byte(at), escaped < 0x80, escaped != 0x0A {
                at += 1
            }
        }
        emit(.string, from: start)
    }

    // MARK: HTML and XML

    private mutating func markup() {
        while let next = byte(at) {
            let start = at
            if has("<!--", at: at) {
                while at < bytes.count, !has("-->", at: at) { at += 1 }
                at = min(at + 3, bytes.count)
                emit(.comment, from: start)
            } else if next == UInt8(ascii: "<"), let after = byte(at + 1), Self.isLetter(after) || after == UInt8(ascii: "/") || after == UInt8(ascii: "!") || after == UInt8(ascii: "?") {
                at += 2
                skipName()
                emit(.keyword, from: start)
                tag()
            } else {
                at += 1
                emit(.plain, from: start)
            }
        }
    }

    private mutating func skipName() {
        while let next = byte(at), Self.isLetter(next) || Self.isDigit(next) || next == UInt8(ascii: "-") || next == UInt8(ascii: ":") { at += 1 }
    }

    /// A tag's attributes, up to and including its `>`.
    private mutating func tag() {
        while let next = byte(at) {
            let start = at
            if next == UInt8(ascii: "\"") || next == UInt8(ascii: "'") {
                at += 1
                while let inside = byte(at), inside != next { at += 1 }
                at = min(at + 1, bytes.count)
                emit(.string, from: start)
            } else if next == UInt8(ascii: ">") || next == UInt8(ascii: "/") && byte(at + 1) == UInt8(ascii: ">") {
                at += next == UInt8(ascii: ">") ? 1 : 2
                emit(.keyword, from: start)
                return
            } else if Self.isLetter(next) {
                skipName()
                emit(.property, from: start)
            } else {
                at += 1
                emit(.plain, from: start)
            }
        }
    }
}
#endif
