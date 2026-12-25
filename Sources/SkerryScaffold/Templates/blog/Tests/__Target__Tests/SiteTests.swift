import Testing
import Skerry
import SkerryTesting
@testable import {{Target}}

let site = makeSite(url: "https://example.com")

@Test func everyRouteRenders() async throws {
    let check = try await checkEveryRoute(site)
    let visible = try await newestPosts(in: site)
    let addresses = visible.map { "/posts/\($0.id)/" } + Set(visible.flatMap(\.tagList).map { "/tags/\($0.slug)/" })
    #expect(check.prerendered.sorted() == (["/", "/about/"] + addresses).sorted())
}

@Test func draftsAreOnlyShownInDevelopment() async throws {
    var development = site
    development.stage = .development
    let drafts = Set(try await posts.entries().filter { $0.draft == true }.map(\.id))
    #expect(drafts.isDisjoint(with: try await newestPosts(in: site).map(\.id)))
    #expect(drafts.isSubset(of: try await newestPosts(in: development).map(\.id)))
}

@Test func tagsBecomeAddresses() {
    #expect(PostTag("Field notes").slug == "field-notes")
    #expect(PostTag("swift").slug == PostTag("Swift").slug)
}

@Test func structuredDataIsValid() async throws {
    let check = try await checkEveryRoute(site)
    for (path, html) in check.html {
        let report = SchemaOrgValidator.validate(html: html)
        #expect(report.errors.isEmpty, "\(path): \(report)")
    }
}

@Test func everyPageHasOneMainHeading() async throws {
    let check = try await checkEveryRoute(site)
    for (path, html) in check.html {
        #expect(html.components(separatedBy: "<h1").count == 2, "\(path) should have exactly one h1")
    }
}

@Test func securityHeadersAreStrict() async {
    await expectHeaders(Route.post(slug: "hello-world"), in: site, headers: strictSecurityHeaders)
}
