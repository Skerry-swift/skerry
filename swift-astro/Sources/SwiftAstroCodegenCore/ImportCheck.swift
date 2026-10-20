import Foundation

/// The escape-hatch rule: site targets import `SwiftAstro`, never `Elementary`, so
/// `HTMLRaw` and the Tier 3 tags stay out of reach. A file may import Elementary only when
/// it is listed in the target's `EscapeHatches.txt` with a reason:
///
///     # file: reason
///     Feeds/RSS.swift: Builds feed XML with Elementary until Feed lands in phase 4
public enum ImportCheck {
    public struct Result: Equatable, Sendable {
        public var errors: [String] = []
        public var warnings: [String] = []

        public init(errors: [String] = [], warnings: [String] = []) {
            self.errors = errors
            self.warnings = warnings
        }
    }

    public static let allowlistName = "EscapeHatches.txt"

    /// Parses `file: reason` lines. Entries without a reason are errors.
    public static func parseAllowlist(_ text: String, file: String) -> (entries: [String: String], errors: [String]) {
        var entries: [String: String] = [:]
        var errors: [String] = []
        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
                errors.append("\(file):\(index + 1): error: an escape hatch needs a file and a reason: `Path/File.swift: why`")
                continue
            }
            entries[parts[0]] = parts[1]
        }
        return (entries, errors)
    }

    /// True when a line is an import of the Elementary module (any access level, attribute
    /// or scoped import such as `import struct Elementary.HTMLRaw`).
    public static func importsElementary(_ line: String) -> Bool {
        var rest = line.trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("//") { return false }
        while rest.hasPrefix("@") {
            guard let space = rest.firstIndex(where: { $0 == " " || $0 == "\t" }) else { return false }
            rest = rest[space...].trimmingCharacters(in: .whitespaces)
        }
        var words = rest.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        if let first = words.first, ["public", "package", "internal", "fileprivate", "private"].contains(first) { words.removeFirst() }
        guard words.first == "import", words.count >= 2 else { return false }
        words.removeFirst()
        if ["typealias", "struct", "class", "enum", "protocol", "let", "var", "func"].contains(words[0]) {
            guard words.count >= 2 else { return false }
            words.removeFirst()
        }
        let module = words[0].split(separator: ".").first.map(String.init) ?? ""
        return module == "Elementary"
    }

    /// Checks source files (paths relative to the target directory).
    public static func check(sources: [(path: String, text: String)], allowlist: String?, allowlistFile: String) -> Result {
        var result = Result()
        let parsed = allowlist.map { parseAllowlist($0, file: allowlistFile) } ?? (entries: [:], errors: [])
        result.errors += parsed.errors
        var used: Set<String> = []
        for source in sources {
            for (index, line) in source.text.components(separatedBy: .newlines).enumerated() where importsElementary(line) {
                if parsed.entries[source.path] != nil {
                    used.insert(source.path)
                } else {
                    result.errors.append("\(source.path):\(index + 1): error: site code imports Elementary, which bypasses escaping and the HTML element tiers; import SwiftAstro instead, or list this file in \(allowlistName) with a reason")
                }
            }
        }
        for path in parsed.entries.keys.sorted() where !used.contains(path) {
            result.warnings.append("\(allowlistFile): warning: \(path) is listed but does not import Elementary; remove the entry")
        }
        return result
    }
}
