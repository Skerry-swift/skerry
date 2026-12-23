import Testing
import Skerry
import SkerryTesting
@testable import LandingPage

let site = makeSite(url: "https://skerry-swift.github.io")

@Test func everyRouteRendersAndRoundTrips() async throws {
    let check = try await checkEveryRoute(site)
    #expect(check.prerendered.sorted() == ["/", "/about/", "/docs/", "/privacy/"])
    #expect(check.onDemand.isEmpty)
}

@Test(arguments: ["/", "/docs/", "/about/", "/privacy/"])
func structuredDataIsValid(path: String) async throws {
    let check = try await checkEveryRoute(site)
    let html = try #require(check.html[path])
    let block = try #require(SchemaOrgValidator.jsonLDBlocks(in: html).first)
    let report = SchemaOrgValidator.validate(jsonLD: block)
    #expect(report.errors.isEmpty, "\(path): \(report)")
}

@Test func homeDescribesTheProjectAndItsQuestions() async throws {
    let blocks = SchemaOrgValidator.jsonLDBlocks(in: try await render(Route.home, in: site))
    #expect(blocks.count == 1)
    let graph = try #require(blocks.first)
    #expect(graph.contains("SoftwareSourceCode") && graph.contains("acceptedAnswer"))
}

@Test func securityHeadersAreStrict() async throws {
    for route in [Route.home, .docs, .about, .privacy] {
        await expectHeaders(route, in: site, headers: strictSecurityHeaders)
    }
}

@Test func headingOutlineHasOneH1PerPage() async throws {
    let check = try await checkEveryRoute(site)
    for (path, html) in check.html {
        let h1s = html.components(separatedBy: "<h1").count - 1
        #expect(h1s == 1, "\(path) has \(h1s) h1 elements")
    }
}
