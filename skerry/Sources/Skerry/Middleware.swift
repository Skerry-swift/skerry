import Foundation

/// Names a value that middleware gives to pages and actions:
///
///     enum UserKey: ContextKey { typealias Value = User }
///
///     extension VisitorContext {
///         var user: User? { values[UserKey.self] }
///     }
public protocol ContextKey {
    associatedtype Value: Sendable
}

/// What middleware learned about a request, by ``ContextKey``. A page that reads one, set or
/// not, is never stored in the route cache, since the next visitor's may differ.
public struct ContextValues: Sendable {
    private var storage: [ObjectIdentifier: any Sendable] = [:]
    /// Set while a page renders, to learn whether it depends on who asked.
    private var reads: RequestReads?

    public init() {}

    public subscript<Key: ContextKey>(_ key: Key.Type) -> Key.Value? {
        get {
            reads?.note("the context value \(Key.self)")
            return storage[ObjectIdentifier(key)] as? Key.Value
        }
        set { storage[ObjectIdentifier(key)] = newValue }
    }

    func noteRead(_ name: String) { reads?.note(name) }

    func noting(_ reads: RequestReads) -> ContextValues {
        var copy = self
        copy.reads = reads
        return copy
    }
}

/// A context that belongs to one visitor's request: middleware's, an on-demand page's and an
/// action's. Prerendered pages have none, so the compiler stops them from reading it.
public protocol VisitorContext: SiteContext {
    var request: RequestInfo { get }
    var values: ContextValues { get }
}

/// Runs before an on-demand page, a form post and a JSON call, in the order of
/// `site.middleware`. It can set values, or throw a ``PageError`` to answer instead:
///
///     site.middleware = [{ context in
///         guard let id = context.session?["user"] else { return }
///         context.values[UserKey.self] = try await users.find(id)
///     }]
///
/// Prerendered pages are the same for everyone, so it never runs for them. To keep visitors
/// out of a route, use ``Site/requirements``: the build then also checks the route.
public typealias Middleware<Route: Routable> = @Sendable (inout MiddlewareContext<Route>) async throws -> Void

public struct MiddlewareContext<Route: Routable>: VisitorContext {
    public let site: Site<Route>
    /// The page asked for, or the one a form was on; nil for a JSON call to an action.
    public let route: Route?
    public let request: RequestInfo
    public var values: ContextValues

    public var stage: Stage { site.stage }
    public func siteExtension<T: SiteExtension>(_ type: T.Type) -> T? { site.siteExtension(type) }
}

/// A request after middleware ran, for ``Requirement``s and extensions.
public struct Visitor: VisitorContext {
    public let request: RequestInfo
    public let values: ContextValues
    public let stage: Stage
    let extensions: [any SiteExtension]

    public func siteExtension<T: SiteExtension>(_ type: T.Type) -> T? { extensions.lazy.compactMap { $0 as? T }.first }
}

/// Something a visitor must be to open a page or run an action. Write it once and use it for
/// both:
///
///     extension Requirement {
///         static let signedIn = Requirement("signed in") { $0.user != nil }
///         static let admin = Requirement("an admin", otherwise: .forbidden) { $0.user?.isAdmin == true }
///     }
///
///     site.requirements = { route in
///         switch route {
///         case .account: [.signedIn]
///         default: []
///         }
///     }
///
///     let rename = Action<RenameInput, RenameError>("rename", requires: [.signedIn]) { … }
public struct Requirement: Sendable {
    /// What happens to a visitor who does not meet it.
    public enum Refusal: Sendable {
        /// 401, or `site.signIn`'s page when it is set: signing in may help.
        case unauthorized
        /// 403: signing in would not help.
        case forbidden
    }

    /// Completes "needs a visitor who is …", for messages.
    public let name: String
    let refusal: Refusal
    let test: @Sendable (any VisitorContext) async throws -> Bool

    public init(_ name: String, otherwise refusal: Refusal = .unauthorized, _ test: @escaping @Sendable (any VisitorContext) async throws -> Bool) {
        self.name = name
        self.refusal = refusal
        self.test = test
    }

    /// Throws ``PageError/unauthorized`` or ``PageError/forbidden`` when `visitor` does not meet it.
    public func check(_ visitor: any VisitorContext) async throws {
        guard try await !test(visitor) else { return }
        switch refusal {
        case .unauthorized: throw PageError.unauthorized
        case .forbidden: throw PageError.forbidden
        }
    }
}

extension Site {
    /// Runs the middleware, then the route's requirements; throws what refuses the visitor.
    func visitor(for request: RequestInfo, route: Route?, values: ContextValues = ContextValues()) async throws -> Visitor {
        var context = MiddlewareContext(site: self, route: route, request: request, values: values)
        for step in middleware { try await step(&context) }
        let visitor = Visitor(request: request, values: context.values, stage: stage, extensions: extensions)
        if let route {
            for requirement in requirements(route) { try await requirement.check(visitor) }
        }
        return visitor
    }

    /// Why a prerendered or listed route cannot have the requirements it has.
    func requirementProblem(for route: Route) -> String? {
        let names = requirements(route).map(\.name)
        guard !names.isEmpty else { return nil }
        let needs = "\(route.path) needs a visitor who is \(names.joined(separator: " and "))"
        return rendering(of: route) == .prerender
            ? "\(needs), but it is prerendered, so everyone would get it; make its page an OnDemandPage"
            : "\(needs), so search engines cannot open it; leave it out of sitemapRoutes"
    }
}

/// Takes the body of a request while it arrives, so a large one never sits in memory. An
/// extension makes one in ``SiteExtension/receiver(for:context:)``, and finds it again as
/// ``RequestInfo/receiver`` when it answers the request.
public protocol BodyReceiver: Sendable {
    /// Returns false to stop reading: the server then sends the answer and closes the connection.
    func receive(_ chunk: Data) async -> Bool
}
