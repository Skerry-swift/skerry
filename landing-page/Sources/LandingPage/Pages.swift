import Foundation
import Skerry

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
