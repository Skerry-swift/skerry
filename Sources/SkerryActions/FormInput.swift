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

enum FieldKind: Sendable, Equatable {
    /// `<input type="…">`.
    case text(String)
    case multiline
    case checkbox
    case file
}

/// The input of an action that only needs a button, such as one that signs out.
public struct NoInput: FormInput {
    public init() {}
    public static let fields: [FormField<Self>] = []
}

/// One field of a ``FormInput``.
public struct FormField<Input: FormInput>: Sendable {
    public let label: String
    /// The name in the posted form. Names starting with `_` are the framework's.
    public let name: String
    let kind: FieldKind
    let required: Bool
    let minLength: Int
    let maxLength: Int
    let autocomplete: String?
    let key: PartialKeyPath<Input> & Sendable
    let store: @Sendable (inout Input, String) -> Void
    /// For a file field.
    let types: [FileType]
    let maxSize: ByteSize
    let storeFile: @Sendable (inout Input, UploadedFile) -> Void

    /// Never sent back to the browser after an error.
    var isSecret: Bool { kind == .text("password") }

    private init(
        _ label: String, name: String, kind: FieldKind, required: Bool, minLength: Int, maxLength: Int, autocomplete: String?,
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
        self.types = []
        self.maxSize = ByteSize(bytes: 0)
        self.storeFile = { _, _ in }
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
        self.types = []
        self.maxSize = ByteSize(bytes: 0)
        self.storeFile = { _, _ in }
    }

    private init(file label: String, name: String, required: Bool, types: [FileType], maxSize: ByteSize, key: WritableKeyPath<Input, UploadedFile?> & Sendable) {
        self.label = label
        self.name = name
        self.kind = .file
        self.required = required
        self.minLength = 0
        self.maxLength = 0
        self.autocomplete = nil
        self.key = key
        self.store = { _, _ in }
        self.types = types
        self.maxSize = maxSize
        self.storeFile = { $0[keyPath: key] = $1 }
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

    /// One file. Its size and first bytes are checked while it arrives, and the form says what
    /// it accepts. After an error the visitor has to choose the file again, since browsers do
    /// not let a page fill it in.
    public static func file(
        _ label: String, name: String, _ key: WritableKeyPath<Input, UploadedFile?> & Sendable, types: [FileType], maxSize: ByteSize, required: Bool = true
    ) -> Self {
        Self(file: label, name: name, required: required, types: types, maxSize: maxSize, key: key)
    }

    /// The value as the input stores it: trimmed, with `\n` line endings.
    func normalized(_ raw: String) -> String {
        switch kind {
        case .text("password"), .checkbox, .file: raw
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

    /// The checked file, nil when none was sent for an optional field, or what is wrong.
    func check(_ received: ReceivedFile?) -> (file: UploadedFile?, violation: FieldViolation?) {
        switch received {
        case nil: return (nil, required ? .missing : nil)
        case .tooLarge: return (nil, .tooLarge(maxSize))
        case .file(let file, let filename, let size, let start):
            guard let type = types.first(where: { $0.matches(start) }) else { return (nil, .wrongType(types)) }
            return (UploadedFile(filename: filename, type: type, size: ByteSize(bytes: size), file: file), nil)
        }
    }

    /// Every way a value of this field can be wrong.
    var possibleViolations: [FieldViolation] {
        var violations: [FieldViolation] = required ? [.missing] : []
        switch kind {
        case .file: violations += [.tooLarge(maxSize), .wrongType(types)]
        case .checkbox: violations.append(.malformed)
        case .text, .multiline: violations += [.malformed, .tooLong(maxLength)] + (minLength > 0 ? [.tooShort(minLength)] : [])
        }
        return violations
    }

    /// "JPEG or PNG, up to 5 MB."
    var fileHint: String { "\(FieldViolation.list(types)), up to \(FieldViolation.text(maxSize))." }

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
    /// A file over the field's limit.
    case tooLarge(ByteSize)
    /// A file that is none of the types the field accepts.
    case wrongType([FileType])

    var code: String {
        switch self {
        case .missing: "missing"
        case .tooShort: "tooShort"
        case .tooLong: "tooLong"
        case .malformed: "malformed"
        case .tooLarge: "tooLarge"
        case .wrongType: "wrongType"
        }
    }

    /// Shown when the form's error type has no case of its own for this.
    func message(label: String) -> String {
        switch self {
        case .missing: "\(label) is required."
        case .tooShort(let n): "\(label) needs at least \(n) characters."
        case .tooLong(let n): "\(label) can have at most \(n) characters."
        case .malformed: "\(label) is not in the right format."
        case .tooLarge(let size): "\(label) can be at most \(Self.text(size))."
        case .wrongType(let types): "\(label) must be \(Self.list(types))."
        }
    }

    static func list(_ types: [FileType]) -> String {
        let names = types.map(\.name)
        return names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " or " + names.last!
    }

    /// "5 MB", as file managers write it.
    static func text(_ size: ByteSize) -> String {
        let (value, unit) = size.bytes >= 1 << 20 ? (Double(size.bytes) / 1_048_576, "MB") : (Double(size.bytes) / 1024, "KB")
        return (value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)) + " " + unit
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
