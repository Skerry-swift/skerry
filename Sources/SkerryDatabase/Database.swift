#if Database
import Foundation
import Skerry
import Synchronization

/// One connection of a ``DatabaseDriver``, lent for a query or a transaction.
public protocol DatabaseConnection: Sendable {
    func run(_ sql: String, _ values: [SQLValue]) async throws -> [SQLRow]
    /// Closes the connection instead of lending it again, after a rollback failed.
    func discard() async
}

/// A database engine. SQLite and Postgres are built in; others conform to this.
public protocol DatabaseDriver: Sendable {
    var dialect: SQLDialect { get }
    func withConnection<T: Sendable>(_ body: @Sendable (any DatabaseConnection) async throws -> T) async throws -> T
    func shutdown() async
}

/// A failed query. The message never holds the query's values.
public struct DatabaseError: Error, CustomStringConvertible, Sendable {
    public enum Kind: Sendable {
        /// A value that must be unique is already there.
        case uniqueViolation
        case foreignKeyViolation
        /// `NOT NULL` or `CHECK`.
        case checkViolation
        case unavailable
        case migration
        case other
    }

    public let kind: Kind
    public let message: String

    public init(_ kind: Kind, _ message: String) {
        self.kind = kind
        self.message = message
    }

    public var description: String { "database: " + message }
}

/// A change to the database's tables, run once, in the order listed. Never edit one that has
/// run anywhere; add another.
///
///     static let all = [
///         Migration("0001-subscribers", "CREATE TABLE subscribers (email TEXT PRIMARY KEY, joined_at TEXT NOT NULL)"),
///     ]
public struct Migration: Sendable {
    public let name: String
    let statements: [String]

    /// One SQL statement per argument. They run in one transaction.
    public init(_ name: String, _ statements: String...) {
        self.name = name
        self.statements = statements
    }

    /// FNV-1a, to notice an edited migration; not a security check.
    var checksum: String {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in statements.joined(separator: "\u{0}").utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3 }
        return String(hash, radix: 16)
    }
}

/// A site's database: `context.db` in a page's `load` and in an action.
///
///     site.database = Database(url: env.databaseURL, migrations: Migrations.all)
///
///     let orders = try await context.db.query("SELECT id, total FROM orders WHERE customer = \(id)", as: Order.self)
///
/// It connects on first use. In development migrations then run by themselves; elsewhere run
/// `<site> db migrate` when you deploy, and queries fail until you have.
public final class Database: Sendable {
    private enum Source: Sendable {
        case driver(@Sendable () throws -> any DatabaseDriver)
        /// No URL: a file in development, and a mistake anywhere else.
        case developmentFile
    }

    private struct State {
        var stage = Stage.production
        var driver: (any DatabaseDriver)?
        var ready: Task<Void, any Error>?
        var closed = false
    }

    /// The transaction the current task is in, which its queries join.
    private final class Transaction: Sendable {
        let owner: ObjectIdentifier
        let connection: any DatabaseConnection
        let depth: Int
        let isOpen = Atomic(true)

        init(owner: ObjectIdentifier, connection: any DatabaseConnection, depth: Int) {
            self.owner = owner
            self.connection = connection
            self.depth = depth
        }
    }

    @TaskLocal private static var transaction: Transaction?

    public let migrations: [Migration]
    private let source: Source
    private let migratesAlways: Bool
    let configurationProblem: String?
    private let state = Mutex(State())

    private init(source: Source, migrations: [Migration], migratesAlways: Bool = false, problem: String? = nil) {
        self.source = source
        self.migrations = migrations
        self.migratesAlways = migratesAlways
        self.configurationProblem = problem
    }

