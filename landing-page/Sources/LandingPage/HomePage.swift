import Skerry

struct Feature {
    let title: String
    let text: String
    let note: String?
}

struct FAQ {
    let question: String
    let answer: String
}

struct Comparison {
    let row: String
    let skerry: String
    let astro: String
}

enum Copy {
    static let headline = "Websites the Swift compiler can check."
    static let subhead = "skerry is an HTML-first web framework modeled on Astro. Routes, links, metadata and markup are typed Swift, pages ship zero JavaScript by default, and the build refuses to publish a broken link."

    static let features: [Feature] = [
        Feature(
            title: "Type safety from server to app",
            text: "One route enum, generated from routes.manifest, names every URL. Links, redirects and breadcrumbs are checked by the compiler, and the same enum is designed to be shared with client islands and Swift apps.",
            note: "Islands and app sharing arrive in phase 5."
        ),
        Feature(
            title: "Zero JavaScript by default",
            text: "Pages render to plain HTML and CSS. The default Content-Security-Policy is script-src 'none', so nothing runs unless you opt in.",
            note: nil
        ),
        Feature(
            title: "Security headers by construction",
            text: "Every build writes a strict CSP, HSTS, Referrer-Policy, Permissions-Policy and cross-origin headers to a _headers file, with hashed assets and Subresource Integrity.",
            note: nil
        ),
        Feature(
            title: "Accessibility checks",
            text: "Images need alt text, form fields need labels, list items only live in lists and headings take their level from nesting. Most of it fails at compile time; the rest fails the build.",
            note: nil
        ),
        Feature(
            title: "4× faster content builds",
            text: "On a 5,000-post site, Skerry's site build takes 0.70 s against 2.97 s for Astro at its best setting, using about 1/30 of the memory (87 MB against 2.2–2.8 GB).",
            note: "Site build only, once compiled. A cold build including the Swift compile is still slower than Astro."
        ),
        Feature(
            title: "SEO without plugins",
            text: "Canonical URLs, Open Graph, one JSON-LD graph per page, sitemap.xml, robots.txt and per-route weight budgets come with every build.",
            note: nil
        ),
    ]

    static let sample = """
    // routes.manifest
    // home      /
    // post      /posts/:slug

    struct PostPage: PrerenderedPage {
        let post: Post

        var meta: PageMeta {
            PageMeta(title: post.title, description: post.summary,
                     schema: .article(headline: post.title, published: post.date))
        }

        var content: some HTML {
            Article {
                Heading(post.title)        // h1: the level comes from nesting
                for paragraph in post.body { p { paragraph } }
                Link(to: .home) { "All posts" }   // a typo here does not compile
            }
        }

        static func routes(in site: Site<Route>) -> [Route] {
            Post.all.map { .post(slug: $0.slug) }
        }
    }
    """

    static let comparison: [Comparison] = [
        Comparison(row: "Language", skerry: "Swift 6.4", astro: "TypeScript and JavaScript"),
        Comparison(row: "Routes", skerry: "Typed enum from routes.manifest", astro: "File-based, string paths"),
        Comparison(row: "Broken internal links", skerry: "Compile error or build error", astro: "Found by integrations or at runtime"),
        Comparison(row: "JavaScript shipped by default", skerry: "None", astro: "None"),
        Comparison(row: "Security headers", skerry: "Strict defaults written by the build", astro: "Configured per host or adapter"),
        Comparison(row: "Structured data", skerry: "Built in, validated in tests", astro: "Hand-written or via packages"),
        Comparison(row: "Site build, 5,000 posts", skerry: "0.70 s, 87 MB", astro: "2.97 s, 2.2–2.8 GB"),
        Comparison(row: "Cold build including compile", skerry: "About 22 s", astro: "About 4 s"),
        Comparison(row: "Image and font pipeline", skerry: "Included; images need libvips", astro: "Built in"),
        Comparison(row: "Ecosystem", skerry: "New", astro: "Large and mature"),
    ]

    static let faqs: [FAQ] = [
        FAQ(question: "Do I need to know JavaScript?",
            answer: "No. Pages, layouts, routes and metadata are Swift. You write CSS for styling, as on any site."),
        FAQ(question: "Can I deploy to a static host?",
            answer: "Yes. The build writes plain HTML, hashed assets, a sitemap and _headers and _redirects files that Netlify and Cloudflare Pages read. Hosts that read neither get meta tags and meta-refresh pages instead."),
        FAQ(question: "What about pages that need a server?",
            answer: "Mark a page as an OnDemandPage and serve the site with Skerry's optional server, built on Hummingbird 2. Prerendered pages are still served from the static build."),
        FAQ(question: "Can I use forms, sign-in and a database?",
            answer: "Yes, on a site with a server. Forms work without JavaScript and check for cross-site posts and spam. Sessions, sign-in rules, file uploads, and SQLite and Postgres are supported too. Skerry has no user accounts of its own, so you bring those."),
        FAQ(question: "Is it ready for production?",
            answer: "Not yet. Version 0.2.1 is a preview: its API can change with every 0.x version, and nobody outside the project has reviewed its security. Static pages, Markdown content, images, fonts, forms, server data and live updates work today and are tested on macOS and Linux. Client islands are still to come."),
        FAQ(question: "Why are cold builds slower than Astro?",
            answer: "Swift compiles your site before it renders. The compile takes seconds and does not grow with content, so content-only rebuilds are fast while a build from nothing is not. Cache .build in CI."),
        FAQ(question: "Which platforms are supported?",
            answer: "Swift 6.4 or later on macOS 15 or Linux. The official swift:6.4 Docker image works out of the box."),
    ]
}

