#if Database
import Foundation
import NIOCore
import Skerry
@testable import SkerryDatabase
import Testing

let migrations = [
    Migration(
        "0001-people",
        "CREATE TABLE people (id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, joined_at TIMESTAMP WITH TIME ZONE NOT NULL, score DOUBLE PRECISION, is_admin BOOLEAN NOT NULL, tags TEXT)",
        "CREATE TABLE notes (person INTEGER NOT NULL REFERENCES people (id), body TEXT NOT NULL)"
    ),
    Migration("0002-index", "CREATE INDEX notes_person ON notes (person)"),
]

enum Plan: String, Codable { case free, paid }

struct Human: Codable, Equatable {
    var id: Int
    var email: String
    var joinedAt: Date
    var score: Double?
    var isAdmin: Bool
    var tags: [String]
}

/// Every test runs on SQLite, and on Postgres where `SKERRY_TEST_POSTGRES` names a server.
enum Engine: String, CaseIterable {
    case sqlite, postgres

    /// Two threads for SQLite, as on a small server, where a writer that blocks one while it
    /// waits can keep the lock's holder from ever finishing.
    static let fewThreads: Void = { NIOSingletons.blockingPoolThreadCountSuggestion = 2 }()

    static let server = ProcessInfo.processInfo.environment["SKERRY_TEST_POSTGRES"]
    static var available: [Engine] { fewThreads; return server == nil ? [.sqlite] : [.sqlite, .postgres] }

    func run(_ migrations: [Migration] = migrations, _ body: @Sendable (Database) async throws -> Void) async throws {
        switch self {
        case .sqlite:
            let database = Database.temporary(migrations: migrations)
            try await body(database)
            await database.shutdown()
        case .postgres:
            try await Database.withTemporaryPostgres(on: secret("SKERRY_TEST_POSTGRES", Self.server!), migrations: migrations, body)
        }
    }
}

/// Secrets only come from the environment.
func secret(_ name: String, _ value: String) -> Secret {
    struct One: EnvConfig {
        let secret: Secret
        @TaskLocal static var name = ""
        init(from env: EnvReader) throws { secret = try env.secret(Self.name) }
    }
    return One.$name.withValue(name) { try! Env.load(One.self, from: [name: value]).secret }
}

func scratchFolder() -> URL { FileManager.default.temporaryDirectory.appending(path: "skerry-database-\(UUID().uuidString)") }

@Suite("Database")
struct DatabaseTests {
    struct Oops: Error {}

    static func add(_ id: Int, _ email: String, to db: Database, at date: Date = Date(timeIntervalSince1970: 1_800_000_000.25)) async throws {
        try await db.query("INSERT INTO people (id, email, joined_at, score, is_admin, tags) VALUES (\(id), \(email), \(date), \(nil as Double?), \(true), \(#"["a","b"]"#))")
    }

    @Test(arguments: Engine.available) func rowsRoundTripThroughACodableType(engine: Engine) async throws {
        try await engine.run { db in
            try await Self.add(1, "ada@example.com", to: db)
            let human = try await db.first("SELECT * FROM people WHERE id = \(1)", as: Human.self)
            #expect(human == Human(id: 1, email: "ada@example.com", joinedAt: Date(timeIntervalSince1970: 1_800_000_000.25), score: nil, isAdmin: true, tags: ["a", "b"]))
            #expect(try await db.first("SELECT count(*) FROM people", as: Int.self) == 1)
            #expect(try await db.first("SELECT * FROM people WHERE id = \(9)", as: Human.self) == nil)
            #expect(try await db.query("SELECT id FROM people WHERE id IN (\(list: [1, 2]))", as: Int.self) == [1])
            #expect(try await db.query("SELECT id FROM people WHERE id IN (\(list: [Int]()))", as: Int.self) == [])
        }
    }

    @Test(arguments: Engine.available) func interpolatedValuesNeverBecomeSQL(engine: Engine) async throws {
        try await engine.run { db in
            let hostile = "x'); DROP TABLE people; --"
            try await Self.add(1, hostile, to: db)
            #expect(try await db.query("SELECT email FROM people WHERE email = \(hostile)", as: String.self) == [hostile])
            #expect(try await db.query("SELECT email FROM people WHERE email = \("' OR '1'='1")", as: String.self) == [])
        }
    }

    @Test(arguments: Engine.available) func violationsHaveAKindAndNoValues(engine: Engine) async throws {
        try await engine.run { db in
            try await Self.add(1, "secret@example.com", to: db)
            func kind(_ body: () async throws -> Void) async -> DatabaseError.Kind? {
                do { try await body(); return nil } catch let error as DatabaseError {
                    #expect(!"\(error)".contains("secret@example.com"))
                    return error.kind
                } catch { return nil }
            }
            #expect(await kind { try await Self.add(2, "secret@example.com", to: db) } == .uniqueViolation)
            #expect(await kind { try await db.query("INSERT INTO notes (person, body) VALUES (\(99), \("secret@example.com"))") } == .foreignKeyViolation)
            #expect(await kind { try await db.query("INSERT INTO notes (person, body) VALUES (\(1), \(nil as String?))") } == .checkViolation)
            #expect(await kind { try await db.query("SELECT nope FROM people") } == .other)
        }
    }