    /// `postgres://user:password@host:5432/name`, or `sqlite:path/to/file.sqlite`. Without a
    /// URL, development uses `.skerry/development.sqlite`, and a production server refuses
    /// to start.
    ///
    /// Postgres connections use TLS and check the certificate, except to this machine. On a
    /// private network without TLS, add `?sslmode=disable`.
    public convenience init(url: Secret?, migrations: [Migration] = []) {
        guard let url else {
            self.init(source: .developmentFile, migrations: migrations)
            return
        }
        let text = url.reveal()
        if text.hasPrefix("sqlite:") {
            let path = String(text.dropFirst("sqlite:".count))
            self.init(source: .driver { try SQLiteDriver(path: path) }, migrations: migrations, problem: path.isEmpty ? "\(url.key) names no file after sqlite:" : nil)
            return
        }
        do {
            let settings = try PostgresSettings(url: text)
            self.init(source: .driver { PostgresDriver(settings) }, migrations: migrations)
        } catch {
            let message = "\(url.key) is not a database URL: \(error)"
            self.init(source: .driver { throw DatabaseError(.unavailable, message) }, migrations: migrations, problem: message)
        }
    }

    /// Another engine.
    public convenience init(driver: any DatabaseDriver, migrations: [Migration] = []) {
        self.init(source: .driver { driver }, migrations: migrations)
    }

    /// An empty SQLite database in memory with its migrations run, for a test. Each call makes
    /// a new one.
    public static func temporary(migrations: [Migration] = []) -> Database {
        Database(source: .driver { try SQLiteDriver(path: nil) }, migrations: migrations, migratesAlways: true)
    }

    /// A new Postgres database for a test, on the server `url` names, dropped afterwards. The
    /// URL's user must be allowed to create databases.
    public static func withTemporaryPostgres<T: Sendable>(on url: Secret, migrations: [Migration] = [], _ body: @Sendable (Database) async throws -> T) async throws -> T {
        let settings = try PostgresSettings(url: url.reveal())
        let name = "skerry_test_" + UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        let server = PostgresDriver(settings)
        _ = try await server.withConnection { try await $0.run("CREATE DATABASE \(name)", []) }
        let database = Database(source: .driver { PostgresDriver(settings.with(database: name)) }, migrations: migrations, migratesAlways: true)
        let result: Result<T, any Error>
        do { result = .success(try await body(database)) } catch { result = .failure(error) }
        await database.shutdown()
        _ = try? await server.withConnection { try await $0.run("DROP DATABASE \(name) WITH (FORCE)", []) }
        await server.shutdown()
        return try result.get()
    }

    // MARK: Queries

    /// Runs a statement and returns its rows.
    @discardableResult
    public func query(_ sql: SQL) async throws -> [SQLRow] {
        if let transaction = Self.transaction, transaction.owner == ObjectIdentifier(self) {
            // A task that outlived the transaction would write on someone else's connection.
            guard transaction.isOpen.load(ordering: .acquiring) else { throw DatabaseError(.other, "a query ran after its transaction ended") }
            let (text, values) = try sql.rendered(for: driver().dialect)
            return try await transaction.connection.run(text, values)
        }
        try await ready()
        let driver = try driver()
        let (text, values) = sql.rendered(for: driver.dialect)
        return try await driver.withConnection { try await $0.run(text, values) }
    }

    /// Runs a query and decodes each row; see ``SQLRow/decode(_:)``.
    public func query<T: Decodable>(_ sql: SQL, as type: T.Type) async throws -> [T] {
        try await query(sql).map { try $0.decode(type) }
    }

    /// The first row, or nil when there is none.
    public func first<T: Decodable>(_ sql: SQL, as type: T.Type) async throws -> T? {
        try await query(sql).first?.decode(type)
    }

