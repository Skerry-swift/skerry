#if Database
import Foundation
import Skerry
import SkerryActions
@testable import SkerryDatabase
import Testing

// The phase 3b gate, on a site small enough to read: a list kept in the database, on a cached
// page, and one action that adds to it from a form or a JSON call.

enum BookRoute: Routable {
    case entries, sign

    var location: RouteLocation {
        switch self {
        case .entries: []
        case .sign: ["sign"]
        }
    }

    init?(location: RouteLocation) {
        if location.matches() { self = .entries } else if location.matches("sign") { self = .sign } else { return nil }
    }
}

enum BookTag: CacheTag { case entries }

struct SignInput: FormInput {
    var name = ""
    static let fields: [FormField<Self>] = [.text("Name", name: "name", \.name)]
}

enum SignError: String, FormError {
    case alreadySigned
    var message: String { "You already signed." }
    var field: String? { "name" }
}

let sign = Action<SignInput, SignError>("sign") { input, context in
    do {
        try await context.db.query("INSERT INTO entries (name) VALUES (\(input.name))")
    } catch let error as DatabaseError where error.kind == .uniqueViolation {
        throw SignError.alreadySigned
    }
    try await context.cache.invalidate(BookTag.entries)
    return .redirect(to: BookRoute.entries)
}

struct EntriesPage: OnDemandPage {
    let names: [String]
    var meta: PageMeta<BookRoute> { PageMeta(title: "Guest book", description: "Who was here.") }
    var content: some HTML {
        Heading("Guest book")
        p { "signed: \(names.joined(separator: ", "))" }
    }

    static func load(_ route: BookRoute, in context: RequestContext<BookRoute>) async throws -> EntriesPage {
        context.cache.set(maxAge: .hours(1), tags: [BookTag.entries])
        return EntriesPage(names: try await context.db.query("SELECT name FROM entries ORDER BY name", as: String.self))
    }
}

struct SignPage: OnDemandPage {
    var meta: PageMeta<BookRoute> { PageMeta(title: "Sign", description: "Sign the guest book.") }
    var content: some HTML {
        Heading("Sign")
        Form(sign, submit: "Sign")
    }
    static func load(_ route: BookRoute, in context: RequestContext<BookRoute>) -> SignPage { SignPage() }
}

struct BookLayout: SiteLayout {
    var pageHeader: some HTML { EmptyHTML() }
    var pageFooter: some HTML { EmptyHTML() }
}

struct BookMissing: PageContent {
    var meta: PageMeta<BookRoute> { .status(title: "Not found", description: "Nothing here") }
    var content: some HTML { Heading("Not found") }
}

@Suite("Phase 3b gate")
struct GateTests {
    static let key = String(repeating: "a", count: 40)

    static func server(_ database: Database) -> SiteServer<BookRoute> {
        var site = Site<BookRoute>(
            name: "Book", url: "https://book.example", description: "A guest book.", language: "en",
            publisher: .person(Person(name: "Ada", url: "/", jobTitle: "x", description: "x")),
            pages: [EntriesPage.self, SignPage.self],
            page: { $0 == .entries ? EntriesPage.self : SignPage.self },
            layout: BookLayout(), notFound: BookMissing(), stage: .production
        )
        site.database = database
        site.actions = [sign]
        site.sessionKey = secret("SESSION_KEY", String(repeating: "k", count: 40))
        site.actionsAPI = ActionsAPI(keys: ["app": secret("API_KEY", key)])
        return SiteServer(site: site)
    }

    @Test(arguments: Engine.available) func aFormAndAJSONCallShareAHandlerAndTheirChangeDropsTheCachedPage(engine: Engine) async throws {
        try await engine.run([Migration("0001", "CREATE TABLE entries (name TEXT PRIMARY KEY)")]) { database in
            let server = Self.server(database)
            func entries() async -> (html: String, isHit: Bool) {
                let response = await server.respond(method: "GET", path: "/")
                return (String(decoding: response.body, as: UTF8.self), response.header("Cache-Status") != nil)
            }
            func call(_ name: String, _ headers: [String: String]) async -> ServedResponse {
                await server.respond(method: "POST", path: "/api/sign", headers: ["Content-Type": "application/json"].merging(headers) { $1 }, body: Data(#"{"name":"\#(name)"}"#.utf8))
            }
            #expect(await !entries().isHit)
            // The page comes from the cache: a change behind its back does not show.
            try await database.query("INSERT INTO entries (name) VALUES (\("Quiet"))")
            let cached = await entries()
            #expect(cached.isHit && !cached.html.contains("Quiet"))

            // A bearer call needs no CSRF token, and its change drops the page by tag.
            #expect(await call("Ada", ["Authorization": "Bearer " + Self.key]).status == 200)
            let fresh = await entries()
            #expect(!fresh.isHit && fresh.html.contains("signed: Ada, Quiet"))
            #expect(await entries().isHit)

            // The form: the same handler, with the same error, and a CSRF token.
            let page = await server.respond(method: "GET", path: "/sign/")
            let cookie = String(try #require(page.header("Set-Cookie")).split(separator: ";")[0])
            let token = try #require(String(decoding: page.body, as: UTF8.self).firstMatch(of: /name="_token" value="([^"]+)"/)).1
            #expect(await call("Eve", ["Cookie": cookie]).status == 403)
            try await Task.sleep(for: .seconds(4))
            func post(_ name: String) async -> String? {
                await server.respond(
                    method: "POST", path: "/sign/", headers: ["Content-Type": "application/x-www-form-urlencoded", "Cookie": cookie],
                    body: Data("_action=sign&_token=\(token)&name=\(name)".utf8)
                ).header("Location")
            }
            #expect(await post("Ada") == "/sign/?error=alreadySigned&form=sign")
            #expect(String(decoding: await call("Ada", ["Authorization": "Bearer " + Self.key]).body, as: UTF8.self).contains(#""code":"alreadySigned","field":"name""#))
            #expect(await entries().isHit)
            #expect(await post("Bob") == "/")
            let last = await entries()
            #expect(!last.isHit && last.html.contains("signed: Ada, Bob, Quiet") && !last.html.contains("Eve"))
        }
    }

    @Test func theCommandMigratesAndDevelopmentNeedsNoSetup() async throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = Database(url: secret("DATABASE_URL", "sqlite:" + folder.appending(path: "b.sqlite").path), migrations: [Migration("0001", "CREATE TABLE entries (name TEXT PRIMARY KEY)")])
        let site = Self.server(database).site
        #expect(await SiteCommand.run(site, arguments: ["db", "migrate"]) == 0)
        #expect(await SiteCommand.run(site, arguments: ["nonsense"]) == 64)
        // The command closed the database; a new one finds the table.
        let again = Database(url: secret("DATABASE_URL", "sqlite:" + folder.appending(path: "b.sqlite").path), migrations: database.migrations)
        #expect(try await again.first("SELECT count(*) FROM entries", as: Int.self) == 0)
        await again.shutdown()
    }
}
#endif
