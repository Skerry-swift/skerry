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