    /// Runs `body` in a transaction: every query it makes on this database is kept, or, when
    /// it throws, none is. One inside another can fail on its own.
    public func transaction<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
        if let outer = Self.transaction, outer.owner == ObjectIdentifier(self) {
            let inner = Transaction(owner: outer.owner, connection: outer.connection, depth: outer.depth + 1)
            let savepoint = "skerry_\(inner.depth)"
            return try await run(inner, begin: "SAVEPOINT \(savepoint)", commit: "RELEASE SAVEPOINT \(savepoint)", rollback: "ROLLBACK TO SAVEPOINT \(savepoint)", body)
        }
        try await ready()
        return try await outermost(body)
    }

    private func outermost<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
        let driver = try driver()
        return try await driver.withConnection { connection in
            // SQLite takes the write lock at once, since taking it halfway fails when another
            // connection wrote in between.
            try await self.run(
                Transaction(owner: ObjectIdentifier(self), connection: connection, depth: 0),
                begin: driver.dialect == .sqlite ? "BEGIN IMMEDIATE" : "BEGIN", commit: "COMMIT", rollback: "ROLLBACK", body
            )
        }
    }

    private func run<T: Sendable>(_ transaction: Transaction, begin: String, commit: String, rollback: String, _ body: @Sendable () async throws -> T) async throws -> T {
        let connection = transaction.connection
        do {
            _ = try await connection.run(begin, [])
            let result = try await Self.$transaction.withValue(transaction) { try await body() }
            transaction.isOpen.store(false, ordering: .releasing)
            _ = try await connection.run(commit, [])
            return result
        } catch {
            transaction.isOpen.store(false, ordering: .releasing)
            // In a task of its own, so that a cancelled request still rolls back.
            await Task {
                do { _ = try await connection.run(rollback, []) } catch { await connection.discard() }
            }.value
            throw error
        }
    }

    // MARK: Migrations

    /// Runs the migrations that have not run yet and returns their names. Safe to call from
    /// several servers at once: each migration takes a lock.
    @discardableResult
    public func migrate() async throws -> [String] {
        var ran: [String] = []
        let names = migrations.map(\.name)
        guard Set(names).count == names.count else { throw DatabaseError(.migration, "two migrations have the same name") }
        for migration in migrations {
            let isNew = try await outermost {
                if try self.driver().dialect == .postgres { try await self.query("SELECT pg_advisory_xact_lock(7236359173)") }
                try await self.query("CREATE TABLE IF NOT EXISTS skerry_migrations (name TEXT PRIMARY KEY, checksum TEXT NOT NULL, applied_at TEXT NOT NULL)")
                if let checksum = try await self.first("SELECT checksum FROM skerry_migrations WHERE name = \(migration.name)", as: String.self) {
                    try Self.check(migration, against: checksum)
                    return false
                }
                for statement in migration.statements { try await self.query("\(unsafe: statement)") }
                try await self.query("INSERT INTO skerry_migrations (name, checksum, applied_at) VALUES (\(migration.name), \(migration.checksum), \(SQLDate.text(Date())))")
                return true
            }
            if isNew { ran.append(migration.name) }
        }
        return ran
    }

    /// Migrations that have not run. Throws when one that ran was edited since.
    public func pendingMigrations() async throws -> [String] {
        guard !migrations.isEmpty else { return [] }
        let driver = try driver()
        let table: SQL = driver.dialect == .sqlite
            ? "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'skerry_migrations'"
            : "SELECT to_regclass('skerry_migrations')::text WHERE to_regclass('skerry_migrations') IS NOT NULL"
        let applied = try await driver.withConnection { connection in
            guard !(try await connection.run(table.rendered(for: driver.dialect).text, [])).isEmpty else { return [SQLRow]() }
            return try await connection.run("SELECT name, checksum FROM skerry_migrations", [])
        }
        let checksums = try Dictionary(applied.map { (try $0.decode(String.self), $0["checksum"]) }, uniquingKeysWith: { $1 })
        return try migrations.filter { migration in
            guard case .text(let checksum)?? = checksums[migration.name] else { return true }
            try Self.check(migration, against: checksum)
            return false
        }.map(\.name)
    }

    private static func check(_ migration: Migration, against checksum: String) throws {
        guard migration.checksum == checksum else {
            throw DatabaseError(.migration, "the migration \(migration.name) was edited after it ran here; restore it and add a new one")
        }
    }

    // MARK: Lifecycle

    func use(stage: Stage) -> Database {
        state.withLock { if $0.ready == nil { $0.stage = stage } }
        return self
    }

    private func driver() throws -> any DatabaseDriver {
        try state.withLock { state in
            if let driver = state.driver { return driver }
            guard !state.closed else { throw DatabaseError(.unavailable, "it was shut down") }
            let driver: any DatabaseDriver
            switch source {
            case .driver(let make): driver = try make()
            case .developmentFile:
                guard state.stage == .development else { throw DatabaseError(.unavailable, "no database URL is set") }
                driver = try SQLiteDriver(path: ".skerry/development.sqlite")
            }
            state.driver = driver
            return driver
        }
    }

    /// Migrates in development, and elsewhere refuses to query a database that is behind.
    private func ready() async throws {
        let task = state.withLock { state in
            if let task = state.ready { return task }
            let migrates = migratesAlways || state.stage == .development
            let task = Task {
                if migrates {
                    try await self.migrate()
                } else {
                    let pending = try await self.pendingMigrations()
                    guard pending.isEmpty else { throw DatabaseError(.migration, "these migrations have not run: \(pending.joined(separator: ", ")); run `db migrate` with the site's executable") }
                }
            }
            state.ready = task
            return task
        }
        do {
            try await task.value
        } catch {
            // The next query tries again, so a server recovers without a restart.
            state.withLock { if $0.ready == task { $0.ready = nil } }
            throw error
        }
    }

    /// Closes every connection. The site's command does this when it ends.
    public func shutdown() async {
        let driver = state.withLock { state in
            state.closed = true
            defer { state.driver = nil }
            return state.driver
        }
        await driver?.shutdown()
    }

    var needsURL: Bool { if case .developmentFile = source { true } else { false } }
}

