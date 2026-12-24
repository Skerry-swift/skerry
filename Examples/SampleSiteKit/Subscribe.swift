import SampleShared
import Skerry
import SkerryActions
import SkerryLive
import Synchronization

struct SubscribeInput: FormInput {
    var email = ""

    static let fields: [FormField<Self>] = [
        .email("Email address", name: "email", \.email),
    ]
}

enum SubscribeError: String, FormError {
    case invalidEmail, alreadySubscribed, tooManyAttempts

    var message: String {
        switch self {
        case .invalidEmail: "That doesn't look like an email address."
        case .alreadySubscribed: "You're already on the list."
        case .tooManyAttempts: "Too many attempts. Try again in a few minutes."
        }
    }

    var field: String? {
        switch self {
        case .invalidEmail, .alreadySubscribed: "email"
        case .tooManyAttempts: nil
        }
    }

    static func error(for violation: FieldViolation, in field: String) -> Self? { .invalidEmail }

    static func error(for refusal: Refusal) -> Self? {
        refusal == .rateLimited ? .tooManyAttempts : nil
    }
}

/// Stands in for a mailing list: addresses live as long as the process.
final class Subscribers: Sendable {
    static let shared = Subscribers()
    private let addresses = Mutex<Set<String>>(["ada@example.com"])

    /// False when the address is already on the list.
    func add(_ address: String) -> Bool {
        addresses.withLock { $0.insert(address.lowercased()).inserted }
    }

    var count: Int { addresses.withLock { $0.count } }
}

/// What the sample's cached pages depend on.
enum Tag: CacheTag { case subscribers }

let subscribe = Action<SubscribeInput, SubscribeError>("subscribe") { input, context in
    guard Subscribers.shared.add(input.email) else { throw SubscribeError.alreadySubscribed }
    try await context.cache.invalidate(Tag.subscribers)
    return .redirect(to: Route.thanks)
}

/// The server keeps this page until someone subscribes, or for five minutes.
struct ReadersPage: OnDemandPage {
    let count: Int

    var meta: PageMeta {
        PageMeta(title: "Readers", description: "How many people read Field Notes by email.")
    }

    var content: some HTML {
        Heading("Readers")
        // Subscribing invalidates the tag, which also updates every open copy of this page.
        Live(Tag.subscribers) {
            p { "\(count) \(count == 1 ? "person reads" : "people read") Field Notes by email." }
        }
        p { Link(to: .subscribe) { "Join them" } }
    }

    static func load(_ route: Route, in context: RequestContext<Route>) -> ReadersPage {
        context.cache.set(maxAge: .minutes(5), staleWhileRevalidate: .hours(1), tags: [Tag.subscribers])
        return ReadersPage(count: Subscribers.shared.count)
    }
}

/// Rendered on demand, since every visitor's form carries its own token.
struct SubscribePage: OnDemandPage {
    var meta: PageMeta {
        PageMeta(title: "Subscribe", description: "Get new Field Notes posts by email.")
    }

    var content: some HTML {
        Heading("Subscribe")
        p { "New posts by email, about once a month." }
        Form(subscribe, submit: "Subscribe")
        p { Link(to: .readers) { "How many read it?" } }
    }

    static func load(_ route: Route, in context: RequestContext<Route>) -> SubscribePage { SubscribePage() }
}

struct ThanksPage: PrerenderedPage {
    var meta: PageMeta {
        PageMeta(title: "You're subscribed", description: "Thanks for subscribing to Field Notes.", noindex: true)
    }

    var content: some HTML {
        Heading("You're subscribed")
        p {
            "The next post will come to your inbox. "
            Link(to: .home) { "Back to the posts" }
            "."
        }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.thanks] }

    static func load(_ route: Route, in context: PrerenderContext<Route>) -> ThanksPage { ThanksPage() }
}
