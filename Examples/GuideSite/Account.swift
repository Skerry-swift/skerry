#if Server && Database && Content
import Foundation
import Skerry
import SkerryActions

struct User: Sendable {
    let id: String
    let name: String
}

enum UserKey: ContextKey { typealias Value = User }

extension VisitorContext {
    var user: User? { values[UserKey.self] }
}

extension Requirement {
    static let signedIn = Requirement("signed in") { $0.user != nil }
}

let findUser: Middleware<Route> = { context in
    guard let id = context.session?["user"] else { return }
    context.values[UserKey.self] = try await users.find(id)
}

struct SignInInput: FormInput {
    var email = ""
    var password = ""

    static let fields: [FormField<Self>] = [
        .email("Email address", name: "email", \.email),
        .password("Password", name: "password", \.password, autocomplete: "current-password"),
    ]
}

enum SignInError: String, FormError {
    case wrongPassword

    var message: String { "That email address and password don't match." }
    var field: String? { "password" }
}

let signIn = Action<SignInInput, SignInError>("sign-in", api: .none) { input, context in
    guard let user = try await users.check(input.email, password: input.password) else {
        throw SignInError.wrongPassword
    }
    context.session.rotate()
    context.session["user"] = user.id
    return .redirect(to: Route.account)
}

let signOut = Action<NoInput, NoFailure>("sign-out", requires: [.signedIn]) { _, context in
    context.session.signOut()
    return .redirect(to: Route.home)
}

struct PhotoInput: FormInput {
    var photo: UploadedFile?

    static let fields: [FormField<Self>] = [
        .file("Photo", name: "photo", \.photo, types: [.jpeg, .png], maxSize: .mb(5)),
    ]
}

let setPhoto = Action<PhotoInput, NoFailure>("set-photo", requires: [.signedIn]) { input, context in
    try input.photo?.move(to: photoFolder.appending(path: UUID().uuidString))
    return .redirect(to: Route.account)
}

struct SignInPage: OnDemandPage {
    var meta: PageMeta { PageMeta(title: "Sign in", description: "For members.", noindex: true) }

    var content: some HTML {
        Heading("Sign in")
        Form(signIn, submit: "Sign in")
    }

    static func load(_ route: Route, in context: RequestContext<Route>) -> SignInPage { SignInPage() }
}

struct AccountPage: OnDemandPage {
    let name: String

    var meta: PageMeta { PageMeta(title: "Your account", description: "Your own page.", noindex: true) }

    var content: some HTML {
        Heading("Hello, \(name)")
        Form(setPhoto, submit: "Save photo")
        Form(signOut, submit: "Sign out")
    }

    static func load(_ route: Route, in context: RequestContext<Route>) throws -> AccountPage {
        guard let user = context.user else { throw PageError.unauthorized }
        return AccountPage(name: user.name)
    }
}

/// Stands in for the site's own accounts, which Skerry does not have.
struct Users: Sendable {
    func find(_ id: String) async throws -> User? { id == "ada" ? User(id: "ada", name: "Ada") : nil }
    func check(_ email: String, password: String) async throws -> User? { nil }
}

let users = Users()
let photoFolder = URL.temporaryDirectory
#endif
