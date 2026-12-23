import SampleShared
import Skerry
import SkerryActions
import Synchronization

/// The one person who can sign in to the sample. A site with accounts keeps them in its
/// database and checks a password hash, or sends people to a sign-in provider.
final class Editor: Sendable {
    struct Photo: Sendable { let name: String, type: String, size: String }

    static let shared = Editor()
    /// From the environment; nobody can sign in without it.
    let password = Mutex<Secret?>(nil)
    /// Only what the page shows; a real site would keep the file.
    let photo = Mutex<Photo?>(nil)
}

struct User: Sendable { let name: String }

enum UserKey: ContextKey { typealias Value = User }

extension VisitorContext {
    var user: User? { values[UserKey.self] }
}

extension Requirement {
    static let signedIn = Requirement("signed in") { $0.user != nil }
}

/// Turns the session into a user, before every on-demand page, form and JSON call.
let findUser: Middleware<Route> = { context in
    guard let name = context.session?["user"] else { return }
    context.values[UserKey.self] = User(name: name)
}

struct SignInInput: FormInput {
    var password = ""

    static let fields: [FormField<Self>] = [
        .password("Password", name: "password", \.password, autocomplete: "current-password"),
    ]
}

enum SignInError: String, FormError {
    case wrongPassword
    var message: String { "That password is not right." }
    var field: String? { "password" }
}

let signIn = Action<SignInInput, SignInError>("sign-in", api: .none) { input, context in
    guard Editor.shared.password.withLock({ $0 })?.matches(input.password) == true else { throw SignInError.wrongPassword }
    context.session.rotate()
    context.session["user"] = author.name
    return .redirect(to: Route.account)
}

let signOut = Action<NoInput, NoFailure>("sign-out", requires: [.signedIn]) { _, context in
    context.session.signOut()
    return .redirect(to: Route.home)
}

struct PhotoInput: FormInput {
    var photo: UploadedFile?

    static let fields: [FormField<Self>] = [
        .file("Photo", name: "photo", \.photo, types: [.jpeg, .png], maxSize: .mb(2)),
    ]
}

let setPhoto = Action<PhotoInput, NoFailure>("set-photo", requires: [.signedIn]) { input, context in
    if let photo = input.photo {
        Editor.shared.photo.withLock { $0 = .init(name: photo.filename, type: photo.type.name, size: "\(photo.size)") }
    }
    return .redirect(to: Route.account)
}

struct SignInPage: OnDemandPage {
    var meta: PageMeta { PageMeta(title: "Sign in", description: "For the editor of Field Notes.", noindex: true) }

    var content: some HTML {
        Heading("Sign in")
        Form(signIn, submit: "Sign in")
    }

    static func load(_ route: Route, in context: RequestContext<Route>) throws -> SignInPage {
        if context.user != nil { throw PageError.redirect(to: Route.account, permanent: false) }
        return SignInPage()
    }
}

/// Only for someone signed in: `site.requirements` says so, not this page.
struct AccountPage: OnDemandPage {
    let name: String
    let photo: Editor.Photo?

    var meta: PageMeta { PageMeta(title: "Your account", description: "The editor's own page.", noindex: true) }

    var content: some HTML {
        Heading("Your account")
        p { "Signed in as \(name)." }
        if let photo { p { "Your photo: \(photo.name) (\(photo.type), \(photo.size))." } }
        Form(setPhoto, submit: "Save photo")
        Form(signOut, submit: "Sign out")
    }

    static func load(_ route: Route, in context: RequestContext<Route>) -> AccountPage {
        AccountPage(name: context.user?.name ?? "", photo: Editor.shared.photo.withLock { $0 })
    }
}
