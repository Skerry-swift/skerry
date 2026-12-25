#if Server && Database && Content
import Foundation
import Skerry
import SkerryActions
import SkerryDatabase
import SkerryLive

let migrations = [
    Migration("0001-guestbook", """
        CREATE TABLE entries (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            signed_at TIMESTAMP NOT NULL
        )
        """),
    Migration("0002-contacts", "CREATE TABLE contacts (email TEXT NOT NULL, message TEXT NOT NULL, UNIQUE (email, message))"),
]

struct GuestbookEntry: Decodable, Sendable {
    let id: String
    let name: String
    let signedAt: Date
}

enum Tag: CacheTag { case guestbook }

struct SignInput: FormInput {
    var name = ""

    static let fields: [FormField<Self>] = [
        .text("Your name", name: "name", \.name),
    ]
}

let sign = Action<SignInput, NoFailure>("sign") { input, context in
    let id = UUID().uuidString
    try await context.db.query("INSERT INTO entries (id, name, signed_at) VALUES (\(id), \(input.name), \(Date()))")
    try await context.cache.invalidate(Tag.guestbook)
    return .redirect(to: Route.guestbook)
}

struct GuestbookPage: OnDemandPage {
    let entries: [GuestbookEntry]

    var meta: PageMeta {
        PageMeta(title: "Guestbook", description: "Who has been here.")
    }

    var content: some HTML {
        Heading("Guestbook")
        Form(sign, submit: "Sign")
        Live(Tag.guestbook) {
            ul {
                for entry in entries {
                    li { "\(entry.name), "; Time(entry.signedAt) }
                }
            }
        }
    }

    static func load(_ route: Route, in context: RequestContext<Route>) async throws -> GuestbookPage {
        let entries = try await context.db.query(
            "SELECT id, name, signed_at FROM entries ORDER BY signed_at DESC LIMIT \(50)",
            as: GuestbookEntry.self
        )
        return GuestbookPage(entries: entries)
    }
}

func rename(_ id: String, to name: String, in db: Database) async throws {
    try await db.transaction {
        guard let entry = try await db.first("SELECT id, name, signed_at FROM entries WHERE id = \(id)", as: GuestbookEntry.self) else {
            throw PageError.notFound
        }
        try await db.query("UPDATE entries SET name = \(name) WHERE id = \(entry.id)")
    }
}
#endif
