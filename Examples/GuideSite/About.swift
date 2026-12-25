#if Server && Database && Content
import Skerry

struct AboutPage: PrerenderedPage {
    var meta: PageMeta {
        PageMeta(title: "About", description: "Who makes this site.")
    }

    var content: some HTML {
        Heading("About")
        p { "Ada Example writes about the harbor." }
        Link(to: .home) { "Back to the home page" }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.about] }

    static func load(_ route: Route, in context: PrerenderContext<Route>) -> AboutPage {
        AboutPage()
    }
}
#endif
