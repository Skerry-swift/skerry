import Foundation
import Skerry

/// The typed input of an ``Action``, and the fields a ``Form`` shows for it:
///
///     struct SubscribeInput: FormInput {
///         var email = ""
///
///         static let fields: [FormField<Self>] = [
///             .email("Email address", name: "email", \.email),
///         ]
///     }
///
/// The one list gives each field its label, input type and constraint attributes, and the
/// server checks the same constraints again before the action runs.
public protocol FormInput: Sendable {
    init()
    static var fields: [FormField<Self>] { get }
}

/// One field of a ``FormInput``.
public struct FormField<Input: FormInput>: Sendable {
    enum Kind: Sendable, Equatable {
        /// `<input type="…">`.
        case text(String)
        case multiline
        case checkbox
    }

    public let label: String
    /// The name in the posted form. Names starting with `_` are the framework's.
    public let name: String
    let kind: Kind
    let required: Bool
    let minLength: Int
    let maxLength: Int
    let autocomplete: String?
    let key: PartialKeyPath<Input> & Sendable
    let store: @Sendable (inout Input, String) -> Void

    /// Never sent back to the browser after an error.
    var isSecret: Bool { kind == .text("password") }

    private init(
        _ label: String, name: String, kind: Kind, required: Bool, minLength: Int, maxLength: Int, autocomplete: String?,
        key: WritableKeyPath<Input, String> & Sendable
    ) {
        self.label = label
        self.name = name
        self.kind = kind
        self.required = required
        self.minLength = minLength
        self.maxLength = maxLength
        self.autocomplete = autocomplete
        self.key = key
        self.store = { $0[keyPath: key] = $1 }
    }

    private init(checkbox label: String, name: String, required: Bool, key: WritableKeyPath<Input, Bool> & Sendable) {
        self.label = label
        self.name = name
        self.kind = .checkbox
        self.required = required
        self.minLength = 0
        self.maxLength = 2
        self.autocomplete = nil
        self.key = key
        self.store = { $0[keyPath: key] = $1 == "on" }
    }

    /// A single line of text. `autocomplete` is the HTML token, such as `name`.
    public static func text(
        _ label: String, name: String, _ key: WritableKeyPath<Input, String> & Sendable,
        required: Bool = true, minLength: Int = 0, maxLength: Int = 200, autocomplete: String? = nil
    ) -> Self {
        Self(label, name: name, kind: .text("text"), required: required, minLength: minLength, maxLength: maxLength, autocomplete: autocomplete, key: key)
    }

    public static func email(
        _ label: String, name: String, _ key: WritableKeyPath<Input, String> & Sendable, required: Bool = true
    ) -> Self {
        // 254 is the longest address SMTP can carry (RFC 5321, with its errata).
        Self(label, name: name, kind: .text("email"), required: required, minLength: 0, maxLength: 254, autocomplete: "email", key: key)
    }

    /// `autocomplete` is `current-password` to sign in and `new-password` to choose one.
    public static func password(
        _ label: String, name: String, _ key: WritableKeyPath<Input, String> & Sendable,
        minLength: Int = 0, maxLength: Int = 200, autocomplete: String
    ) -> Self {
        Self(label, name: name, kind: .text("password"), required: true, minLength: minLength, maxLength: maxLength, autocomplete: autocomplete, key: key)
    }

    /// An absolute `http` or `https` URL.
    public static func url(
        _ label: String, name: String, _ key: WritableKeyPath<Input, String> & Sendable, required: Bool = true, maxLength: Int = 2000
    ) -> Self {
        Self(label, name: name, kind: .text("url"), required: required, minLength: 0, maxLength: maxLength, autocomplete: nil, key: key)
    }

    /// A `<textarea>`.
    public static func multiline(
        _ label: String, name: String, _ key: WritableKeyPath<Input, String> & Sendable,
        required: Bool = true, minLength: Int = 0, maxLength: Int = 5000
    ) -> Self {
        Self(label, name: name, kind: .multiline, required: required, minLength: minLength, maxLength: maxLength, autocomplete: nil, key: key)
    }

    /// A checkbox. `required` means it must be ticked.
    public static func checkbox(
        _ label: String, name: String, _ key: WritableKeyPath<Input, Bool> & Sendable, required: Bool = false
    ) -> Self {
        Self(checkbox: label, name: name, required: required, key: key)
    }

    /// The value as the input stores it: trimmed, with `\n` line endings.
    func normalized(_ raw: String) -> String {
        switch kind {
        case .text("password"), .checkbox: raw
        case .multiline: raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        case .text: raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        }
    }

    /// The first constraint `value` breaks. The HTML attributes state the same ones.
    func violation(of value: String) -> FieldViolation? {
        if value.isEmpty || (kind == .checkbox && value != "on") { return required ? .missing : nil }
        // HTML counts lengths in UTF-16 code units.
        let length = value.utf16.count
        if length < minLength { return .tooShort(minLength) }
        if length > maxLength { return .tooLong(maxLength) }
        switch kind {
        case .text("email"): return Self.isEmail(value) ? nil : .malformed
        case .text("url"):
            guard let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false else { return .malformed }
            return nil
        default: return nil
        }
    }

    /// The HTML standard's own rule for `type=email`, so the browser and server agree.
    static func isEmail(_ value: String) -> Bool {
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let local = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.!#$%&'*+/=?^_`{|}~-".utf8)
        guard parts[0].utf8.allSatisfy(local.contains) else { return false }
        return parts[1].split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            let bytes = Array(label.utf8)
            guard (1...63).contains(bytes.count), bytes.first != 45, bytes.last != 45 else { return false }
            return bytes.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 }
        }
    }
}

/// How a posted value breaks its field's constraints. Browsers with the form's attributes
/// catch these first, so they mostly come from scripts and old browsers.
public enum FieldViolation: Sendable, Equatable {
    case missing
    case tooShort(Int)
    case tooLong(Int)
    /// Not an email address, or not a URL.
    case malformed

    var code: String {
        switch self {
        case .missing: "missing"
        case .tooShort: "tooShort"
        case .tooLong: "tooLong"
        case .malformed: "malformed"
        }
    }

    /// Shown when the form's error type has no case of its own for this.
    func message(label: String) -> String {
        switch self {
        case .missing: "\(label) is required."
        case .tooShort(let n): "\(label) needs at least \(n) characters."
        case .tooLong(let n): "\(label) can have at most \(n) characters."
        case .malformed: "\(label) is not in the right format."
        }
    }
}

/// `application/x-www-form-urlencoded` pairs; the first value wins when a name repeats.
enum FormBody {
    static let maxPairs = 200

    /// Nil when the body is malformed or holds too many pairs.
    static func parse(_ body: Data) -> [String: String]? {
        guard let text = String(validating: body, as: UTF8.self) else { return nil }
        let pairs = text.split(separator: "&", maxSplits: maxPairs, omittingEmptySubsequences: true)
        guard pairs.count <= maxPairs else { return nil }
        var values: [String: String] = [:]
        for pair in pairs {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.replacingOccurrences(of: "+", with: " ") }
            guard let name = PercentEncoding.decode(parts[0]), let value = PercentEncoding.decode(parts.count > 1 ? parts[1] : "") else { return nil }
            if values[name] == nil { values[name] = value }
        }
        return values
    }
}
