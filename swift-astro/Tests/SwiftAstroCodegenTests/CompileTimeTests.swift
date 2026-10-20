import Foundation
import Testing

/// Decision 4: reading the request in a prerendered page's `load` does not compile.
@Suite("Compile-time rules", .serialized)
struct CompileTimeTests {
    static let prelude = """
    import SwiftAstro

    enum R: Routable {
        case home
        var location: RouteLocation { [] }
        init?(location: RouteLocation) { self = .home }
    }

    """

    static let prerendered = prelude + """
    struct Home: PrerenderedPage {
        var meta: PageMeta<R> { PageMeta(title: "t", description: "d") }
        var content: some HTML { Heading("t") }
        static func routes(in site: Site<R>) -> [R] { [.home] }
        static func load(_ route: R, in context: PrerenderContext<R>) -> Home {
            BODY
            return Home()
        }
    }
    """

    static let onDemand = prelude + """
    struct Live: OnDemandPage {
        var meta: PageMeta<R> { PageMeta(title: "t", description: "d") }
        var content: some HTML { Heading("t") }
        static func load(_ route: R, in context: RequestContext<R>) -> Live {
            BODY
            return Live()
        }
    }
    """

    static func compiler() throws -> String {
        try #require(
            BuildHarness.compiler(passing: prerendered.replacingOccurrences(of: "BODY", with: "_ = context.route")),
            "no compiler could load the SwiftAstro module:\n\(BuildHarness.diagnose(prerendered.replacingOccurrences(of: "BODY", with: "_ = context.route")))"
        )
    }

    @Test func prerenderedLoadCannotReadTheRequest() throws {
        let swiftc = try Self.compiler()
        let output = BuildHarness.typecheck(Self.prerendered.replacingOccurrences(of: "BODY", with: "_ = context.request"), with: swiftc)
        #expect(output.status != 0)
        #expect(output.text.contains("has no member 'request'"), "\(output.text)")
    }

    @Test func prerenderedLoadCannotReadPrefetch() throws {
        let swiftc = try Self.compiler()
        let output = BuildHarness.typecheck(Self.prerendered.replacingOccurrences(of: "BODY", with: "_ = context.isPrefetch"), with: swiftc)
        #expect(output.status != 0)
        #expect(output.text.contains("has no member 'isPrefetch'"), "\(output.text)")
    }

    @Test func onDemandLoadReadsTheRequest() throws {
        let swiftc = try Self.compiler()
        let output = BuildHarness.typecheck(Self.onDemand.replacingOccurrences(of: "BODY", with: "_ = context.request.header(\"cookie\"); _ = context.isPrefetch"), with: swiftc)
        #expect(output.status == 0, "\(output.text)")
    }

    @Test func rawHTMLTypeIsNotInScope() throws {
        let swiftc = try Self.compiler()
        let output = BuildHarness.typecheck(Self.prelude + "let x = HTMLRaw(\"<b>\")\nlet y = b { \"bold\" }\n", with: swiftc)
        #expect(output.text.contains("cannot find 'HTMLRaw' in scope"), "\(output.text)")
        #expect(output.text.contains("cannot find 'b' in scope"), "\(output.text)")
    }
}

/// Item 7: content-model rules that are type errors.
@Suite("Content-model rules at compile time", .serialized)
struct ContentModelCompileTests {
    static func check(_ body: String) throws -> BuildHarness.Output {
        let swiftc = try CompileTimeTests.compiler()
        return BuildHarness.typecheck(CompileTimeTests.prelude + "struct C: HTML {\n    var body: some HTML {\n        \(body)\n    }\n}\n", with: swiftc)
    }

    @Test(arguments: [
        ("div { li { \"x\" } }", "li"),                                  // li outside a list
        ("ul { p { \"x\" } }", "buildExpression"),                        // non-li inside a list
        ("ul { \"x\" }", "buildExpression"),                              // text inside a list
        ("br { \"x\" }", "no exact matches in call to initializer"),                       // void element with content
        ("a(.href(\"/\")) { \"x\" }", "cannot find 'a' in scope"),        // raw a; only Link
        ("img(.src(\"/a.png\"))", "cannot find 'img' in scope"),          // raw img; only Img
        ("Img(src: \"/a.png\", width: 1, height: 1)", "alt"),             // alt is required
        ("input(.name(\"q\"))", "cannot find 'input' in scope"),          // raw input; only Field
        ("Field(name: \"q\")", "missing argument"),                       // label is required
    ])
    func rejected(body: String, expected: String) throws {
        let output = try Self.check(body)
        #expect(output.status != 0, "\(body) compiled")
        #expect(output.text.contains(expected), "\(body): \(output.text)")
    }

    @Test func allowedFormsCompile() throws {
        let output = try Self.check("""
        ul { li { "x" }; for i in 0..<2 { li { "\\(i)" } } }
        Img(decorative: PublicAsset(source: "a.svg", contentHash: "0", integrity: "x", url: nil), width: 1, height: 1)
        Field("Search", name: "q")
        br()
        """)
        #expect(output.status == 0, "\(output.text)")
    }
}