struct DatabaseExtension: SiteExtension {
    let database: Database

    func problems(stage: Stage, serving: Bool) -> [String] {
        if let problem = database.configurationProblem { return ["site.database: " + problem] }
        return serving && stage != .development && database.needsURL ? ["site.database has no URL; only development falls back to a local file"] : []
    }

    func run(command arguments: [String], stage: Stage) async throws -> Bool {
        guard arguments.first == "db" else { return false }
        // The stage only decides which file a site without a URL uses.
        let database = database.use(stage: stage)
        switch arguments.dropFirst().first {
        case "migrate":
            let ran = try await database.migrate()
            print(ran.isEmpty ? "skerry: the database is up to date" : "skerry: ran " + ran.joined(separator: ", "))
        case "status":
            let pending = try await database.pendingMigrations()
            print(pending.isEmpty ? "skerry: the database is up to date" : "skerry: not run yet: " + pending.joined(separator: ", "))
        default:
            throw DatabaseError(.other, "usage: db migrate | db status")
        }
        return true
    }

    func shutdown() async { await database.shutdown() }
}

extension Site {
    /// The site's database, `context.db` in pages and actions.
    public var database: Database? {
        get { siteExtension(DatabaseExtension.self)?.database }
        set {
            if let newValue { setSiteExtension(DatabaseExtension(database: newValue)) } else { extensions.removeAll { $0 is DatabaseExtension } }
        }
    }
}

extension SiteContext {
    /// The site's database. Set `site.database` first; using it without one stops the program,
    /// since every request would fail.
    public var db: Database {
        guard let database = siteExtension(DatabaseExtension.self)?.database else {
            preconditionFailure("context.db needs site.database")
        }
        return database.use(stage: stage)
    }
}
#else
@available(*, unavailable, message: "Turn on Skerry's Database trait in Package.swift: .package(url: \"https://github.com/Skerry-swift/skerry.git\", …, traits: [\"Database\"])")
public enum Database {}
#endif
