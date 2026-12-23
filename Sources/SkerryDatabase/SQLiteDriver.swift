#if Database
import Foundation
internal import NIOCore
internal import SQLiteNIO
import Synchronization

/// SQLite through SQLiteNIO, which brings its own copy of the library. A file gets a few
/// connections and a write-ahead log, so reads go on during a write; memory gets one.
final class SQLiteDriver: DatabaseDriver {
    let dialect = SQLDialect.sqlite
    private let pool: SQLitePool

    /// Nil for a database in memory.
    init(path: String?) throws {
        if let path {
            let url = URL(fileURLWithPath: path)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            } catch {
                throw DatabaseError(.unavailable, "cannot create the folder of \(url.path)")
            }
            pool = SQLitePool(storage: .file(path: url.path), limit: 4)
        } else {
            pool = SQLitePool(storage: .memory, limit: 1)
        }
    }

    func withConnection<T: Sendable>(_ body: @Sendable (any DatabaseConnection) async throws -> T) async throws -> T {
        let connection = try await pool.lend()
        do {
            let result = try await body(connection)
            await pool.takeBack(connection)
            return result
        } catch {
            await pool.takeBack(connection)
            throw error
        }
    }

    func shutdown() async { await pool.shutdown() }
}

private final class SQLiteLoan: DatabaseConnection {
    let connection: SQLiteConnection
    let isDiscarded = Atomic(false)

    private let isClosed = Atomic(false)

    init(_ connection: SQLiteConnection) { self.connection = connection }

    /// SQLiteNIO stops the program when a connection goes away open, which a database dropped
    /// without `shutdown()` or a failed setup would do.
    deinit {
        guard !isClosed.load(ordering: .acquiring) else { return }
        let connection = connection
        Task { try? await connection.close() }
    }

    func close() async {
        guard !isClosed.exchange(true, ordering: .acquiringAndReleasing) else { return }
        try? await connection.close()
    }

    func run(_ sql: String, _ values: [SQLValue]) async throws -> [SQLRow] {
        guard !StatementCheck.holdsSeveral(sql) else {
            // SQLite would run the first and ignore the rest.
            throw DatabaseError(.other, "one string holds several statements; run them one at a time")
        }
        // Another connection's write is waited for here, not with SQLite's `busy_timeout`,
        // which blocks a thread: on a small server the waiting writers would take every
        // thread, and the one with the lock could not finish. A busy statement did nothing,
        // so running it again is safe.
        let deadline = ContinuousClock.now + .seconds(10)
        while true {
            do {
                return try await attempt(sql, values)
            } catch let error as Busy {
                guard ContinuousClock.now < deadline else { throw DatabaseError(.unavailable, error.message) }
                try await Task.sleep(for: .milliseconds(Int.random(in: 2...20)))
            }
        }
    }

    private struct Busy: Error { let message: String }

    private func attempt(_ sql: String, _ values: [SQLValue]) async throws -> [SQLRow] {
        let rows = Mutex<[SQLRow]>([])
        do {
            try await connection.query(sql, values.map(Self.bind)) { row in
                let columns = row.columns
                let decoded = SQLRow(columns: columns.map(\.name), values: columns.map { Self.value($0.data) })
                rows.withLock { $0.append(decoded) }
            }
        } catch let error as SQLiteError {
            switch error.reason {
            case .busy, .busyInRecovery, .busyTimeout: throw Busy(message: error.message)
            default: break
            }
            let kind: DatabaseError.Kind = switch error.reason {
            case .constraintUniqueFailed, .constraintPrimaryKeyFailed: .uniqueViolation
            case .constraintForeignKeyFailed: .foreignKeyViolation
            case .constraintNotNullFailed, .constraintCheckFailed: .checkViolation
            default: .other
            }
            throw DatabaseError(kind, error.message)
        }
        return rows.withLock { $0 }
    }

    func discard() async { isDiscarded.store(true, ordering: .releasing) }

    private static func bind(_ value: SQLValue) -> SQLiteData {
        switch value {
        case .null: .null
        case .bool(let v): .integer(v ? 1 : 0)
        case .int(let v): .integer(SQLiteInt64(v))
        case .double(let v): .float(v)
        case .text(let v): .text(v)
        case .blob(let v): .blob(ByteBuffer(bytes: v))
        case .date(let v): .text(SQLDate.text(v))
        case .uuid(let v): .text(v.uuidString.lowercased())
        }
    }

