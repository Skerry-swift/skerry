import Elementary
import Foundation

/// Checks shared by the static build and `SkerryTesting`.
public enum PageKindCheck {
    static func neitherKind<Route: Routable>(route: Route, pageType: any Page<Route>.Type) -> String {
        "\(route.path) renders with \(pageType), which conforms to Page directly; conform to PrerenderedPage or OnDemandPage"
    }

    /// Fragment-link problems: a page-anchor link whose route renders with another page
    /// type, or an id the rendered target page does not have.
    public static func problems<Route: Routable>(
        site: Site<Route>, links: [(from: String, link: FragmentLink)], anchors: [String: [String]]
    ) -> [String] {
        var problems: [String] = []
        for (from, link) in links {
            guard let target = link.route as? Route else { continue }
            let pageType = site.page(target)
            if let owner = link.owner, owner != pageType.anchorsType {
                problems.append("\(from) links to \(target.path)#\(link.id) with \(link.ownerName ?? "an Anchors enum"), but \(target.path) renders with \(pageType), whose anchors are \(pageType.anchorsName)")
                continue
            }
            guard let ids = anchors[target.path] else { continue }
            if !ids.contains(link.id) {
                problems.append("\(from) links to \(target.path)#\(link.id), but that page has no heading with id \(link.id)")
            }
        }
        return problems
    }
}

/// A rendered HTML response.
public struct RenderedPage: Sendable {
    public let html: String
    public let status: Int
    public let noindex: Bool
    /// Every route a `Link` on the page points at.
    public let links: [any Routable]
    /// Every `Link(to:fragment:)` on the page.
    public let fragmentLinks: [FragmentLink]
    /// Heading ids on the page, aliases included.
    public let anchors: [String]
    /// The content's date: `Last-Modified` and the sitemap's `lastmod`.
    public let lastModified: Date?
    /// `Cache-Control` from the page's policy and its route's rendering mode.
    public let cacheControl: String
    /// Content-model rules the page broke at render time (for example a link inside a link).
    public let contentModelProblems: [String]
    /// The generated stylesheet for the layout primitives the page uses, if any.
    public let layoutStylesheet: GeneratedStylesheet?
    /// Problems that do not fail the build, such as a layout too wide to reflow at 320 px.
    public let warnings: [String]
    /// What extensions recorded while the page rendered, such as the images it shows.
    public let records: [any Sendable]
    /// Files the page preloads, from extensions.
    public let preloads: [Preload]
    /// Headers components added, such as `Set-Cookie`.
    public let responseHeaders: [(String, String)]
    /// True when the page holds something made for one visitor, such as a form's token.
    let isPersonal: Bool
    /// The inline scripts the framework wrote, which the page's CSP allows by hash.
    public let scripts: [PageScript]
    /// What `scripts` weigh, compressed.
    public let scriptWeights: [RouteWeight.Contributor]

    var sitemapDate: Date? { lastModified }
}

public enum RenderResult: Sendable {
    case page(RenderedPage)
    case redirect(location: String, permanent: Bool)
}

/// Turns routes into full HTML documents. Shared by the static build, the server and
/// `SkerryTesting`.
public struct SiteRenderer<Route: Routable>: Sendable {
    public let site: Site<Route>
    /// Put CSP and referrer policy in `<meta>` tags, for static hosts without a header file.
    var metaHeaders = false
    /// Breadcrumb names shared across one static build; `nil` loads ancestors every time.
    var breadcrumbNames: BreadcrumbNameCache?

    public init(site: Site<Route>) {
        self.site = site
    }

    /// Loads and renders one route. `PageError.redirect` becomes `.redirect`; other errors,
    /// including `PageError.notFound`, are thrown for the caller to map.
    public func render(_ route: Route, request: RequestInfo? = nil) async throws -> RenderResult {
        try await render(route, request: request, cache: PageCache(routes: nil))
    }

