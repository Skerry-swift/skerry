import Foundation
import Skerry
import SkerryIslands

struct HomePage: PrerenderedPage {
    var meta: PageMeta {
        PageMeta(title: "Islands", description: "One counter, run by WebAssembly.")
    }

    var content: some HTML {
        Heading("Islands")
        p { "The counter below starts when you scroll to it." }
        // Tall enough that the island begins out of view.
        div(.class("spacer")) {}
        Island("counter", props: ["start": "3"]) {
            p { "Count: 3" }
        }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.home] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> HomePage { HomePage() }
}

struct Missing: PageContent {
    typealias Route = IslandsDemo.Route
    var meta: PageMeta { PageMeta(title: "Not found", description: "No such page.") }
    var content: some HTML { Heading("Not found") }
}

struct Chrome: SiteLayout {
    var pageHeader: some HTML { header {} }
    var pageFooter: some HTML { footer {} }
}

var site = Site(
    name: "Islands demo",
    url: "https://islands.example",
    description: "One counter, run by WebAssembly.",
    language: "en",
    publisher: .organization(name: "Islands demo"),
    pages: [HomePage.self],
    page: { route in
        switch route {
        case .home: HomePage.self
        }
    },
    layout: Chrome(),
    notFound: Missing(),
    stylesheets: [.stylesCss],
    assets: PublicAsset.all
)
// Run from Examples/Islands, after Client/build.sh.
site.islands = try Islands(directory: URL(filePath: "Client/dist"))
exit(await SiteCommand.run(site))
