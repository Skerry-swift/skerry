#if Database
import Foundation
internal import Logging
internal import NIOSSL
internal import PostgresNIO
import Synchronization

/// Where a Postgres server is, from its URL.
struct PostgresSettings: Sendable, Equatable {
    var host: String
    var port: Int
    var user: String
    var password: String?
    var database: String
    var usesTLS: Bool

    struct Invalid: Error, CustomStringConvertible { let description: String }

    /// Errors say what is wrong and never repeat the URL, which holds a password.
    init(url: String) throws {
        guard let parts = URLComponents(string: url), let scheme = parts.scheme, scheme == "postgres" || scheme == "postgresql" else {
            throw Invalid(description: "it should look like postgres://user:password@host:5432/name or sqlite:path")
        }
        guard let host = parts.host, !host.isEmpty else { throw Invalid(description: "it names no host") }
        guard let user = parts.user, !user.isEmpty else { throw Invalid(description: "it names no user") }
        self.host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        port = parts.port ?? 5432
        self.user = user
        password = parts.password
        let name = String(parts.path.dropFirst())
        database = name.isEmpty ? user : name
        let isLocal = ["localhost", "127.0.0.1", "::1"].contains(self.host)
        switch parts.queryItems?.first(where: { $0.name == "sslmode" })?.value {
        case nil: usesTLS = !isLocal
        case "disable": usesTLS = false
        case "require", "verify-ca", "verify-full": usesTLS = true
        default: throw Invalid(description: "sslmode is disable or require; a connection that may silently drop TLS is not offered")
        }
    }

    func with(database: String) -> Self {
        var copy = self
        copy.database = database
        return copy
    }
}

/// Postgres through PostgresNIO's connection pool.
final class PostgresDriver: DatabaseDriver {
    let dialect = SQLDialect.postgres
    private let client: PostgresClient
    private let pool: Task<Void, Never>
    /// How long a query waits for a connection.
    private static let patience = Duration.seconds(10)

    init(_ settings: PostgresSettings) {
        let client = PostgresClient(configuration: .init(
            host: settings.host, port: settings.port, username: settings.user, password: settings.password, database: settings.database,
            tls: settings.usesTLS ? .require(.makeClientConfiguration()) : .disable
        ))
        self.client = client
        pool = Task { await client.run() }
    }

    private struct Box<T: Sendable>: Sendable { let value: T }

    func withConnection<T: Sendable>(_ body: @Sendable (any DatabaseConnection) async throws -> T) async throws -> T {
        // The pool keeps trying to connect for as long as anyone waits.
        try await withoutActuallyEscaping(body) { body in
            let hasStarted = Atomic(false)
            return try await withThrowingTaskGroup(of: Box<T>?.self) { group in
                group.addTask {
                    try await self.client.withConnection { connection in
                        hasStarted.store(true, ordering: .releasing)
                        return Box(value: try await body(PostgresLoan(connection: connection)))
                    }
                }
                group.addTask {
                    try? await Task.sleep(for: Self.patience)
                    guard !Task.isCancelled, !hasStarted.load(ordering: .acquiring) else { return nil }
                    throw DatabaseError(.unavailable, "no connection to Postgres within \(Self.patience); if the server has no TLS, add ?sslmode=disable to its URL")
                }
                defer { group.cancelAll() }
                while let result = try await group.next() {
                    if let result { return result.value }
                }
                throw CancellationError()
            }
        }
    }

    func shutdown() async {
        pool.cancel()
        await pool.value
    }
}

private struct PostgresLoan: DatabaseConnection {
    let connection: PostgresConnection
    private static let logger = Logger(label: "skerry.database") { _ in SwiftLogNoOpLogHandler() }

    func run(_ sql: String, _ values: [SQLValue]) async throws -> [SQLRow] {
        var bindings = PostgresBindings(capacity: values.count)
        for value in values {
            switch value {
            case .null: bindings.appendNull()
            case .bool(let v): bindings.append(v)
            case .int(let v): bindings.append(v)
            case .double(let v): bindings.append(v)
            case .text(let v): bindings.append(v)
            case .blob(let v): try bindings.append(v)
            case .date(let v): bindings.append(v)
            case .uuid(let v): bindings.append(v)
            }
        }
        do {
            var rows: [SQLRow] = []
            for try await row in try await connection.query(PostgresQuery(unsafeSQL: sql, binds: bindings), logger: Self.logger) {
                var columns: [String] = [], decoded: [SQLValue] = []
                for cell in row {
                    columns.append(cell.columnName)
                    decoded.append(try Self.value(cell))
                }
                rows.append(SQLRow(columns: columns, values: decoded))
            }
            return rows
        } catch let error as PSQLError {
            let kind: DatabaseError.Kind = switch error.serverInfo?[.sqlState] {
            case "23505": .uniqueViolation
            case "23503": .foreignKeyViolation
            case "23502", "23514": .checkViolation
            default: .other
            }
            // The server's `detail` repeats values, so it is left out.
            throw DatabaseError(kind, error.serverInfo?[.message] ?? "\(error.code)")
        }
    }

    func discard() async { try? await connection.close() }

    private static func value(_ cell: PostgresCell) throws -> SQLValue {
        guard cell.bytes != nil else { return .null }
        switch cell.dataType {
        case .void: return .null  // a function that returns nothing
        case .bool: return .bool(try cell.decode(Bool.self))
        case .int2: return .int(Int64(try cell.decode(Int16.self)))
        case .int4: return .int(Int64(try cell.decode(Int32.self)))
        case .int8: return .int(try cell.decode(Int64.self))
        case .float4: return .double(Double(try cell.decode(Float.self)))
        case .float8: return .double(try cell.decode(Double.self))
        case .numeric: return .text("\(try cell.decode(Decimal.self))")
        case .uuid: return .uuid(try cell.decode(UUID.self))
        case .timestamp, .timestamptz, .date: return .date(try cell.decode(Date.self))
        case .bytea: return .blob(try cell.decode(Data.self))
        case .json: return .text(String(buffer: cell.bytes!))
        case .jsonb: return .text(String(String(buffer: cell.bytes!).dropFirst()))  // a version byte comes first
        case .text, .varchar, .bpchar, .name: return .text(try cell.decode(String.self))
        default:
            throw DatabaseError(.other, "the column \(cell.columnName) has the Postgres type \(cell.dataType), which is not supported; cast it in the query, as in \(cell.columnName)::text")
        }
    }
}
#endif