    func render(_ route: Route, request: RequestInfo?, cache: PageCache, visitor: Visitor? = nil) async throws -> RenderResult {
        let pageType = site.page(route)
        do {
            let page: any PageContent<Route>
            switch pageType {
            case let prerendered as any PrerenderedPage<Route>.Type:
                page = try await prerendered.load(route, in: PrerenderContext(site: site, route: route))
            case let onDemand as any OnDemandPage<Route>.Type:
                let request = request ?? RequestInfo(method: "GET", headers: [:])
                page = try await onDemand.load(route, in: RequestContext(site: site, route: route, request: request, cache: cache, values: visitor?.values ?? ContextValues()))
            default:
                throw SiteBuildError([PageKindCheck.neitherKind(route: route, pageType: pageType)])
            }
            // A prerendered page's components never see a request, even in development, so
            // what the build would refuse shows up there too.
            let visible = pageType is any OnDemandPage<Route>.Type ? request ?? RequestInfo(method: "GET", headers: [:]) : nil
            return .page(try await render(page, layout: site.layout, route: route, status: 200, request: visible, visitor: visitor))
        } catch PageError.redirect(let target, let permanent) {
            return .redirect(location: target.path, permanent: permanent)
        }
    }

    /// Renders content that has no route of its own, such as the not-found page.
    public func renderStatusPage(_ content: any PageContent<Route>, status: Int) async throws -> RenderedPage {
        try await document(for: content, route: nil, status: status)
    }

    /// Renders already-loaded page content as if it were served at `route`.
    public func render(content: any PageContent<Route>, at route: Route?, status: Int = 200) async throws -> RenderedPage {
        try await document(for: content, route: route, status: status)
    }

    func document(for content: any PageContent<Route>, route: Route?, status: Int) async throws -> RenderedPage {
        try await render(content, layout: site.layout, route: route, status: status)
    }

