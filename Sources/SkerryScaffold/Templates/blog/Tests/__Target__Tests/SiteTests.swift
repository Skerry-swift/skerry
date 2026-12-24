import Testing
import Skerry
import SkerryTesting
@testable import {{Target}}

let site = makeSite(url: "https://example.com")

@Test func everyRouteRenders() async throws {
    let check = try await checkEveryRoute(site)
    let slugs = try await posts.entries().map(\.id)
    #expect(check.prerendered.sorted() == ["/", "/about/"] + slugs.map { "/posts/\($0)/" }.sorted())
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
