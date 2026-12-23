import Skerry

/// A tiny Swift highlighter: keywords, types, strings, comments. There is no
/// build-time highlighter in the framework yet, so this runs at render time.
struct CodeBlock: HTML {
    let label: String
    let source: String
    /// Off for shell commands, where `//` in a URL is not a comment.
    var highlighted = true

    struct Token {
        enum Kind: String { case plain, keyword = "tok-k", type = "tok-t", string = "tok-s", comment = "tok-c", number = "tok-n" }
        let kind: Kind
        let text: String
    }

    static let keywords: Set<String> = [
        "import", "struct", "enum", "case", "let", "var", "func", "static", "return", "some",
        "throws", "throw", "guard", "else", "in", "for", "if", "switch", "default", "async", "await",
        "try", "public", "extension", "self", "nil", "true", "false",
    ]

    var body: some HTML {
        figure(.class("code")) {
            figcaption { label }
            pre(.custom(name: "tabindex", value: "0")) {
                code(.class("language-swift")) {
                    for token in highlighted ? Self.tokenize(source) : [Token(kind: .plain, text: source)] {
                        if token.kind == .plain {
                            token.text
                        } else {
                            span(.class(token.kind.rawValue)) { token.text }
                        }
                    }
                }
            }
        }
    }

    static func tokenize(_ source: String) -> [Token] {
        var tokens: [Token] = []
        var plain = ""
        func flush() {
            if !plain.isEmpty { tokens.append(Token(kind: .plain, text: plain)); plain = "" }
        }
        let chars = Array(source)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "/" && i + 1 < chars.count && chars[i + 1] == "/" {
                flush()
                var j = i
                while j < chars.count && chars[j] != "\n" { j += 1 }
                tokens.append(Token(kind: .comment, text: String(chars[i..<j])))
                i = j
            } else if c == "\"" {
                flush()
                var j = i + 1
                while j < chars.count && chars[j] != "\"" && chars[j] != "\n" { j += 1 }
                j = min(j + 1, chars.count)
                tokens.append(Token(kind: .string, text: String(chars[i..<j])))
                i = j
            } else if c.isLetter || c == "_" || c == "@" {
                var j = i + 1
                while j < chars.count && (chars[j].isLetter || chars[j].isNumber || chars[j] == "_") { j += 1 }
                let word = String(chars[i..<j])
                if keywords.contains(word) || word.hasPrefix("@") {
                    flush(); tokens.append(Token(kind: .keyword, text: word))
                } else if word.first!.isUppercase {
                    flush(); tokens.append(Token(kind: .type, text: word))
                } else {
                    plain += word
                }
                i = j
            } else if c.isNumber {
                flush()
                var j = i
                while j < chars.count && chars[j].isNumber { j += 1 }
                tokens.append(Token(kind: .number, text: String(chars[i..<j])))
                i = j
            } else {
                plain.append(c)
                i += 1
            }
        }
        flush()
        return tokens
    }
}