    private func render<P: PageContent<Route>, L: SiteLayout>(
        _ page: P, layout: L, route: Route?, status: Int, request: RequestInfo? = nil, visitor: Visitor? = nil
    ) async throws -> RenderedPage {
        let meta = page.meta
        var trail: [Breadcrumb]?
        if let route, meta.showsBreadcrumbs {
            trail = try await breadcrumbTrail(for: route, meta: meta, visitor: visitor)
        }
        let context = RenderContext(currentPath: route?.path, language: site.language, basePath: site.basePath, breadcrumbs: trail, extensions: site.extensions, stage: site.stage, request: request, resolveLink: { [site] in site.resolveLink($0, in: $1) })
        if let record = meta.image?.record { context.record(record) }
        let canonical: String? = switch meta.canonical {
        case .current: route.map(site.url(for:))
        case .route(let other): site.url(for: other)
        case .none: nil
        }
        let jsonLD = JSONLDGraph(site: site, meta: meta, pageURL: route.map(site.url(for:)), breadcrumbs: trail ?? []).build()
        let metaCSP = metaHeaders ? site.security.metaContentSecurityPolicy(stage: site.stage) : nil
        var head = PageHead()
        for siteExtension in site.extensions {
            let more = siteExtension.head(for: P.self)
            head.preloads += more.preloads.filter { !head.preloads.contains($0) }
            head.problems += more.problems
        }
        let document = Document(site: site, pageMeta: meta, canonical: canonical, jsonLD: jsonLD, metaCSP: metaCSP, preloads: head.preloads, layout: layout, page: page)
        let rendered = try await RenderContext.$current.withValue(context) {
            try await "<!DOCTYPE html>" + document.renderAsync()
        }
        if site.viewTransitions { context.recordLayout([.viewTransitions], warnings: []) }
        var (html, layoutStylesheet) = context.finishLayout(rendered, tool: site.cssTool)
        // The graph is in the head, written before the body said which videos it has.
        var graph = jsonLD
        let videos = context.recorded.compactMap { $0 as? VideoListing }
        if !videos.isEmpty, let route {
            var builder = JSONLDGraph(site: site, meta: meta, pageURL: site.url(for: route), breadcrumbs: trail ?? [])
            var seen: Set<String> = []
            builder.videos = videos.filter { seen.insert($0.path).inserted }
            graph = builder.build()
            html = html.replacingOccurrences(of: jsonLD.serialized(), with: graph.serialized())
        }
        let headMetaProblems = HeadMeta.merged(site: site.meta, page: meta.headMeta).compactMap { tag in
            tag.reservedReason.map { "\(tag.description) cannot be set with HeadMeta; \($0)" }
        }
        var warnings: [String] = []
        for warning in context.layoutWarnings where !warnings.contains(warning) { warnings.append(warning) }
        let scriptWeights = context.scripts.map { script in
            let source = Data(script.source.utf8)
            return RouteWeight.Contributor(kind: .js, name: script.name, size: ByteSize(bytes: ByteMeasure.inProcess(source, method: ByteMeasure.fallbackMethod)), uncompressed: source.count)
        }
        var scriptProblems: [String] = []
        if let route, let problem = site.budgets.scriptProblem(for: route, scripts: scriptWeights) {
            if site.budgets.budget(for: route).severity == .error { scriptProblems.append(problem) } else { warnings.append(problem) }
        }
        let storable = !context.isUncacheable && !context.responseHeaders.contains { $0.0.lowercased() == "set-cookie" }
        return RenderedPage(
            html: html, status: status, noindex: meta.noindex, links: context.linkedRoutes,
            fragmentLinks: context.linkedFragments, anchors: context.anchors, lastModified: meta.sitemapDate,
            cacheControl: !storable ? "no-store" : route.map { meta.cachePolicy.headerValue(for: site.rendering(of: $0)) } ?? "no-cache",
            contentModelProblems: context.contentModelProblems + context.remoteImageOrigins.subtracting(site.security.imageOrigins).sorted().map {
                "an image loads from \($0), which the CSP blocks; allow it with SecurityPolicy.allowImages(from:)"
            } + JSONLDGraph<Route>.problems(in: graph) + headMetaProblems + MarkupCheck.problems(in: html) + head.problems.map { "\(P.self) \($0)" } + scriptProblems,
            layoutStylesheet: layoutStylesheet, warnings: warnings, records: context.recorded, preloads: head.preloads,
            responseHeaders: context.responseHeaders, isPersonal: !storable, scripts: context.scripts, scriptWeights: scriptWeights
        )
    }
}

/// The document shell `Page` owns: `<html lang>`, the full `<head>`, skip link and landmarks.
struct Document<Route: Routable, L: SiteLayout, P: PageContent<Route>>: HTML {
    let site: Site<Route>
    let pageMeta: PageMeta<Route>
    let canonical: String?
    let jsonLD: JSON
    let metaCSP: String?
    let preloads: [Preload]
    let layout: L
    let page: P

    func absolute(_ url: String) -> String {
        url.hasPrefix("/") ? site.baseURL + url : url
    }

