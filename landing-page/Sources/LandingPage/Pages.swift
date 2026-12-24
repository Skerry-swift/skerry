import Foundation
import Skerry

struct DocsPage: PrerenderedPage {
    enum Anchors: String, PageAnchor {
        case install, run, page, build, next
    }

    var meta: PageMeta {
        PageMeta(
            title: "Introduction",
            description: "Create a Skerry site from a template, run it while you edit, add a page and build it for a static host.",
            image: socialCard
        )
        .breadcrumbs()
    }

    var content: some HTML {
        div(.class("container prose")) {
            Breadcrumbs()
            Article {
                Heading("Introduction")
                p(.class("lede")) { "skerry turns Swift values into static HTML. This page goes from an empty folder to a site you can deploy." }
                Nav(label: "On this page") {
                    ol(.class("toc")) {
                        li { Link(to: .docs, fragment: Anchors.install) { "Create a site" } }
                        li { Link(to: .docs, fragment: Anchors.run) { "Run it while you edit" } }
                        li { Link(to: .docs, fragment: Anchors.page) { "Add a page" } }
                        li { Link(to: .docs, fragment: Anchors.build) { "Build and deploy" } }
                    }
                }
                Section {
                    Heading("Create a site", id: Anchors.install)
                    p { "You need Swift 6.4 or later, on macOS 15 or later or on Linux. Clone the release to get the tool that creates sites." }
                    CodeBlock(label: "Terminal", source: """
                    git clone --branch 0.1.0 --depth 1 https://github.com/Skerry-swift/skerry.git
                    swift run --package-path skerry skerry new my-site --template landing
                    """, highlighted: false)
                    p { "The other templates are blog, docs and app. The new site is a Swift package that gets Skerry from GitHub, so you can delete the clone afterwards." }
                }
                Section {
                    Heading("Run it while you edit", id: Anchors.run)
                    CodeBlock(label: "Terminal", source: """
                    cd my-site
                    swift run skerry dev
                    """, highlighted: false)
                    p { "Open http://127.0.0.1:4321/ in a browser. The first run compiles Skerry, which takes 10 to 30 seconds. The page follows when you save: at once for the stylesheet, and after a few seconds for Swift code." }
                }
                Section {
                    Heading("Add a page", id: Anchors.page)
                    p { "Add a line to routes.manifest. Each line is a case name and a URL shape, and the build generates enum Route from them." }
                    CodeBlock(label: "Sources/MySite/routes.manifest", source: """
                    about     /about
                    """)
                    p { "Then write the page: a struct with its metadata, its content, the routes it builds and a load function." }
                    CodeBlock(label: "Sources/MySite/AboutPage.swift", source: """
                    import Skerry

                    struct AboutPage: PrerenderedPage {
                        var meta: PageMeta {
                            PageMeta(title: "About", description: "Who makes this site.")
                        }
                        var content: some HTML {
                            Heading("About")
                            Link(to: .home) { "Back to the home page" }
                        }
                        static func routes(in site: Site<Route>) -> [Route] { [.about] }
                        static func load(_ route: Route, in context: PrerenderContext<Route>) -> AboutPage {
                            AboutPage()
                        }
                    }
                    """)
                    p { "Last, add AboutPage.self to pages and a case for .about to the switch, both in Site.swift. If you forget the case, the site does not compile." }
                }
                Section {
                    Heading("Build and deploy", id: Anchors.build)
                    p { "Set SITE_URL to the address the site will have. Canonical links and the sitemap use it." }
                    CodeBlock(label: "Terminal", source: """
                    SITE_URL=https://www.example.com swift run skerry build
                    swift run skerry preview
                    """, highlighted: false)
                    p { "The build writes dist/, with one index.html per route, hashed assets, sitemap.xml, robots.txt and _headers and _redirects files. The preview serves that folder with those headers and redirects. Upload it to Netlify or Cloudflare Pages, which read both files." }
                }
                Section {
                    Heading("Next steps", id: Anchors.next)
                    p {
                        "Read about the design on the "
                        Link(to: .about) { "about page" }
                        ", or browse the "
                        ExternalLink(githubURL) { "source and sample site on GitHub" }
                        "."
                    }
                }
            }
        }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.docs] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> DocsPage { DocsPage() }
}