struct HomePage: PrerenderedPage {
    enum Anchors: String, PageAnchor {
        case features, code, compare, faq
    }

    var meta: PageMeta {
        PageMeta(
            title: "Skerry: a Swift web framework for HTML-first websites",
            description: "A Swift web framework modeled on Astro. Typed routes, zero JavaScript by default, strict security headers and accessibility checks built in.",
            extraSchema: [
                SoftwareSourceCode(
                    name: "skerry",
                    description: "A full-stack Swift web framework modeled on Astro: HTML-first, zero JavaScript by default, typed end to end.",
                    codeRepository: githubURL,
                    programmingLanguage: "Swift",
                    runtimePlatform: "Swift 6.4",
                    license: "https://opensource.org/license/mit"
                ),
                FAQPage(Copy.faqs.map { Question($0.question, answer: $0.answer) }),
            ],
            image: socialCard
        )
        // Proves to Google Search Console that we own the site. It has to stay to stay verified.
        .meta(.name("google-site-verification", content: "GMBcS-Qfyg88GnLUEiCb7OwAza2V4jJn0fWSVNTmoD4"))
        .breadcrumbTitle("Home")
        .exactTitle()
    }

    var content: some HTML {
        div(.class("hero")) {
            div(.class("container hero-inner")) {
                p(.class("eyebrow")) { "Preview · version 0.2.1" }
                Heading(Copy.headline)
                p(.class("lede")) { Copy.subhead }
                div(.class("actions")) {
                    Link(to: .docs) { "Get started" }
                        .attributes(.class("button primary"))
                    ExternalLink(githubURL) { "View on GitHub" }
                        .attributes(.class("button secondary"))
                }
                p(.class("install")) {
                    code { "git clone --branch 0.2.1 --depth 1 https://github.com/Skerry-swift/skerry.git" }
                }
            }
        }

        Section(.class("band")) {
            div(.class("container")) {
                Heading("Everything a content site needs, checked before it ships", id: Anchors.features)
                div(.class("features")) {
                    for feature in Copy.features {
                        Article(.class("card")) {
                            Heading(feature.title)
                            p { feature.text }
                            if let note = feature.note {
                                p(.class("note")) { note }
                            }
                        }
                    }
                }
            }
        }

        Section(.class("band alt")) {
            div(.class("container split")) {
                div {
                    Heading("Pages are plain Swift values", id: Anchors.code)
                    p { "A page says what it renders, which routes it builds and what search engines should know about it. The route enum is generated from a one-line-per-route manifest, so every link is a case the compiler checks." }
                    ul(.class("checks")) {
                        li { "Heading levels follow the document outline" }
                        li { "Metadata and JSON-LD come from the page" }
                        li { "Prerendered pages cannot read the request" }
                    }
                }
                CodeBlock(label: "Sources/Site/PostPage.swift", source: Copy.sample)
            }
        }

        Section(.class("band")) {
            div(.class("container")) {
                Heading("skerry and Astro", id: Anchors.compare)
                p(.class("section-lede")) { "Same idea, different language. Here is where they differ today." }
                div(.class("table-wrap"), .custom(name: "tabindex", value: "0"), .custom(name: "role", value: "region"), .custom(name: "aria-label", value: "Comparison table")) {
                    table(.class("compare")) {
                        caption { "Feature comparison, October 2026. Build figures: 5,000 Markdown posts on an M5 Mac." }
                        thead {
                            tr {
                                th(.scope(.col)) { "Feature" }
                                th(.scope(.col)) { "skerry" }
                                th(.scope(.col)) { "Astro 7.4" }
                            }
                        }
                        tbody {
                            for item in Copy.comparison {
                                tr {
                                    th(.scope(.row)) { item.row }
                                    td { item.skerry }
                                    td { item.astro }
                                }
                            }
                        }
                    }
                }
            }
        }

        Section(.class("band alt")) {
            div(.class("container narrow")) {
                Heading("Frequently asked questions", id: Anchors.faq)
                div(.class("faq")) {
                    for faq in Copy.faqs {
                        details {
                            summary { faq.question }
                            p { faq.answer }
                        }
                    }
                }
            }
        }

        Section(.class("cta")) {
            div(.class("container narrow center")) {
                Heading("Build your first page in five minutes")
                p { "Clone Skerry, create a site from a template and open it in your browser." }
                div(.class("actions center")) {
                    Link(to: .docs) { "Read the introduction" }
                        .attributes(.class("button primary"))
                }
            }
        }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.home] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> HomePage {
        HomePage()
    }
}
