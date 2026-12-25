#if Content
import Foundation
import Testing
@testable import SkerryContent

@Suite struct HighlightTests {
    /// Tokens as `kind:text`, without what is plain.
    func tokens(_ source: String, _ language: String) -> [String] {
        HighlightedCode.highlight(source, language: language).components(separatedBy: "<span class=\"tok-").dropFirst().map {
            let kind = $0.prefix { $0 != "\"" }
            return "\(kind):\(unescape(String($0.components(separatedBy: "</span>")[0].dropFirst(kind.count + 2))))"
        }
    }

    func unescape(_ html: String) -> String {
        html.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
    }

    func text(_ html: String) -> String { unescape(html.replacing(/<\/?span[^>]*>/, with: "")) }

    @Test func swift() {
        #expect(tokens("@Test func a() -> Int { 1_000 } // done", "swift") == ["keyword:@Test", "keyword:func", "type:Int", "number:1_000", "comment:// done"])
        #expect(tokens("f(in: .default, x.self, $0)", "swift") == [])
        #expect(tokens("default: nil", "swift") == ["keyword:default", "keyword:nil"])
        #expect(tokens("a /* b /* c */ d */ let", "swift") == ["comment:/* b /* c */ d */", "keyword:let"])
        #expect(tokens("#if DEBUG", "swift") == ["keyword:#if", "type:DEBUG"])
        #expect(tokens("0..<10", "swift") == ["number:0", "number:10"])
    }

    @Test func swiftStrings() {
        #expect(tokens(#"p { "a \"b\" // c" }"#, "swift") == [#"string:"a \"b\" // c""#])
        #expect(tokens(#""\(q.map { "x)" } ?? f(1)) let" var"#, "swift") == [#"string:"\("#, #"string:"x)""#, "number:1", #"string:) let""#, "keyword:var"])
        #expect(tokens("\"\"\"\nlet \"a\"\n\"\"\" let", "swift") == ["string:\"\"\"\nlet \"a\"\n\"\"\"", "keyword:let"])
        #expect(tokens(##"#"a" \(b) \#(c)"# if"##, "swift") == [##"string:#"a" \(b) \#("##, ##"string:)"#"##, "keyword:if"])
        // A string without an end stops at its line.
        #expect(tokens("\"open\nlet", "swift") == ["string:\"open", "keyword:let"])
    }

    @Test func otherLanguages() {
        #expect(tokens("git clone https://a.b/c#d # note\necho 'x y' if-not", "bash") == ["comment:# note", "string:'x y'"])
        #expect(tokens(#"{"a": "b", "n": [1, true]}"#, "json") == [#"property:"a""#, #"string:"b""#, #"property:"n""#, "number:1", "keyword:true"])
        #expect(tokens("on:\n  - uses: actions/checkout@v4 # pin\n  url: https://a.b", "yaml") == ["property:on", "property:uses", "comment:# pin", "property:url"])
        #expect(tokens("SELECT * from t WHERE a = 'it' -- x", "sql") == ["keyword:SELECT", "keyword:from", "keyword:WHERE", "string:'it'", "comment:-- x"])
        #expect(tokens("a:hover { color: red; margin: 2.5rem }", "css") == ["property:color", "property:margin", "number:2.5rem"])
        #expect(tokens("<!-- n --><p class=\"a\">if</p><br/>", "html") == ["comment:<!-- n -->", "keyword:<p", "property:class", "string:\"a\"", "keyword:>", "keyword:</p", "keyword:>", "keyword:<br", "keyword:/>"])
        #expect(HighlightedCode.highlight("let a<b", language: "brainfuck") == "let a&lt;b")
        #expect(HighlightedCode.highlight("let a", language: nil) == "let a")
    }

    /// Whatever the code, a reader sees all of it and none of it becomes markup.
    @Test func nothingIsLostOrLetThrough() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var samples = ["", "\"", "\"\\", "\\", "\"\\(", "#", "##\"", "/*", "<", "<!--", "<a b='", "é\"é\\é\"", "'\\", "\"\"\"", "\"\\(\"\\(\"\\(", String(repeating: "\"\\(", count: 5_000)]
        for path in ["Sources/SkerryContent/Highlight.swift", "Sources/Skerry/Render.swift", "docs/README.md", ".github/workflows/ci.yml", "Package.swift"] {
            samples.append(try String(contentsOf: root.appending(path: path), encoding: .utf8))
        }
        // Every start of a file with many kinds of token, so that each ends early somewhere.
        let mixed = "let a = \"é \\(b(\"c\")) \" /* d /* */ */ #\"e\"# @f 1.5 <g h=\"i\">-- 'j' # k: {l: m}"
        samples += mixed.indices.map { String(mixed[..<$0]) }
        for language in ["swift", "bash", "json", "yaml", "html", "css", "sql", "other"] {
            for sample in samples {
                let html = HighlightedCode.highlight(sample, language: language)
                #expect(text(html) == sample, "\(language)")
                #expect(!html.replacing(/<span class="tok-[a-z]+">|<\/span>/, with: "").contains { $0 == "<" || $0 == ">" || $0 == "\"" }, "\(language)")
            }
        }
    }
}
#endif
