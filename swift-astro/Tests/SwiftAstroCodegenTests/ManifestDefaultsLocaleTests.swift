import Foundation
import SwiftAstroCodegenCore
import Testing

@Suite("Manifest query defaults and locale prefixes")
struct ManifestDefaultsLocaleTests {
    static let manifest = """
    enum Route
    locales   en fr pt-BR
    home      /
    post      /:locale?/posts/:slug
    about     /:locale?/about
    feed      /feed
    search    /search?q=:query&page=:page:Int=1&sort=:sort=new   on-demand
    """

    @Test func parsesDefaultsAndLocales() throws {
        let m = try RouteManifest.parse(Self.manifest)
        #expect(m.locales == ["en", "fr", "pt-BR"])
        #expect(m.cases[1].localized && !m.cases[0].localized)
        #expect(m.cases[4].query == [
            .init(key: "q", name: "query", type: .string),
            .init(key: "page", name: "page", type: .int, defaultValue: "1"),
            .init(key: "sort", name: "sort", type: .string, defaultValue: "new"),
        ])
    }

    @Test func generatesDefaultedParameters() throws {
        let source = try RouteManifest.parse(Self.manifest).swiftSource()
        #expect(source.contains("case search(query: String?, page: Int = 1, sort: String = \"new\")"))
        #expect(source.contains("case post(locale: SiteLocale = .en, slug: String)"))
        #expect(source.contains("case ptBR = \"pt-BR\""))
        #expect(source.contains("if page != 1 { _query[\"page\"] = String(page) }"))
        #expect(source.contains("let page = _location.query[\"page\"].flatMap { Int($0) } ?? 1"))
    }

    @Test func generatedCodeRoundTrips() throws {
        let source = try RouteManifest.parse(Self.manifest).swiftSource()
        let control = "import SwiftAstro\n"
        let swiftc = try #require(BuildHarness.compiler(passing: control), "\(BuildHarness.diagnose(control))")
        let checks = source + """

        do {
            // Defaults: left out of the URL, filled in when missing or malformed.
            precondition(Route.search(query: "a").path == "/search/?q=a")
            precondition(Route.search(query: "a", page: 3, sort: "old").path == "/search/?page=3&q=a&sort=old")
            precondition(Route(location: RouteLocation(["search"], query: ["page": "x"])) == .search(query: nil))
            precondition(Route(location: RouteLocation(["search"], query: ["page": "2"])) == .search(query: nil, page: 2))
            // Locales: the default has no prefix.
            precondition(Route.post(slug: "hi").path == "/posts/hi/")
            precondition(Route.post(locale: .fr, slug: "hi").path == "/fr/posts/hi/")
            precondition(Route.about(locale: .ptBR).path == "/pt-BR/about/")
            precondition(Route(location: ["fr", "posts", "hi"]) == .post(locale: .fr, slug: "hi"))
            precondition(Route(location: ["posts", "hi"]) == .post(slug: "hi"))
            precondition(Route(location: ["fr", "feed"]) == nil)      // feed has no locale prefix
            precondition(Route(location: ["en", "about"]) == nil)     // the default locale is never prefixed
            for route in [Route.home, .post(locale: .fr, slug: "x"), .about(), .feed, .search(query: "q", page: 2, sort: "a")] {
                precondition(Route(location: route.location) == route)
            }
            print("route checks passed")
        }
        """
        let output = BuildHarness.runWithShared(checks, with: swiftc)
        #expect(output.status == 0, "\(output.text)")
        #expect(output.text.contains("route checks passed"), "\(output.text)")
    }

    @Test(arguments: [
        ("post /posts/:slug/:locale?", ":locale? must be the first segment"),
        ("post /:locale?/posts/:slug", ":locale? needs a `locales` line"),
        ("locales en EN", "bad locale EN"),
        ("locales en en\nhome /", "a locale is listed twice"),
        ("search /search?page=:page:Int=one", "default for page must be an integer, got one"),
        ("post /posts/:locale", "bad slot :locale"),
    ])
    func rejectsBadSyntax(text: String, message: String) {
        #expect {
            try RouteManifest.parse(text)
        } throws: { error in
            "\(error)".contains(message)
        }
    }
}