    private static func value(_ data: SQLiteData) -> SQLValue {
        switch data {
        case .integer(let v): .int(Int64(v))
        case .float(let v): .double(v)
        case .text(let v): .text(v)
        case .blob(let v): .blob(Data(v.readableBytesView))
        case .null: .null
        }
    }
}

private actor SQLitePool {
    private let storage: SQLiteConnection.Storage
    private let limit: Int
    private var idle: [SQLiteLoan] = []
    private var open = 0
    private var waiting: [CheckedContinuation<SQLiteLoan, any Error>] = []
    private var isClosed = false

    init(storage: SQLiteConnection.Storage, limit: Int) {
        self.storage = storage
        self.limit = limit
    }

    func lend() async throws -> SQLiteLoan {
        guard !isClosed else { throw DatabaseError(.unavailable, "it was shut down") }
        if let loan = idle.popLast() { return loan }
        guard open < limit else { return try await withCheckedThrowingContinuation { waiting.append($0) } }
        open += 1
        do {
            return try await connect()
        } catch {
            open -= 1
            // Whoever waits for this connection would wait forever.
            if open == 0 { waiting.forEach { $0.resume(throwing: error) }; waiting = [] }
            throw error
        }
    }

    func takeBack(_ loan: SQLiteLoan) async {
        if loan.isDiscarded.load(ordering: .acquiring) || isClosed {
            await loan.close()
            open -= 1
            guard !isClosed, !waiting.isEmpty else { return }
            let next = waiting.removeFirst()
            open += 1
            do { next.resume(returning: try await connect()) } catch { open -= 1; next.resume(throwing: error) }
        } else if waiting.isEmpty {
            idle.append(loan)
        } else {
            waiting.removeFirst().resume(returning: loan)
        }
    }

    private func connect() async throws -> SQLiteLoan {
        do {
            let loan = SQLiteLoan(try await SQLiteConnection.open(storage: storage))
            // SQLiteNIO retries a busy statement for ever on its thread; this turns that off, and
            // `run` waits instead.
            _ = try await loan.run("PRAGMA busy_timeout = 0", [])
            if storage != .memory { _ = try await loan.run("PRAGMA journal_mode = WAL", []) }
            _ = try await loan.run("PRAGMA foreign_keys = ON", [])
            return loan
        } catch let error as SQLiteError {
            throw DatabaseError(.unavailable, "cannot open the SQLite file: \(error.message)")
        }
    }

    func shutdown() async {
        isClosed = true
        waiting.forEach { $0.resume(throwing: DatabaseError(.unavailable, "it was shut down")) }
        waiting = []
        let loans = idle
        idle = []
        open -= loans.count
        for loan in loans { await loan.close() }
    }
}

enum StatementCheck {
    /// Whether text follows a `;` that ends a statement, outside quotes and comments. A
    /// trigger's body is one statement with semicolons in it.
    static func holdsSeveral(_ sql: String) -> Bool {
        guard sql.utf8.contains(UInt8(ascii: ";")) else { return false }
        if sql.range(of: #"^\s*CREATE\s+(TEMP\s+|TEMPORARY\s+)?TRIGGER\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return false }
        let bytes = Array(sql.utf8)
        var index = 0, ended = false
        func skip(to end: [UInt8]) {
            while index < bytes.count, !bytes[index...].starts(with: end) { index += 1 }
            index += end.count
        }
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            switch byte {
            case UInt8(ascii: "-") where index < bytes.count && bytes[index] == UInt8(ascii: "-"): skip(to: [10])
            case UInt8(ascii: "/") where index < bytes.count && bytes[index] == UInt8(ascii: "*"): index += 1; skip(to: Array("*/".utf8))
            case 9, 10, 13, 32: break
            case UInt8(ascii: ";"): ended = true
            default:
                if ended { return true }
                if byte == UInt8(ascii: "'") || byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "`") { skip(to: [byte]) }
                if byte == UInt8(ascii: "[") { skip(to: [UInt8(ascii: "]")]) }
            }
        }
        return false
    }
}
#endif
