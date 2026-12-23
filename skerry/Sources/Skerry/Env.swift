import Foundation
import Synchronization

/// Typed configuration read once at startup. A site declares what it needs:
///
///     struct AppEnv: EnvConfig {
///         let stage: Stage
///         let siteURL: String
///         let analyticsSecret: Secret?
///
///         init(from env: EnvReader) throws {
///             stage = try env.stage()
///             siteURL = try env.string("SITE_URL", default: "https://example.com")
///             analyticsSecret = try env.optionalSecret("GA4_API_SECRET")
///         }
///     }
///
///     let env = Env.loadOrExit(AppEnv.self)
///
/// Every missing or malformed value is reported together, and the process stops before it
/// serves or builds anything.
public protocol EnvConfig: Sendable {
    init(from env: EnvReader) throws
}

public enum Env {
    /// Reads `Config` from `variables` (the process environment by default).
    public static func load<Config: EnvConfig>(_ type: Config.Type, from variables: [String: String] = ProcessInfo.processInfo.environment) throws -> Config {
        let reader = EnvReader(variables: variables)
        let config: Config
        do {
            config = try Config(from: reader)
        } catch let error as EnvError {
            throw EnvError(problems: reader.problems + error.problems)
        }
        if !reader.problems.isEmpty { throw EnvError(problems: reader.problems) }
        return config
    }

    /// `load`, but prints every problem and exits with status 78 (`EX_CONFIG`) on failure.
    public static func loadOrExit<Config: EnvConfig>(_ type: Config.Type, from variables: [String: String] = ProcessInfo.processInfo.environment) -> Config {
        do {
            return try load(type, from: variables)
        } catch {
            FileHandle.standardError.write(Data("skerry: \(error)\n".utf8))
            exit(78)
        }
    }
}

/// Every configuration problem found, not just the first.
public struct EnvError: Error, CustomStringConvertible, Equatable {
    public let problems: [String]

    public var description: String {
        "configuration is invalid:\n" + problems.map { "  - " + $0 }.joined(separator: "\n")
    }
}

/// Reads typed values. A missing required value or an unparsable one is recorded and a
/// placeholder returned, so one pass finds every problem; `Env.load` then throws.
public final class EnvReader: Sendable {
    let variables: [String: String]
    private let recorded = Mutex<[String]>([])

    init(variables: [String: String]) {
        self.variables = variables
    }

    var problems: [String] { recorded.withLock { $0 } }

    private func problem(_ message: String) {
        recorded.withLock { $0.append(message) }
    }

    private func raw(_ key: String) -> String? {
        guard let value = variables[key]?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        return value
    }

    public func string(_ key: String) throws -> String {
        guard let value = raw(key) else { problem("\(key) is required but not set"); return "" }
        return value
    }

    public func string(_ key: String, default fallback: String) throws -> String {
        raw(key) ?? fallback
    }

    public func optionalString(_ key: String) throws -> String? {
        raw(key)
    }

    public func int(_ key: String) throws -> Int {
        guard let value = raw(key) else { problem("\(key) is required but not set"); return 0 }
        guard let number = Int(value) else { problem("\(key) must be an integer, got \"\(value)\""); return 0 }
        return number
    }

    public func int(_ key: String, default fallback: Int) throws -> Int {
        guard let value = raw(key) else { return fallback }
        guard let number = Int(value) else { problem("\(key) must be an integer, got \"\(value)\""); return fallback }
        return number
    }

    public func bool(_ key: String, default fallback: Bool) throws -> Bool {
        guard let value = raw(key)?.lowercased() else { return fallback }
        switch value {
        case "1", "true", "yes", "on": return true
        case "0", "false", "no", "off": return false
        default:
            problem("\(key) must be true or false, got \"\(value)\"")
            return fallback
        }
    }

    /// An absolute http(s) URL, without a trailing slash.
    public func url(_ key: String, default fallback: String? = nil) throws -> String {
        guard let value = raw(key) ?? fallback else { problem("\(key) is required but not set"); return "https://invalid.example" }
        guard let url = URL(string: value), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil else {
            problem("\(key) must be an absolute http or https URL, got \"\(value)\"")
            return "https://invalid.example"
        }
        return value.hasSuffix("/") ? String(value.dropLast()) : value
    }

    /// `SKERRY_STAGE`: production, staging or development.
    public func stage(default fallback: Stage = .production) throws -> Stage {
        guard let value = raw("SKERRY_STAGE") else { return fallback }
        guard let stage = Stage(rawValue: value) else {
            problem("SKERRY_STAGE must be production, staging or development, got \"\(value)\"")
            return fallback
        }
        return stage
    }

    public func secret(_ key: String) throws -> Secret {
        guard let value = raw(key) else { problem("\(key) is required but not set"); return Secret(key: key, value: "") }
        return Secret(key: key, value: value)
    }

    public func optionalSecret(_ key: String) throws -> Secret? {
        raw(key).map { Secret(key: key, value: $0) }
    }
}

/// A server-side secret. It is not `HTML` and not a `String`, so it cannot be placed in
/// markup; printing or interpolating it shows `‹KEY redacted›`. Its value is registered so
/// the static build and the server refuse any response that contains it.
public struct Secret: Sendable, CustomStringConvertible, CustomDebugStringConvertible, Equatable {
    public let key: String
    private let value: String

    init(key: String, value: String) {
        self.key = key
        self.value = value
        if value.count >= 6 { SecretRegistry.register(value) }
    }

    /// Whether `text` is the secret, compared in constant time.
    public func matches(_ text: String) -> Bool {
        // Hashes have one length, so not even the secret's length shows.
        HMAC.equal(HMAC.sha256(key: [], message: Array(text.utf8)), HMAC.sha256(key: [], message: Array(value.utf8)))
    }

    /// The value, for server-side use such as an API call. Never put it in a page.
    public func reveal() -> String { value }

    public var description: String { "‹\(key) redacted›" }
    public var debugDescription: String { description }
}

enum SecretRegistry {
    private static let values = Mutex<Set<String>>([])

    static func register(_ value: String) {
        values.withLock { _ = $0.insert(value) }
    }

    /// The key-less list of registered secrets found in `text`, for a build error.
    static func leaks(in text: String) -> Int {
        values.withLock { set in set.filter { text.contains($0) }.count }
    }
}
