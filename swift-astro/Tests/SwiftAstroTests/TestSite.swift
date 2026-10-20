import Foundation
@testable import SwiftAstro

/// A tiny site for framework tests, independent of the sample.
enum TestRoute: Routable {
    case home
    case item(id: String)
    case missing
    case live

    var rendering: Rendering { self == .live ? .onDemand : .prerender }

    var location: RouteLocation {
        switch self {
        case .home: []
        case .item(let id): ["items", id]
        case .missing: ["missing"]
        case .live: ["live"]
        }
    }

    init?(location: RouteLocation) {
        if location.matches() { self = .home }
        else if let c = location.match("items", .slot) { self = .item(id: c[0]) }
        else if location.matches("missing") { self = .missing }
        else if location.matches("live") { self = .live }
        else { return nil }
    }
}

struct TestLayout: SiteLayout {
    var pageHeader: some HTML {
        Nav(label: "Main") { Link<TestRoute, _>(to: .home) { "Home" } }
    }
    var pageFooter: some HTML { EmptyHTML() }
}

struct TestHome: PrerenderedPage {
    var title = "Home"
    var noindex = false
    var linkMissing = false

    var meta: PageMeta<TestRoute> { PageMeta(title: title, description: "Home page", noindex: noindex) }

    var content: some HTML {
        Heading(title)
        Link<TestRoute, _>(to: .item(id: "a b")) { "Item" }
        if linkMissing {
            Link<TestRoute, _>(to: .missing) { "Missing" }
        }
    }

    static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home, .item(id: "a b")] }
    static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> TestHome { TestHome() }
}

struct TestStatus: PageContent {
    var meta: PageMeta<TestRoute> { .status(title: "Not found", description: "Nothing here") }
    var content: some HTML { Heading("Not found") }
}

/// A page whose behaviour is injected per test through a task-local, so tests that run
/// in parallel do not see each other's settings.
struct ConfigurablePage: PrerenderedPage {
    struct Config: Sendable {
        var noindex = false
        var linkMissing = false
        var fragmentLink: Fragment?
        var duplicateAnchor = false
    }

    @TaskLocal static var config = Config()
    static var noindex: Bool { config.noindex }
    static var linkMissing: Bool { config.linkMissing }
    static var fragmentLink: Fragment? { config.fragmentLink }
    static var duplicateAnchor: Bool { config.duplicateAnchor }

    var meta: PageMeta<TestRoute> { PageMeta(title: "Home", description: "d", noindex: Self.noindex) }
    var content: some HTML {
        Heading("Home")
        if Self.linkMissing { Link<TestRoute, _>(to: .missing) { "Missing" } }
        Section { Heading("Install", id: .install) }
        if Self.duplicateAnchor { Section { Heading("Install again", id: .install) } }
        if let fragment = Self.fragmentLink { Link<TestRoute, _>(to: .home, fragment: fragment) { "Jump" } }
    }
    static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
    static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> ConfigurablePage { ConfigurablePage() }
}

extension Fragment {
    static let install = Fragment("install", aliases: ["setup"])
    static let nowhere = Fragment("nowhere")
}

func makeTestSite(
    pages: [any Page<TestRoute>.Type] = [TestHome.self],
    robots: Robots<TestRoute> = .allowAll,
    publisher: Publisher = .organization(name: "Test Org", logo: "/logo.png"),
    budgets: Budgets<TestRoute> = .standard
) -> Site<TestRoute> {
    Site(
        name: "Test Site",
        url: "https://test.example/",
        publisher: publisher,
        pages: pages,
        page: { _ in pages[0] },
        layout: TestLayout(),
        notFound: TestStatus(),
        robots: robots,
        budgets: budgets
    )
}
