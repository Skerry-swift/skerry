import Foundation

/// A URL path pattern from a `_headers` or `_redirects` file, as Cloudflare and Netlify
/// read them: `*` (one per pattern) matches anything, slashes included, and is `:splat` in
/// the target; `:name` matches one path segment's worth of characters (no `/`).
struct PathPattern: Sendable, Equatable {
    enum Token: Sendable, Equatable {
        case literal(String)
        case placeholder(String)
        case splat
    }

    let tokens: [Token]

    init(_ pattern: String) {
        // Rules may name a full URL; matching is on the path only.
        var source = Substring(pattern)
        if let scheme = source.range(of: "://") {
            let rest = source[scheme.upperBound...]
            source = rest.firstIndex(of: "/").map { rest[$0...] } ?? "/"
        }
        var tokens: [Token] = []
        var literal = ""
        var index = source.startIndex
        while index < source.endIndex {
            let character = source[index]
            if character == "*" {
                if !literal.isEmpty { tokens.append(.literal(literal)); literal = "" }
                tokens.append(.splat)
                index = source.index(after: index)
            } else if character == ":", let next = source[source.index(after: index)...].first, next.isLetter {
                if !literal.isEmpty { tokens.append(.literal(literal)); literal = "" }
                var name = ""
                index = source.index(after: index)
                while index < source.endIndex, source[index].isLetter || source[index].isNumber || source[index] == "_" {
                    name.append(source[index])
                    index = source.index(after: index)
                }
                tokens.append(.placeholder(name))
            } else {
                literal.append(character)
                index = source.index(after: index)
            }
        }
        if !literal.isEmpty { tokens.append(.literal(literal)) }
        self.tokens = tokens
    }

    /// The captures when `path` matches, keyed by placeholder name and `splat`.
    func match(_ path: String) -> [String: String]? {
        Self.match(tokens[...], Substring(path), [:])
    }

    private static func match(_ tokens: ArraySlice<Token>, _ path: Substring, _ captures: [String: String]) -> [String: String]? {
        guard let token = tokens.first else { return path.isEmpty ? captures : nil }
        let rest = tokens.dropFirst()
        switch token {
        case .literal(let text):
            guard path.hasPrefix(text) else { return nil }
            return match(rest, path.dropFirst(text.count), captures)
        case .placeholder(let name):
            // A placeholder takes at least one character and stops at a slash. Try the
            // longest first, as a greedy matcher would.
            let segment = path.prefix { $0 != "/" }
            guard !segment.isEmpty else { return nil }
            for length in stride(from: segment.count, through: 1, by: -1) {
                var next = captures
                next[name] = String(path.prefix(length))
                if let found = match(rest, path.dropFirst(length), next) { return found }
            }
            return nil
        case .splat:
            for length in stride(from: path.count, through: 0, by: -1) {
                var next = captures
                next["splat"] = String(path.prefix(length))
                if let found = match(rest, path.dropFirst(length), next) { return found }
            }
            return nil
        }
    }

    /// Replaces `:splat` and `:name` in `text` with the captures.
    static func substitute(_ text: String, _ captures: [String: String]) -> String {
        var result = text
        // Longest names first, so `:slug` is not replaced inside `:slugs`.
        for (name, value) in captures.sorted(by: { $0.key.count > $1.key.count }) {
            result = result.replacingOccurrences(of: ":" + name, with: value)
        }
        return result
    }
}

/// The rules of a `_headers` file: a path pattern on its own line, then indented
/// `Name: value` lines. Every matching rule applies; a header set by several rules gets
/// their values joined with `, `, and `! Name` removes a header an earlier rule set.
/// This is Cloudflare's documented behavior, which Netlify shares for the files swift-astro
/// writes.
public struct HeaderRules: Sendable {
    struct Rule: Sendable {
        let pattern: PathPattern
        var set: [(String, String)] = []
        var detach: [String] = []
    }

    let rules: [Rule]
    /// Lines that were not understood, with their line numbers.
    public let problems: [String]

    public init(parsing text: String) {
        var rules: [Rule] = []
        var problems: [String] = []
        for (number, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let indented = raw.first == " " || raw.first == "\t"
            if !indented {
                rules.append(Rule(pattern: PathPattern(line)))
                continue
            }
            guard !rules.isEmpty else {
                problems.append("_headers:\(number + 1): a header before any path")
                continue
            }
            if line.hasPrefix("!") {
                rules[rules.count - 1].detach.append(line.dropFirst().trimmingCharacters(in: .whitespaces))
            } else if let colon = line.firstIndex(of: ":") {
                let name = line[..<colon].trimmingCharacters(in: .whitespaces)
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                rules[rules.count - 1].set.append((name, value))
            } else {
                problems.append("_headers:\(number + 1): expected `Name: value`")
            }
        }
        self.rules = rules
        self.problems = problems
    }

    public var count: Int { rules.count }

    /// The headers for a path, in the order they were first set.
    public func headers(for path: String) -> [(String, String)] {
        var result: [(String, String)] = []
        for rule in rules {
            guard let captures = rule.pattern.match(path) else { continue }
            for (name, value) in rule.set {
                let value = PathPattern.substitute(value, captures)
                if let index = result.firstIndex(where: { $0.0.lowercased() == name.lowercased() }) {
                    result[index].1 += ", " + value
                } else {
                    result.append((name, value))
                }
            }
            for name in rule.detach {
                result.removeAll { $0.0.lowercased() == name.lowercased() }
            }
        }
        return result
    }
}

/// The rules of a `_redirects` file: `from to [status]` per line. The first matching rule
/// wins, and it applies even when a file exists at `from` (Cloudflare's behavior). A
/// trailing slash does not matter, as on Netlify, so `/sale` also matches `/sale/`. Status
/// 200 serves `to` under the original URL; the default is 302.
public struct RedirectRules: Sendable {
    public struct Match: Sendable, Equatable {
        public let target: String
        public let status: Int
    }

    struct Rule: Sendable {
        let from: PathPattern
        let to: String
        let status: Int
    }

    let rules: [Rule]
    public let problems: [String]

    public init(parsing text: String) {
        var rules: [Rule] = []
        var problems: [String] = []
        for (number, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard words.count >= 2 else {
                problems.append("_redirects:\(number + 1): expected `from to [status]`")
                continue
            }
            var status = 302
            if words.count >= 3 {
                // Netlify's `301!` forces a redirect over an existing file, which Cloudflare
                // always does.
                guard let code = Int(words[2].hasSuffix("!") ? String(words[2].dropLast()) : words[2]),
                      [200, 301, 302, 303, 307, 308].contains(code) else {
                    problems.append("_redirects:\(number + 1): unsupported status \(words[2])")
                    continue
                }
                status = code
            }
            rules.append(Rule(from: PathPattern(words[0]), to: words[1], status: status))
        }
        self.rules = rules
        self.problems = problems
    }

    public var count: Int { rules.count }

    /// The first rule matching `path`, with captures substituted into its target. The query
    /// string is kept when the target has none.
    public func match(path: String, query: String?) -> Match? {
        var alternative = path
        if path.count > 1 { alternative = path.hasSuffix("/") ? String(path.dropLast()) : path + "/" }
        for rule in rules {
            guard let captures = rule.from.match(path) ?? rule.from.match(alternative) else { continue }
            var target = PathPattern.substitute(rule.to, captures)
            if let query, !query.isEmpty, !target.contains("?") { target += "?" + query }
            return Match(target: target, status: rule.status)
        }
        return nil
    }
}