    var body: some HTML {
        html(.lang(site.language)) {
            head {
                meta(.charset(.utf8))
                if let metaCSP {
                    // First, so it covers every resource after it.
                    meta(.custom(name: "http-equiv", value: "Content-Security-Policy"), .content(metaCSP))
                    meta(.name("referrer"), .content("strict-origin-when-cross-origin"))
                    if site.stage != .production && !pageMeta.noindex {
                        // No header file, so the stage's noindex goes in the page.
                        meta(.name("robots"), .content("noindex"))
                    }
                }
                meta(.name("viewport"), .content("width=device-width, initial-scale=1"))
                title { site.documentTitle(pageMeta) }
                meta(.name(.description), .content(pageMeta.description))
                if let canonical {
                    link(.rel(.canonical), .href(canonical))
                }
                if pageMeta.noindex {
                    meta(.name("robots"), .content("noindex"))
                }
                meta(.property("og:type"), .content(pageMeta.openGraphType))
                meta(.property("og:title"), .content(pageMeta.title))
                meta(.property("og:description"), .content(pageMeta.description))
                if let canonical {
                    meta(.property("og:url"), .content(canonical))
                }
                meta(.property("og:site_name"), .content(site.name))
                meta(.property("og:locale"), .content(site.language.replacingOccurrences(of: "-", with: "_")))
                if case .article(let info) = pageMeta.kind {
                    meta(.property("article:published_time"), .content(ISODate.timestamp(info.published)))
                    if let modified = info.modified {
                        meta(.property("article:modified_time"), .content(ISODate.timestamp(modified)))
                    }
                }
                if let image = pageMeta.image {
                    meta(.property("og:image"), .content(absolute(image.url)))
                    meta(.property("og:image:alt"), .content(image.alt))
                    if let width = image.width { meta(.property("og:image:width"), .content(String(width))) }
                    if let height = image.height { meta(.property("og:image:height"), .content(String(height))) }
                }
                meta(.name("twitter:card"), .content(pageMeta.image == nil ? "summary" : "summary_large_image"))
                for tag in HeadMeta.merged(site: site.meta, page: pageMeta.headMeta) where tag.reservedReason == nil {
                    switch tag.key {
                    case .name(let name):
                        if let media = tag.media {
                            meta(.custom(name: "name", value: name), .content(tag.content), .custom(name: "media", value: media))
                        } else {
                            meta(.custom(name: "name", value: name), .content(tag.content))
                        }
                    case .property(let property):
                        meta(.custom(name: "property", value: property), .content(tag.content))
                    }
                }
                // Preloads before the stylesheets, so the fetches start before CSS is parsed.
                for preload in preloads {
                    if preload.crossOrigin {
                        link(
                            .rel(.preload), .href(site.href(preload.asset.href)), .custom(name: "as", value: preload.kind),
                            .custom(name: "type", value: preload.asset.contentType), .custom(name: "crossorigin", value: "anonymous")
                        )
                    } else {
                        link(.rel(.preload), .href(site.href(preload.asset.href)), .custom(name: "as", value: preload.kind), .custom(name: "type", value: preload.asset.contentType))
                    }
                }
                if let favicon = site.favicon {
                    link(.rel(.icon), .href(site.href(favicon.href)), .custom(name: "type", value: favicon.contentType))
                }
                // Feed autodiscovery.
                for file in site.generatedFiles {
                    if let feed = file.feed {
                        link(
                            .custom(name: "rel", value: "alternate"), .custom(name: "type", value: feed.format.mediaType),
                            .custom(name: "title", value: feed.title ?? site.name), .href(site.href(file.path))
                        )
                    }
                }
                // The layout primitives' stylesheet, once the body has rendered and its rules are known.
                HTMLRaw(RenderContext.layoutStylesheetPlaceholder)
                // Extension stylesheets (such as fonts) go first, so site styles can use them.
                for stylesheet in site.allStylesheets {
                    link(
                        .rel(.stylesheet), .href(site.href(stylesheet.href)),
                        .custom(name: "integrity", value: stylesheet.integrity),
                        .custom(name: "crossorigin", value: "anonymous")
                    )
                }
                // A JSON-LD data block. `JSON.serialized()` escapes `<`, `>` and `&`, so
                // this is the one place the framework itself writes unescaped markup.
                HTMLRaw("<script type=\"application/ld+json\">" + jsonLD.serialized() + "</script>")
            }
            Elementary.body {
                a(.class("skip-link"), .href("#main")) { site.skipLinkText }
                layout.pageHeader.environment(Outline.$current, Outline(level: 1))
                main(.id("main"), .tabindex(-1)) {
                    page.content
                }
                .environment(Outline.$current, Outline(level: 1))
                layout.pageFooter.environment(Outline.$current, Outline(level: 1))
            }
        }
    }
}
