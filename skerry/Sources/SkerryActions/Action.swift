import Foundation
import Skerry
import Synchronization

/// Every way an action can fail that its form should explain. The compiler checks that each
/// case has a message.
///
///     enum SubscribeError: String, FormError {
///         case invalidEmail, alreadySubscribed
///
///         var message: String {
///             switch self {
///             case .invalidEmail: "That doesn't look like an email address."
///             case .alreadySubscribed: "You're already on the list."
///             }
///         }
///         var field: String? { "email" }
///     }
///
/// The raw value travels in the URL (`?error=alreadySubscribed`), and a page only ever shows
/// the message of a case that exists, never text from the URL.
public protocol FormError: Error, CaseIterable, RawRepresentable<String>, Sendable {
    var message: String { get }
    /// The name of the field to mark and focus, or nil when the error is about the whole form.
    var field: String? { get }
    /// This type's case for a value that breaks a field's constraints. Without one, the form
    /// shows a message such as "Email address is required."
    static func error(for violation: FieldViolation, in field: String) -> Self?
    /// This type's case for a refused post, such as one over the rate limit. Without one, the
    /// visitor gets a plain page saying so.
    static func error(for refusal: Refusal) -> Self?
}

public extension FormError {
    var field: String? { nil }
    static func error(for violation: FieldViolation, in field: String) -> Self? { nil }
    static func error(for refusal: Refusal) -> Self? { nil }
}

/// The error type of an action that cannot fail in a way its form should explain.
public enum NoFailure: FormError {
    public init?(rawValue: String) { nil }
    public static var allCases: [Self] { [] }
    public var rawValue: String { switch self {} }
    public var message: String { switch self {} }
}

/// What a form does when it is posted. The handler gets typed, checked input; it returns
/// where to go next, or throws a `Failure` for the form to show:
///
///     let subscribe = Action<SubscribeInput, SubscribeError>("subscribe") { input, context in
///         guard try await list.add(input.email) else { throw SubscribeError.alreadySubscribed }
///         return .redirect(to: Route.subscribed)
///     }
///
/// List it in `site.actions` and show it with ``Form`` on an on-demand page. The form posts
/// to its own page's URL. The same handler answers a plain form post and one sent by the
/// form enhancer.
public struct Action<Input: FormInput, Failure: FormError>: Sendable {
    public typealias Handler = @Sendable (Input, ActionContext) async throws -> ActionResult

    /// Unique on the site; it names the form's id, its token and its rate limit.
    public let name: String
    let protection: Protection
    let access: APIAccess
    public let requirements: [Requirement]
    let handler: Handler

    /// `api` says who may call the action with JSON, on a site that sets `site.actionsAPI`.
    /// `requires` is what the visitor must be, however they reach the action; a page's own
    /// requirements in `site.requirements` do not cover JSON calls.
    public init(_ name: String, protection: Protection = .standard, api access: APIAccess = .bearer, requires requirements: [Requirement] = [], handler: @escaping Handler) {
        self.name = name
        self.protection = protection
        self.access = access
        self.requirements = requirements
        self.handler = handler
    }

    /// The hidden field for scripts to fill in, under a name none of the input's fields uses.
    var honeypot: String {
        let names = Set(Input.fields.map(\.name))
        return ["website", "homepage", "fax_number"].first { !names.contains($0) } ?? "website_url"
    }
}

/// Where a visitor goes after an action succeeds.
public struct ActionResult: Sendable {
    let route: any Routable
    var data: (any Encodable & Sendable)?

    /// Sends the visitor to a page with 303, so reloading it does not post again.
    public static func redirect(to route: any Routable) -> Self { ActionResult(route: route) }

    /// The same, with a value that JSON calls get as `data`. Forms ignore it.
    public static func redirect(to route: any Routable, returning data: some Encodable & Sendable) -> Self {
        ActionResult(route: route, data: data)
    }
}

/// What an action's handler can see and change.
public final class ActionContext: VisitorContext {
    public let request: RequestInfo
    /// The page the form was on; nil for a JSON call.
    public let route: (any Routable)?
    /// Drops cached pages by tag once a change is saved.
    public let cache: RouteCache
    /// What the site's middleware learned about the request.
    public let values: ContextValues
    private let credential: Credential
    private let site: any SiteContext
    private let current: Mutex<Session>

    enum Credential: Sendable { case anonymous, session, bearer(AccessToken) }