struct AboutPage: PrerenderedPage {
    var meta: PageMeta {
        PageMeta(
            title: "About skerry",
            description: "Why Skerry exists, how it is built and where it is going.",
            image: socialCard
        )
        .breadcrumbs()
        .breadcrumbTitle("About")
    }

    var content: some HTML {
        div(.class("container prose")) {
            Breadcrumbs()
            Article {
                Heading("About skerry")
                p(.class("lede")) { "skerry brings Astro's HTML-first model to Swift, so a website can share types, routes and validation with the server and the apps around it." }
                Section {
                    Heading("Why")
                    p { "Most content sites need very little JavaScript, but they do need correct links, accessible markup, good metadata and safe headers. Those are exactly the things a type checker and a build step can enforce, so Skerry makes them part of the framework instead of a checklist." }
                }
                Section {
                    Heading("How it is built")
                    p { "Pages are Swift values rendered with Elementary. A SwiftPM build plugin turns routes.manifest into a route enum and the Public folder into typed, hashed assets. The static builder renders every prerendered route on every core, measures each route against its budget and writes headers files for static hosts." }
                }
                Section {
                    Heading("Roadmap")
                    ol {
                        li { "Phase 1, done: pages, typed routes, metadata, the static build and the server." }
                        li { "Phase 2, done: images and fonts." }
                        li { "Phase 3, done: forms and actions, sessions, a JSON API, route caching, databases, sign-in rules and file uploads." }
                        li { "Phase 4, done: Markdown content with typed frontmatter, and live updates to open pages." }
                        li { "Phase 5: client islands in WebAssembly, and sharing code with Swift apps." }
                    }
                }
            }
        }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.about] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> AboutPage { AboutPage() }
}

struct PrivacyPage: PrerenderedPage {
    static let updated = Date(timeIntervalSince1970: 1_792_540_800) // 2026-10-21

    var meta: PageMeta {
        PageMeta(
            title: "Privacy",
            description: "This site sets no cookies, runs no scripts and uses no analytics.",
            lastModified: Self.updated
        )
        .breadcrumbs()
    }

    var content: some HTML {
        div(.class("container prose")) {
            Breadcrumbs()
            Article {
                Heading("Privacy")
                p(.class("muted")) {
                    "Last updated "
                    Time(Self.updated)
                }
                Section {
                    Heading("What this site collects")
                    p { "Nothing. The site is static HTML and CSS. It sets no cookies, runs no JavaScript, embeds no third-party content and uses no analytics." }
                }
                Section {
                    Heading("Hosting logs")
                    p { "Our hosting provider may keep standard request logs, such as IP address, time and requested URL, for security and abuse prevention. We do not combine them with any other data." }
                }
                Section {
                    Heading("Links to other sites")
                    p { "Links to GitHub and other sites are governed by those sites' own policies." }
                }
                Section {
                    Heading("Contact")
                    p {
                        "Questions about this policy can be raised as an issue on "
                        ExternalLink(githubURL + "/issues") { "GitHub" }
                        "."
                    }
                }
            }
        }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.privacy] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> PrivacyPage { PrivacyPage() }
}

struct NotFoundPage: PageContent {
    var meta: PageMeta {
        .status(title: "Page not found", description: "There is no page at this address.")
    }

    var content: some HTML {
        div(.class("container narrow center not-found")) {
            p(.class("big-code")) { "404" }
            Heading("This page drifted out of orbit")
            p { "There is no page at this address. It may have moved, or the link may be mistyped." }
            div(.class("actions center")) {
                Link(to: .home) { "Go to the home page" }
                    .attributes(.class("button primary"))
                Link(to: .docs) { "Read the docs" }
                    .attributes(.class("button secondary"))
            }
        }
    }
}