    @Test(arguments: Engine.available) func transactionsKeepAllOrNothing(engine: Engine) async throws {
        try await engine.run { db in
            await #expect(throws: Oops.self) {
                try await db.transaction {
                    try await Self.add(1, "a@example.com", to: db)
                    #expect(try await db.first("SELECT count(*) FROM people", as: Int.self) == 1)
                    throw Oops()
                }
            }
            #expect(try await db.first("SELECT count(*) FROM people", as: Int.self) == 0)
            // An inner one fails on its own.
            try await db.transaction {
                try await Self.add(1, "a@example.com", to: db)
                try? await db.transaction {
                    try await Self.add(2, "b@example.com", to: db)
                    throw Oops()
                }
                try? await db.transaction { try await Self.add(3, "a@example.com", to: db) }
                try await Self.add(4, "d@example.com", to: db)
            }
            #expect(try await db.query("SELECT id FROM people ORDER BY id", as: Int.self) == [1, 4])
        }
    }

    @Test(arguments: Engine.available) func aCancelledTransactionRollsBack(engine: Engine) async throws {
        try await engine.run { db in
            let task = Task {
                try await db.transaction {
                    try await Self.add(1, "a@example.com", to: db)
                    try await Task.sleep(for: .seconds(30))
                }
            }
            try await Task.sleep(for: .milliseconds(300))
            task.cancel()
            await #expect(throws: (any Error).self) { try await task.value }
            #expect(try await db.first("SELECT count(*) FROM people", as: Int.self) == 0)
            try await Self.add(1, "a@example.com", to: db)
        }
    }

    @Test(arguments: Engine.available) func aQueryCannotOutliveItsTransaction(engine: Engine) async throws {
        try await engine.run { db in
            let late = try await db.transaction {
                Task {
                    try await Task.sleep(for: .milliseconds(100))
                    try await Self.add(1, "late@example.com", to: db)
                }
            }
            await #expect(throws: DatabaseError.self) { try await late.value }
        }
    }

    @Test(arguments: Engine.available) func migrationsRunOnceAndNoticeEdits(engine: Engine) async throws {
        try await engine.run([]) { db in
            let r1 = try await db.migrate()
            #expect(r1 == [])
        }
        try await engine.run { db in
            let r2 = try await db.pendingMigrations()
            #expect(r2 == ["0001-people", "0002-index"])
            let r3 = try await db.migrate()
            #expect(r3 == ["0001-people", "0002-index"])
            let r4 = try await db.migrate()
            #expect(r4 == [])
            let r5 = try await db.pendingMigrations()
            #expect(r5 == [])
        }
        // A failed migration leaves nothing behind.
        try await engine.run([Migration("bad", "CREATE TABLE half (id INTEGER)", "CREATE TABLE half (id INTEGER)")]) { db in
            await #expect(throws: DatabaseError.self) { try await db.migrate() }
            let r6 = try await db.pendingMigrations()
            #expect(r6 == ["bad"])
        }
    }

    @Test(.enabled(if: Engine.server != nil)) func postgresTypes() async throws {
        struct Types: Codable, Equatable {
            var small: Int, medium: Int, big: Int64, real: Double, exact: Decimal, id: UUID, day: Date, moment: Date
            var bytes: Data, name: String, doc: [String: Int], binaryDoc: [String: Int], flag: Bool, none: String?
        }
        try await Engine.postgres.run([]) { db in
            let id = UUID(), bytes = Data([0, 1, 255])
            let row = try await db.first("""
                SELECT 1::int2 AS small, 2::int4 AS medium, \(Int64.max) AS big, 1.5::float4 AS real, 12.30::numeric AS exact, \(id) AS id,
                  DATE '2026-12-22' AS day, TIMESTAMP '2026-12-22 10:00:00' AS moment, \(bytes) AS bytes, 'x'::varchar AS name,
                  '{"a":1}'::json AS doc, '{"b":2}'::jsonb AS binary_doc, true AS flag, NULL::text AS none
                """, as: Types.self)
            #expect(row == Types(
                small: 1, medium: 2, big: .max, real: 1.5, exact: Decimal(string: "12.3")!, id: id, day: SQLDate.parse("2026-12-22")!, moment: SQLDate.parse("2026-12-22T10:00:00Z")!,
                bytes: bytes, name: "x", doc: ["a": 1], binaryDoc: ["b": 2], flag: true, none: nil
            ))
            await #expect { try await db.query("SELECT '1 day'::interval AS wait") } throws: { "\($0)".contains("wait::text") }
            // Values go through the types of the columns they meet.
            try await db.query("CREATE TABLE things (id UUID, n INT2, doc JSONB, at TIMESTAMPTZ)")
            try await db.query("INSERT INTO things VALUES (\(id), \(7), \(#"{"a":1}"#)::jsonb, \(Date()))")
            let found = try await db.query("SELECT n FROM things WHERE id = \(id) AND n = \(7) AND at <= \(Date().addingTimeInterval(60))", as: Int.self)
            #expect(found == [7])
        }
    }

    @Test func concurrentWritersToAFileAllSucceed() async throws {
        Engine.fewThreads
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = secret("DATABASE_URL", "sqlite:" + folder.appending(path: "site.sqlite").path)
        // Two databases on one file, as two servers would have, migrating at once.
        let databases = [Database(url: url, migrations: migrations), Database(url: url, migrations: migrations)]
        try await withThrowingTaskGroup(of: Void.self) { group in
            for database in databases { group.addTask { try await database.migrate() } }
            try await group.waitForAll()
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for n in 0..<60 {
                group.addTask {
                    try await databases[n % 2].transaction {
                        _ = try await databases[n % 2].first("SELECT count(*) FROM people", as: Int.self)
                        try await Self.add(n, "\(n)@example.com", to: databases[n % 2])
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(try await databases[0].first("SELECT count(*) FROM people", as: Int.self) == 60)
        for database in databases { await database.shutdown() }
        await #expect(throws: DatabaseError.self) { try await databases[0].query("SELECT 1") }
    }

    @Test func outsideDevelopmentPendingMigrationsStopQueries() async throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = Database(url: secret("DATABASE_URL", "sqlite:" + folder.appending(path: "a.sqlite").path), migrations: migrations)
        await #expect { try await database.query("SELECT 1") } throws: { "\($0)".contains("0001-people, 0002-index; run `db migrate`") }
        try await database.migrate()
        #expect(try await database.query("SELECT 1 AS one").first?["one"] == SQLValue.int(1))
        await database.shutdown()
        // The same file with an edited migration.
        let edited = Database(url: secret("DATABASE_URL", "sqlite:" + folder.appending(path: "a.sqlite").path), migrations: [Migration("0001-people", "CREATE TABLE people (id INTEGER)")])
        await #expect { try await edited.query("SELECT 1") } throws: { "\($0)".contains("was edited after it ran") }
        await edited.shutdown()
    }

    @Test func severalStatementsInOneStringAreRefused() async throws {
        for sql in ["SELECT 1; DELETE FROM people", "SELECT ';' ; x", "SELECT 1; -- c\n SELECT 2"] { #expect(StatementCheck.holdsSeveral(sql), "\(sql)") }
        for sql in ["SELECT 1;", "SELECT ';'", "SELECT 1; -- done; really\n", "SELECT 'it''s; fine'", "/* a; b */ SELECT 1", "CREATE TRIGGER t AFTER INSERT ON a BEGIN DELETE FROM b; DELETE FROM c; END"] {
            #expect(!StatementCheck.holdsSeveral(sql), "\(sql)")
        }
    }

    @Test func columnNamesAndTypes() throws {
        struct Wide: Codable, Equatable { var siteURL: URL; var htmlBody: String; var plan: Plan; var amount: Decimal; var ref: UUID; var small: UInt8 }
        let id = UUID()
        let row = SQLRow(columns: ["site_url", "html_body", "plan", "amount", "ref", "small"], values: [.text("https://a.example"), .text("x"), .text("paid"), .text("12.30"), .text(id.uuidString), .int(200)])
        #expect(try row.decode(Wide.self) == Wide(siteURL: URL(string: "https://a.example")!, htmlBody: "x", plan: .paid, amount: Decimal(string: "12.3")!, ref: id, small: 200))
        #expect(throws: DecodingError.self) { try SQLRow(columns: ["small"], values: [.int(300)]).decode(UInt8.self) }
        #expect(throws: DecodingError.self) { try SQLRow(columns: ["id"], values: [.int(1)]).decode(Human.self) }
        #expect(SQLDate.parse("2026-12-22 10:00:00") == SQLDate.parse("2026-12-22T10:00:00Z"))
        #expect(SQLDate.parse("2026-12-22") != nil)
    }

    @Test func databaseURLs() throws {
        let settings = try PostgresSettings(url: "postgres://ada:p%40ss@db.example:6432/site")
        #expect(settings.password == "p@ss" && settings.port == 6432 && settings.database == "site" && settings.usesTLS)
        #expect(try !PostgresSettings(url: "postgres://ada@localhost/site").usesTLS)
        #expect(try !PostgresSettings(url: "postgresql://ada:x@db/site?sslmode=disable").usesTLS)
        for bad in ["mysql://a@b/c", "postgres://", "postgres://host/db", "postgres://hunter2:hunter2@h/db?sslmode=prefer"] {
            #expect { try PostgresSettings(url: bad) } throws: { !"\($0)".contains("hunter2") }
        }
        let missing = DatabaseExtension(database: Database(url: nil))
        #expect(missing.problems(stage: .production, serving: true).count == 1)
        #expect(missing.problems(stage: .production, serving: false).isEmpty && missing.problems(stage: .development, serving: true).isEmpty)
        #expect(DatabaseExtension(database: Database(url: secret("DATABASE_URL", "nope"))).problems(stage: .development, serving: false)[0].contains("DATABASE_URL"))
    }
}
#endif
