import Elementary
import Foundation
import Synchronization

/// One step of a breadcrumb trail: a route and the name it shows.
public struct Breadcrumb: Sendable {
    public let name: String
    /// Root-relative path of the route.
    public let path: String
    let route: any Routable
}

/// A breadcrumb trail for the page being rendered, from the route hierarchy
/// (`Routable.parent`). A page opts in with `PageMeta.breadcrumbs()`; the trail then also
/// becomes a `BreadcrumbList` in the page's JSON-LD. Put `Breadcrumbs()` in the layout or the
/// page; on a page that has not opted in, or on the root page, it renders nothing.
///
/// Each step's name is the short title its page gives with `PageMeta.breadcrumbTitle(_:)`,
/// or that page's title. Ancestors whose page throws `PageError.notFound` or redirects are
/// left out, and so are ones whose ``Site/requirements`` the visitor does not meet. Markup: `<nav aria-label="Breadcrumb"><ol class="breadcrumbs"><li>…`, the last
/// item marked `aria-current="page"`.
public struct Breadcrumbs: HTML, Sendable {
    let label: String

    public init(label: String = "Breadcrumb") {
        self.label = label
    }

    public var body: some HTML {
        if let trail = RenderContext.current?.breadcrumbs, trail.count > 1 {
            Nav(label: label) {
                ol(.class("breadcrumbs")) {
                    for (index, crumb) in trail.enumerated() {
                        li { BreadcrumbLink(crumb: crumb, current: index == trail.count - 1) }
                    }
                }
            }
        }
    }
}

struct BreadcrumbLink: HTML, Sendable {
    let crumb: Breadcrumb
    let current: Bool

    var body: some HTML<HTMLTag.a> {
        let context = RenderContext.current
        context?.record(crumb.route)
        var attributes: [HTMLAttribute<HTMLTag.a>] = [.href(context?.href(crumb.path) ?? crumb.path)]
        if current { attributes.append(.custom(name: "aria-current", value: "page")) }
        return a(attributes: attributes) { crumb.name }
    }
}

/// Breadcrumb names by path, shared by every page of one static build so each ancestor's
/// page is loaded once, even when pages that share it render at the same time. The server
/// does not cache, since content can change between requests.
final class BreadcrumbNameCache: Sendable {
    private let loads = Mutex<[String: Task<String?, any Error>]>([:])

    func name(for path: String, load: @escaping @Sendable () async throws -> String?) async throws -> String? {
        let task = loads.withLock { loads in
            if let running = loads[path] { return running }
            let task = Task { try await load() }
            loads[path] = task
            return task
        }
        return try await task.value
    }
}

extension SiteRenderer {
    /// The trail for a page that opted in: its ancestors' names, then its own.
    func breadcrumbTrail(for route: Route, meta: PageMeta<Route>, visitor: Visitor? = nil) async throws -> [Breadcrumb] {
        var trail: [Breadcrumb] = []
        for ancestor in route.ancestors {
            guard let name = try await breadcrumbName(for: ancestor, visitor: visitor) else { continue }
            trail.append(Breadcrumb(name: name, path: ancestor.path, route: ancestor))
        }
        trail.append(Breadcrumb(name: meta.breadcrumbTitle ?? meta.title, path: route.path, route: route))
        return trail
    }

    /// Loads the ancestor's page for its short title; `nil` when it does not exist here.
    private func breadcrumbName(for route: Route, visitor: Visitor?) async throws -> String? {
        let requirements = site.requirements(route)
        if !requirements.isEmpty {
            // Its name may be private too. The static build has no visitor to check.
            guard let visitor else { return nil }
            visitor.values.noteRead("whether the visitor may open \(route.path)")
            do {
                for requirement in requirements { try await requirement.check(visitor) }
            } catch is PageError {
                return nil
            }
            return try await loadBreadcrumbName(for: route, visitor: visitor)
        }
        guard let cache = breadcrumbNames else { return try await loadBreadcrumbName(for: route) }
        let renderer = self
        return try await cache.name(for: route.path) { try await renderer.loadBreadcrumbName(for: route) }
    }

    private func loadBreadcrumbName(for route: Route, visitor: Visitor? = nil) async throws -> String? {
        let page: any PageContent<Route>
        do {
            switch site.page(route) {
            case let prerendered as any PrerenderedPage<Route>.Type:
                page = try await prerendered.load(route, in: PrerenderContext(site: site, route: route))
            case let onDemand as any OnDemandPage<Route>.Type:
                page = try await onDemand.load(route, in: RequestContext(site: site, route: route, request: visitor?.request ?? RequestInfo(method: "GET", headers: [:]), values: visitor?.values ?? ContextValues()))
            default:
                return nil
            }
        } catch PageError.notFound {
            return nil
        } catch PageError.redirect(_, _) {
            return nil
        } catch PageError.unauthorized, PageError.forbidden {
            return nil
        }
        return page.meta.breadcrumbTitle ?? page.meta.title
    }
}
