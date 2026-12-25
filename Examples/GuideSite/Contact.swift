#if Server && Database && Content
import Foundation
import Skerry
import SkerryActions
import SkerryDatabase

struct ContactInput: FormInput {
    var email = ""
    var message = ""

    static let fields: [FormField<Self>] = [
        .email("Your email address", name: "email", \.email),
        .multiline("Message", name: "message", \.message),
    ]
}

enum ContactError: String, FormError {
    case alreadySent

    var message: String { "You have sent us this message already." }
    var field: String? { "message" }
}

let contact = Action<ContactInput, ContactError>("contact") { input, context in
    do {
        try await context.db.query("INSERT INTO contacts (email, message) VALUES (\(input.email), \(input.message))")
    } catch let error as DatabaseError where error.kind == .uniqueViolation {
        throw ContactError.alreadySent
    }
    return .redirect(to: Route.thanks)
}

struct ContactPage: OnDemandPage {
    var meta: PageMeta {
        PageMeta(title: "Contact", description: "Write to us.")
    }

    var content: some HTML {
        Heading("Contact")
        Form(contact, submit: "Send")
    }

    static func load(_ route: Route, in context: RequestContext<Route>) -> ContactPage { ContactPage() }
}

struct CustomContactForm: HTML {
    var body: some HTML {
        Form(contact) { form in
            form.field(\.email)
            p { "We only use it to answer you." }
            form.field(\.message)
            SubmitButton("Send")
        }
    }
}

struct ThanksPage: PrerenderedPage {
    var meta: PageMeta {
        PageMeta(title: "Thank you", description: "Your message was sent.", noindex: true)
    }

    var content: some HTML {
        Heading("Thank you")
        p { "We will write back soon." }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.thanks] }

    static func load(_ route: Route, in context: PrerenderContext<Route>) -> ThanksPage { ThanksPage() }
}
#endif
