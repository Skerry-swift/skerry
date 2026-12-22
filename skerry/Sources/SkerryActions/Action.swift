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
    let handler: Handler

    public init(_ name: String, protection: Protection = .standard, handler: @escaping Handler) {
        self.name = name
        self.protection = protection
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

    /// Sends the visitor to a page with 303, so reloading it does not post again.
    public static func redirect(to route: any Routable) -> Self { ActionResult(route: route) }
}

/// What an action's handler can see and change.
public final class ActionContext: Sendable {
    public let request: RequestInfo
    /// The page the form was on.
    public let route: any Routable
    private let current: Mutex<Session>

    init(request: RequestInfo, route: any Routable, session: Session) {
        self.request = request
        self.route = route
        self.current = Mutex(session)
    }

    /// The visitor's session. Changes are sent when the action succeeds or throws a typed error.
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
    /// Checks a post's fields and runs the handler.
    func run(_ post: ActionPost) async -> ActionOutcome
}

/// A post that names an action, for ``SiteAction/run(_:)``.
public struct ActionPost: Sendable {
    let fields: [String: String]
    let context: ActionContext
    let path: String
    let settings: ActionsExtension
    let sessionIsValid: Bool
    let log: @Sendable (String) -> Void
}

/// How a post ended, before it becomes a response.
public struct ActionOutcome: Sendable {
    enum Kind {
        case success(any Routable)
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
    public var problems: [String] {
        var problems: [String] = []
        if name.isEmpty || !name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) {
            problems.append("action \"\(name)\" needs a name of lowercase letters, digits and hyphens")
        }
        let names = Input.fields.map(\.name)
        if names.isEmpty { problems.append("action \(name): \(Input.self) has no fields") }
        for (field, count) in Dictionary(grouping: names, by: { $0 }).mapValues(\.count) where count > 1 {
            problems.append("action \(name): \(Input.self) has \(count) fields named \(field)")
        }
        for field in names where field.isEmpty || field.hasPrefix("_") || field.contains(".") {
            problems.append("action \(name): field name \"\(field)\" is empty, starts with _ or contains a dot, which the framework uses")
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
        let client = RateLimiter.client(post.context.request, trustedProxies: post.settings.trustedProxies)
        let kept = Input.fields.filter { !$0.isSecret }.reduce(into: [String: String]()) { $0[$1.name] = post.fields[$1.name] }

        func refuse(_ refusal: Refusal, issued: Int? = nil) -> ActionOutcome {
            let kind = Failure.error(for: refusal).map { ActionOutcome.Kind.failure(code: $0.rawValue, status: refusal.status) } ?? .refused(refusal)
            return ActionOutcome(kind: kind, values: kept, issued: issued)
        }

        guard post.settings.state.limiter.allows(name + " " + client, protection, now: now) else {
            var outcome = refuse(.rateLimited)
            outcome.retryAfter = protection.window
            return outcome
        }
        guard post.sessionIsValid,
              let issued = FormToken(action: name, path: post.path, session: post.context.session).issued(post.fields["_token"], signer: post.settings.signer, now: now)
        else { return refuse(.expired) }
        guard post.fields[honeypot]?.isEmpty ?? true else { return refuse(.honeypot) }
        guard Int(now.timeIntervalSince1970) - issued >= protection.minimumFillTime else { return refuse(.tooFast, issued: issued) }

        var input = Input()
        for field in Input.fields {
            let value = field.normalized(post.fields[field.name] ?? "")
            if let violation = field.violation(of: value) {
                let code = Failure.error(for: violation, in: field.name)?.rawValue ?? field.name + "." + violation.code
                return ActionOutcome(kind: .failure(code: code, status: 422), values: kept, issued: issued)
            }
            field.store(&input, value)
        }
        do {
            return ActionOutcome(kind: .success(try await handler(input, post.context).route))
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