    init(route: (any Routable)?, session: Session, credential: Credential, cache: RouteCache, visitor: Visitor) {
        self.request = visitor.request
        self.values = visitor.values
        self.route = route
        self.cache = cache
        self.credential = credential
        self.site = visitor
        self.current = Mutex(session)
    }

    /// Who is asking. A handler only runs with a session after its CSRF token was checked.
    public var auth: Auth {
        switch credential {
        case .anonymous: .anonymous
        case .session: .session(session, csrf: CSRFVerified())
        case .bearer(let token): .bearer(token)
        }
    }

    public var stage: Stage { site.stage }
    public func siteExtension<T: SiteExtension>(_ type: T.Type) -> T? { site.siteExtension(type) }

    /// The visitor's session. Changes are sent when the action succeeds or throws a typed
    /// error. A JSON call without the site's cookies has an empty one, and its changes are lost.
    public var session: Session {
        get { current.withLock { $0 } }
        set { current.withLock { $0 = newValue } }
    }
}

/// An ``Action`` of any type, for `site.actions`.
public protocol SiteAction: Sendable {
    var name: String { get }
    /// Mistakes in the action's declaration.
    var problems: [String] { get }
    var description: ActionDescription { get }
    /// What a visitor must be to run it.
    var requirements: [Requirement] { get }
    /// The message and field of an error code the action can produce.
    func message(for code: String) -> (message: String, field: String?)?
    /// Checks a post's fields and runs the handler.
    func run(_ post: ActionPost) async -> ActionOutcome
}

/// A post that names an action, for ``SiteAction/run(_:)``.
public struct ActionPost: Sendable {
    let fields: [String: String]
    var files: [String: ReceivedFile] = [:]
    let context: ActionContext
    let visitor: Visitor
    /// Set when it was refused while it arrived.
    var refusal: Refusal?
    /// Fields a JSON call gave the wrong type of value.
    var mistyped: Set<String> = []
    let gate: Gate
    let settings: ActionsExtension
    let log: @Sendable (String) -> Void

    enum Gate: Sendable {
        /// Sent with the site's cookies: needs the token made for this path and session.
        case token(String?, path: String, sessionIsValid: Bool)
        /// Sent without them, so there is nothing for another site to abuse.
        case open(rateKey: String)
    }
}

/// How a post ended, before it becomes a response.
public struct ActionOutcome: Sendable {
    enum Kind {
        case success(ActionResult)
        /// Shown by the form; `status` is what an enhanced request gets.
        case failure(code: String, status: Int)
        case refused(Refusal)
        case page(PageError)
    }

    let kind: Kind
    /// The values to put back in the form.
    var values: [String: String] = [:]
    var issued: Int?
    /// Seconds until a rate-limited visitor can certainly post again.
    var retryAfter: Int?
}

extension Action: SiteAction {
    public func message(for code: String) -> (message: String, field: String?)? {
        FormMarkup.problem(code, for: self).map { ($0.message, $0.field) }
    }

