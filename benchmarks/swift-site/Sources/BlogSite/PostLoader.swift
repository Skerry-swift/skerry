import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// A post read from `content/posts/*.md`.
struct Post: Sendable {
    let slug: String
    let title: String
    let summary: String
    let date: Date
    let tags: [String]
    /// The Markdown body rendered to HTML by cmark-gfm.
    let html: String
}

/// The benchmark's stand-in for a phase 4 `Collection<Post>`: reads every `.md` file in a
/// directory, parses the frontmatter subset the generator writes (quoted strings, an ISO
/// date, a flow list of tags) and renders the body with cmark-gfm.
///
/// `BLOG_CONTENT` sets the directory (default `../content/posts`); `BLOG_JOBS` sets how many
/// files are parsed at once (default: every core).
enum PostLoader {
    static let all: [Post] = {
        let env = ProcessInfo.processInfo.environment
        let dir = URL(fileURLWithPath: env["BLOG_CONTENT"] ?? "../content/posts")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?
            .filter { $0.hasSuffix(".md") }.sorted() ?? []
        precondition(!files.isEmpty, "no Markdown files in \(dir.path)")
        let jobs = max(1, Int(env["BLOG_JOBS"] ?? "") ?? ProcessInfo.processInfo.activeProcessorCount)

        cmark_gfm_core_extensions_ensure_registered()
        let results = UnsafeMutableBufferPointer<Post?>.allocate(capacity: files.count)
        results.initialize(repeating: nil)
        defer { results.deallocate() }
        let chunk = (files.count + jobs - 1) / jobs
        // Each job writes its own disjoint slots. The box makes the pointer capturable in
        // Linux Dispatch's @Sendable closure.
        let base = SlotPointer(pointer: results.baseAddress!)
        DispatchQueue.concurrentPerform(iterations: jobs) { job in
            for i in (job * chunk)..<min(files.count, (job + 1) * chunk) {
                let name = files[i]
                let text = try! String(contentsOf: dir.appending(path: name), encoding: .utf8)
                (base.pointer + i).pointee = parse(slug: String(name.dropLast(3)), text: text)
            }
        }
        return results.map { $0! }.sorted { $0.date > $1.date }
    }()

    static let bySlug: [String: Post] = Dictionary(uniqueKeysWithValues: all.map { ($0.slug, $0) })

    static func parse(slug: String, text: String) -> Post {
        precondition(text.hasPrefix("---\n"), "\(slug): no frontmatter")
        let rest = text.dropFirst(4)
        guard let end = rest.range(of: "\n---\n") else { preconditionFailure("\(slug): unterminated frontmatter") }
        var fields: [Substring: Substring] = [:]
        for line in rest[..<end.lowerBound].split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            fields[line[..<colon]] = line[line.index(after: colon)...].drop { $0 == " " }
        }
        let tags = (fields["tags"] ?? "[]").dropFirst().dropLast()
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return Post(
            slug: slug,
            title: unquote(fields["title"] ?? ""),
            summary: unquote(fields["summary"] ?? ""),
            date: isoDate(fields["date"] ?? ""),
            tags: tags,
            html: markdownToHTML(rest[end.upperBound...])
        )
    }

    private static func unquote(_ s: Substring) -> String {
        guard s.first == "\"", s.last == "\"" else { return String(s) }
        return String(s.dropFirst().dropLast())
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    /// `YYYY-MM-DDTHH:MM:SSZ` in UTC, without a formatter.
    private static func isoDate(_ s: Substring) -> Date {
        let d = s.split { !$0.isNumber }.compactMap { Int($0) }
        precondition(d.count == 6, "bad date \(s)")
        // Days from 1970-01-01 (Howard Hinnant's days_from_civil).
        let y = d[1] <= 2 ? d[0] - 1 : d[0]
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (d[1] + (d[1] > 2 ? -3 : 9)) + 2) / 5 + d[2] - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468
        return Date(timeIntervalSince1970: TimeInterval(days * 86400 + d[3] * 3600 + d[4] * 60 + d[5]))
    }

    private static func markdownToHTML(_ markdown: Substring) -> String {
        let parser = cmark_parser_new(CMARK_OPT_DEFAULT)!
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "autolink", "tasklist"] {
            if let ext = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, ext) }
        }
        var source = String(markdown)
        source.withUTF8 { cmark_parser_feed(parser, $0.baseAddress, $0.count) }
        let document = cmark_parser_finish(parser)!
        defer { cmark_node_free(document) }
        let html = cmark_render_html(document, CMARK_OPT_DEFAULT, cmark_parser_get_syntax_extensions(parser))!
        defer { free(html) }
        return String(cString: html)
    }
}

private struct SlotPointer: @unchecked Sendable {
    let pointer: UnsafeMutablePointer<Post?>
}
