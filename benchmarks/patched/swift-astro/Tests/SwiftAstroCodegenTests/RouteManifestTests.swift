import Foundation
import SwiftAstroCodegenCore
import Testing

@Suite("Route manifest (decision 1)")
struct RouteManifestTests {
    static let manifest = """
    enum Route
    # case    shape                          options
    home      /
    post      /posts/:slug
    archive   /archive/:year:Int
    search    /search?q=:query&page=:page:Int    on-demand
    """

    @Test func parsesShapesAndOptions() throws {
        let m = try RouteManifest.parse(Self.manifest)
        #expect(m.enumName == "Route")
        #expect(m.cases.map(\.name) == ["home", "post", "archive", "search"])
        #expect(m.cases[2].segments == [.literal("archive"), .slot(name: "year", type: .int)])
        #expect(m.cases[3].query == [
            .init(key: "q", name: "query", type: .string),
            .init(key: "page", name: "page", type: .int),
        ])
        #expect(m.cases[3].onDemand && !m.cases[0].onDemand)
    }

    @Test func generatesBothDirectionsFromOneShape() throws {
        let source = try RouteManifest.parse(Self.manifest).swiftSource()
        #expect(source.contains("case post(slug: String)"))
        #expect(source.contains("case archive(year: Int)"))
        #expect(source.contains("case search(query: String?, page: Int?)"))
        #expect(source.contains("case .search: .onDemand\n        case .home, .post, .archive: .prerender"))
        #expect(source.contains(#"return RouteLocation(["archive", String(year)])"#))
        #expect(source.contains(#"if _segments.count == 2, _segments[0] == "archive", let year = Int(_segments[1]) {"#))
        #expect(source.contains(#"let page = _location.query["page"].flatMap { Int($0) }"#))
    }

    @Test func generatedCodeCompiles() throws {
        let source = try RouteManifest.parse(Self.manifest).swiftSource()
        let control = "import SwiftAstro\n"
        let swiftc = try #require(BuildHarness.compiler(passing: control), "\(BuildHarness.diagnose(control))")
        let output = BuildHarness.runWithShared(source + """

        do {
            let r = Route.search(query: "a b", page: 2)
            precondition(Route(location: r.location) == r)
            precondition(Route.archive(year: 2026).path == "/archive/2026/")
            precondition(Route(location: ["archive", "x"]) == nil)
            print("route checks passed")
        }
        """, with: swiftc)
        #expect(output.status == 0, "\(output.text)")
        #expect(output.text.contains("route checks passed"), "\(output.text)")
    }

    @Test(arguments: [
        ("home /\nhome /about", "case home is declared twice"),
        ("post /posts/:slug\nnew /posts/new", "new can never match: post on line 1 matches the same URLs first"),
        ("post /posts/:slug:Double", "bad slot :slug:Double"),
        ("post /posts/:_slug", "bad slot :_slug"),
        ("home / static", "unknown option static"),
        ("home about", "shape must start with /"),
        ("post /posts/:slug?slug=:slug", "slug is used twice"),
        ("# nothing", "the route table has no cases"),
    ])
    func rejectsBadManifests(text: String, message: String) {
        #expect {
            try RouteManifest.parse(text, file: "routes.manifest")
        } throws: { error in
            "\(error)".contains(message) && "\(error)".contains("routes.manifest")
        }
    }

    @Test func literalAfterIntSlotIsNotShadowed() throws {
        // /archive/:year:Int does not match /archive/latest, so a later literal is reachable.
        let m = try RouteManifest.parse("archive /archive/:year:Int\nlatest /archive/latest")
        #expect(m.cases.count == 2)
    }
}

@Suite("Typealias generation (decision 2)")
struct TypealiasTests {
    @Test func importsTheRouteModule() {
        let source = TypealiasGenerator.source(routeModule: "SampleShared")
        #expect(source.contains("import SampleShared\nimport SwiftAstro\n"))
        #expect(source.contains("typealias Link<Content: HTML> = SwiftAstro.Link<Route, Content>"))
        #expect(source.contains("typealias PageMeta = SwiftAstro.PageMeta<Route>"))
    }

    @Test func sameModuleNeedsNoImport() {
        #expect(!TypealiasGenerator.source(routeModule: nil).contains("import SampleShared"))
    }
}