    public var problems: [String] {
        var problems: [String] = []
        if name.isEmpty || !name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) {
            problems.append("action \"\(name)\" needs a name of lowercase letters, digits and hyphens")
        }
        let names = Input.fields.map(\.name)
        if names.isEmpty, Input.self != NoInput.self { problems.append("action \(name): \(Input.self) has no fields; use NoInput for a form that is only a button") }
        for (field, count) in Dictionary(grouping: names, by: { $0 }).mapValues(\.count) where count > 1 {
            problems.append("action \(name): \(Input.self) has \(count) fields named \(field)")
        }
        for field in names where field.isEmpty || field.hasPrefix("_") || field.contains(".") {
            problems.append("action \(name): field name \"\(field)\" is empty, starts with _ or contains a dot, which the framework uses")
        }
        for field in Input.fields where field.kind == .file && (field.types.isEmpty || field.maxSize.bytes <= 0) {
            problems.append("action \(name): the file field \(field.name) needs at least one type and a maxSize above zero")
        }
        for failure in Failure.allCases {
            if let field = failure.field, !names.contains(field) {
                problems.append("action \(name): \(Failure.self).\(failure.rawValue) names the field \(field), which \(Input.self) does not have")
            }
            if failure.rawValue.contains(".") {
                problems.append("action \(name): \(Failure.self).\(failure.rawValue) has a dot in its raw value, which the framework's own codes use")
            }
        }
        return problems.sorted()
    }

    public func run(_ post: ActionPost) async -> ActionOutcome {
        let now = post.settings.state.now()
        let client = switch post.gate {
        case .token: RateLimiter.client(post.context.request, trustedProxies: post.settings.trustedProxies)
        case .open(let key): key
        }
        let kept = Input.fields.filter { !$0.isSecret }.reduce(into: [String: String]()) { $0[$1.name] = post.fields[$1.name] }

        func refuse(_ refusal: Refusal, issued: Int? = nil) -> ActionOutcome {
            let kind = Failure.error(for: refusal).map { ActionOutcome.Kind.failure(code: $0.rawValue, status: refusal.status) } ?? .refused(refusal)
            return ActionOutcome(kind: kind, values: kept, issued: issued)
        }

        if let refusal = post.refusal {
            var outcome = refuse(refusal)
            if refusal == .rateLimited { outcome.retryAfter = protection.window }
            return outcome
        }
        guard post.settings.state.limiter.allows(name + " " + client, protection, now: now) else {
            var outcome = refuse(.rateLimited)
            outcome.retryAfter = protection.window
            return outcome
        }
        var issued: Int?
        if case .token(let token, let path, let sessionIsValid) = post.gate {
            guard sessionIsValid,
                  let made = FormToken(action: name, path: path, session: post.context.session).issued(token, signer: post.settings.signer, now: now)
            else { return refuse(.expired) }
            guard post.fields[honeypot]?.isEmpty ?? true else { return refuse(.honeypot) }
            // A lone button takes no time to fill in.
            guard Input.fields.isEmpty || Int(now.timeIntervalSince1970) - made >= protection.minimumFillTime else { return refuse(.tooFast, issued: made) }
            issued = made
        }

        do {
            for requirement in requirements { try await requirement.check(post.visitor) }
        } catch let error as PageError {
            return ActionOutcome(kind: .page(error))
        } catch {
            post.log("action \(name) could not check its requirements: \(error)")
            return ActionOutcome(kind: .failure(code: Refusal.failedCode, status: 500), values: kept, issued: issued)
        }

        var input = Input()
        for field in Input.fields {
            if field.kind == .file {
                let (file, violation) = field.check(post.files[field.name])
                if let violation {
                    let code = Failure.error(for: violation, in: field.name)?.rawValue ?? field.name + "." + violation.code
                    return ActionOutcome(kind: .failure(code: code, status: 422), values: kept, issued: issued)
                }
                if let file { field.storeFile(&input, file) }
                continue
            }
            let value = field.normalized(post.fields[field.name] ?? "")
            if let violation = post.mistyped.contains(field.name) ? .malformed : field.violation(of: value) {
                let code = Failure.error(for: violation, in: field.name)?.rawValue ?? field.name + "." + violation.code
                return ActionOutcome(kind: .failure(code: code, status: 422), values: kept, issued: issued)
            }
            field.store(&input, value)
        }
        do {
            return ActionOutcome(kind: .success(try await handler(input, post.context)))
        } catch let failure as Failure {
            return ActionOutcome(kind: .failure(code: failure.rawValue, status: 422), values: kept, issued: issued)
        } catch let error as PageError {
            return ActionOutcome(kind: .page(error))
        } catch {
            // Details are logged, never shown.
            post.log("action \(name) failed: \(error)")
            return ActionOutcome(kind: .failure(code: Refusal.failedCode, status: 500), values: kept, issued: issued)
        }
    }
}

/// The token in every form: when the form was made, signed together with the action, the page
/// and the visitor's session. Another site cannot read one, and one made for another visitor,
/// page or action does not match.
struct FormToken {
    /// Twelve hours: a form left open longer asks to be sent again.
    static let lifetime = 12 * 3600

    let action: String
    let path: String
    let session: Session

    func make(issued: Int, signer: Signer) -> String {
        "\(issued)." + signer.mac("form", [action, path, session.id, String(issued)])
    }

    /// When the form was made, if `token` is genuine and not too old.
    func issued(_ token: String?, signer: Signer, now: Date) -> Int? {
        guard let parts = token?.split(separator: ".", omittingEmptySubsequences: false).map(String.init), parts.count == 2,
              let issued = Int(parts[0]), signer.verify(parts[1], "form", [action, path, session.id, parts[0]]),
              Int(now.timeIntervalSince1970) - issued < Self.lifetime else { return nil }
        return issued
    }
}
