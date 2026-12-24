#if Content
import Foundation
import Skerry
internal import cmark_gfm
internal import cmark_gfm_extensions

/// Markdown as part of a page: CommonMark with GitHub's tables, strikethrough, task lists and
/// bare links. A collection's entries hold one as `entry.body`.
///
/// It follows the same rules as the rest of a page. Heading levels come from where it is
/// placed, so `##` under the page's own heading is one level below it, and never skip. Links
/// to the site's pages are checked by the build. Raw HTML and `javascript:` links are errors.
public struct Markdown: HTML, Sendable {
    /// A heading, for a table of contents.
    public struct Heading: Sendable, Hashable, Identifiable {
        /// The heading's `id`, from its text.
        public let id: String
        public let text: String
        /// 1 for the outermost headings in this Markdown, 2 for those inside them.
        public let depth: Int
    }

    public let headings: [Heading]
    let pieces: [Piece]
    let file: String?

    enum Piece: Sendable {
        case html(String)
        case openHeading(Heading)
        case closeHeading(depth: Int)
        /// The opening tag of a link to a path on this site.
        case openLink(path: String, title: String?, line: Int)
        case image(MarkdownImage)
        /// The class that aligns a table's cell, which the page's stylesheet needs.
        case alignment(String)
    }

    /// Parses Markdown that is not in a file, such as text from a database. Throws a
    /// `SiteBuildError` that lists what is wrong with it.
    public init(_ source: String) throws {
        var problems: [ContentProblem] = []
        self.init(parsing: source, firstLine: 1, file: nil, problems: &problems)
        if !problems.isEmpty { throw SiteBuildError(problems.map { "line \($0)" }) }
    }

    init(parsing source: String, firstLine: Int, file: String?, problems: inout [ContentProblem]) {
        var writer = MarkdownWriter(firstLine: firstLine)
        writer.write(source)
        problems += writer.problems
        headings = writer.headings
        pieces = writer.finished()
        self.file = file
    }

    public var body: some HTML {
        RawHTML(unsafe: rendered())
    }

    /// Runs while the page renders, when the site and the place in the page are known.
    private func rendered() -> String {
        let level = PageRendering.nextHeadingLevel
        var out = ""
        for piece in pieces {
            switch piece {
            case .html(let html):
                out += html
            case .openHeading(let heading):
                PageRendering.recordAnchor(heading.id)
                out += "<h\(min(6, level + heading.depth - 1)) id=\"\(heading.id)\">"
            case .closeHeading(let depth):
                out += "</h\(min(6, level + depth - 1))>"
            case .openLink(let path, let title, let line):
                let href = PageRendering.link(toPath: path)
                if href == nil {
                    PageRendering.problem("\(place(line)) links to \(path), which is not a page or a file of this site")
                }
                out += "<a href=\"\(MarkdownWriter.escape(href ?? path))\"\(title.map { " title=\"\(MarkdownWriter.escape($0))\"" } ?? "")>"
            case .image(let image):
                if let html = PageRendering.siteExtension(ContentExtension.self)?.image?(image) {
                    out += html.render()
                } else {
                    PageRendering.problem("\(place(image.line)) shows the image \(image.source), but the site has no image by that name; set site.markdownImage to say what an image in Markdown becomes")
                }
            case .alignment(let side):
                out += PageRendering.alignmentClass(side)
            }
        }
        return out
    }

    private func place(_ line: Int) -> String { file.map { "\($0):\(line)" } ?? "Markdown line \(line)" }
}

/// `![alt](source)` in Markdown.
public struct MarkdownImage: Sendable {
    public let source: String
    /// Never empty: an image without one is an error.
    public let alt: String
    let line: Int
}

/// Content settings for a site.
public struct ContentExtension: SiteExtension {
    var image: (@Sendable (MarkdownImage) -> (any HTML)?)?
}

extension Site {
    /// What an image in Markdown becomes; nil when the site has no such image, which fails the
    /// build. With SkerryAssets:
    ///
    ///     site.markdownImage = { image in
    ///         ImageAsset.all.first { $0.source == image.source }.map { Image($0, alt: image.alt) }
    ///     }
    public var markdownImage: (@Sendable (MarkdownImage) -> (any HTML)?)? {
        get { siteExtension(ContentExtension.self)?.image }
        set { setSiteExtension(ContentExtension(image: newValue)) }
    }
}

extension PageRendering {
    static func alignmentClass(_ side: String) -> String {
        generatedClass("sk-text-\(side)", css: ".sk-text-\(side){text-align:\(side)}")
    }
}

/// Turns cmark's tree into HTML, leaving out what only the page knows.
struct MarkdownWriter {
    let firstLine: Int
    var problems: [ContentProblem] = []
    var headings: [Markdown.Heading] = []
    private var pieces: [Markdown.Piece] = []
    private var html = ""
    private var usedIDs: Set<String> = []
    /// Markdown levels of the headings around the current place.
    private var outline: [Int32] = []

    init(firstLine: Int) { self.firstLine = firstLine }

    static let registered: Void = cmark_gfm_core_extensions_ensure_registered()

    mutating func write(_ source: String) {
        Self.registered
        let parser = cmark_parser_new(CMARK_OPT_DEFAULT)
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "autolink", "tasklist"] {
            if let found = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, found) }
        }
        cmark_parser_feed(parser, source, source.utf8.count)
        guard let document = cmark_parser_finish(parser) else { return }
        defer { cmark_node_free(document) }
        children(of: document)
        checkOwnLinks()
    }

    mutating func finished() -> [Markdown.Piece] {
        flush()
        return pieces
    }

    private mutating func flush() {
        guard !html.isEmpty else { return }
        pieces.append(.html(html))
        html = ""
    }

    private mutating func add(_ piece: Markdown.Piece) {
        flush()
        pieces.append(piece)
    }

    private typealias Node = UnsafeMutablePointer<cmark_node>

    private func line(_ node: Node) -> Int { max(1, Int(cmark_node_get_start_line(node))) + firstLine - 1 }

    private mutating func problem(_ node: Node, _ message: String) {
        problems.append(ContentProblem(line: line(node), message))
    }

    private func string(_ pointer: UnsafePointer<CChar>?) -> String { pointer.map { String(cString: $0) } ?? "" }

    private var depth = 0
    /// Far deeper than anyone writes, and far from what the stack holds.
    private static let deepest = 100

    private mutating func children(of node: Node) {
        guard depth < Self.deepest else {
            if depth == Self.deepest { problem(node, "is nested more than \(Self.deepest) levels deep") }
            depth = Self.deepest + 1  // Say it once.
            return
        }
        depth += 1
        defer { depth = depth > Self.deepest ? depth : depth - 1 }
        var child = cmark_node_first_child(node)
        while let current = child {
            write(current)
            child = cmark_node_next(current)
        }
    }

    private mutating func element(_ name: String, _ node: Node, newline: Bool = false) {
        html += "<\(name)>"
        children(of: node)
        html += "</\(name)>" + (newline ? "\n" : "")
    }

    private mutating func write(_ node: Node) {
        switch cmark_node_get_type(node) {
        case CMARK_NODE_PARAGRAPH:
            // In a tight list, an item's text has no paragraph of its own.
            if let list = cmark_node_parent(node).flatMap({ cmark_node_parent($0) }), cmark_node_get_type(list) == CMARK_NODE_LIST, cmark_node_get_list_tight(list) != 0 {
                children(of: node)
            } else {
                element("p", node, newline: true)
            }
        case CMARK_NODE_HEADING: heading(node)
        case CMARK_NODE_BLOCK_QUOTE: element("blockquote", node, newline: true)
        case CMARK_NODE_LIST:
            let isOrdered = cmark_node_get_list_type(node) == CMARK_ORDERED_LIST
            let start = cmark_node_get_list_start(node)
            html += isOrdered ? (start == 1 ? "<ol>" : "<ol start=\"\(start)\">") : "<ul>"
            children(of: node)
            html += isOrdered ? "</ol>\n" : "</ul>\n"
        case CMARK_NODE_ITEM:
            html += "<li>"
            if string(cmark_node_get_type_string(node)) == "tasklist" {
                let isDone = cmark_gfm_extensions_get_tasklist_item_checked(node)
                html += "<input type=\"checkbox\" disabled\(isDone ? " checked" : "") aria-label=\"\(isDone ? "Done" : "Not done")\"> "
            }
            children(of: node)
            html += "</li>"
        case CMARK_NODE_CODE_BLOCK:
            let language = string(cmark_node_get_fence_info(node)).split(separator: " ").first
            html += "<pre><code\(language.map { " class=\"language-\(Self.escape(String($0)))\"" } ?? "")>"
            html += Self.escape(string(cmark_node_get_literal(node))) + "</code></pre>\n"
        case CMARK_NODE_THEMATIC_BREAK: html += "<hr>\n"
        case CMARK_NODE_HTML_BLOCK, CMARK_NODE_HTML_INLINE: rawHTML(node)
        case CMARK_NODE_TEXT: html += Self.escape(string(cmark_node_get_literal(node)))
        case CMARK_NODE_SOFTBREAK: html += "\n"
        case CMARK_NODE_LINEBREAK: html += "<br>\n"
        case CMARK_NODE_CODE: html += "<code>" + Self.escape(string(cmark_node_get_literal(node))) + "</code>"
        case CMARK_NODE_EMPH: element("em", node)
        case CMARK_NODE_STRONG: element("strong", node)
        case CMARK_NODE_LINK: link(node)
        case CMARK_NODE_IMAGE:
            let source = string(cmark_node_get_url(node)), alt = plainText(node)
            if alt.trimmingCharacters(in: .whitespaces).isEmpty {
                problem(node, "the image \(source) has no description; write what it shows between the brackets: ![A harbour at dawn](\(source))")
            }
            add(.image(MarkdownImage(source: source, alt: alt, line: line(node))))
        default:
            // Nodes from the GitHub extensions, whose types are known by name.
            switch string(cmark_node_get_type_string(node)) {
            case "strikethrough": element("del", node)
            case "table": table(node)
            default: children(of: node)
            }
        }
    }

    private var hasReportedHTML = false

    private mutating func rawHTML(_ node: Node) {
        let source = string(cmark_node_get_literal(node)).trimmingCharacters(in: .whitespacesAndNewlines)
        // A comment is a note to other authors; it does not reach the page.
        if source.hasPrefix("<!--"), source.hasSuffix("-->") { return }
        // The end of a tag that is reported already.
        if source.hasPrefix("</"), hasReportedHTML { return }
        hasReportedHTML = true
        let start = source.prefix { $0 != "\n" }.prefix(40)
        problem(node, "\(start) is HTML, which Markdown files can't hold; write it as Markdown, put it in the page's Swift code, or escape it as \\<")
    }

    private mutating func heading(_ node: Node) {
        let level = cmark_node_get_heading_level(node)
        while let last = outline.last, last >= level { outline.removeLast() }
        outline.append(level)
        let text = plainText(node)
        let slug = Self.slug(text)
        var id = slug, count = 1
        while !usedIDs.insert(id).inserted {
            count += 1
            id = "\(slug)-\(count)"
        }
        let heading = Markdown.Heading(id: id, text: text, depth: outline.count)
        headings.append(heading)
        add(.openHeading(heading))
        children(of: node)
        add(.closeHeading(depth: heading.depth))
        html += "\n"
    }

    private mutating func link(_ node: Node) {
        let url = string(cmark_node_get_url(node)), title = string(cmark_node_get_title(node))
        let lowered = url.lowercased()
        if url.hasPrefix("/"), !url.hasPrefix("//") {
            add(.openLink(path: url, title: title.isEmpty ? nil : title, line: line(node)))
        } else if url.hasPrefix("#") || ["https://", "http://", "mailto:"].contains(where: lowered.hasPrefix) {
            html += "<a href=\"\(Self.escape(Self.encode(url)))\"\(title.isEmpty ? "" : " title=\"\(Self.escape(title))\"")>"
            if url.hasPrefix("#") { ownLinks.append((String(url.dropFirst()), line(node))) }
        } else {
            problem(node, "the link to \"\(url)\" must start with / for a page of this site, # for a heading on this page, or https:, http: or mailto:")
            html += "<a>"
        }
        children(of: node)
        html += "</a>"
    }

    /// Links to headings of the same Markdown, checked once they are all known.
    private var ownLinks: [(id: String, line: Int)] = []

    private mutating func table(_ node: Node) {
        let columns = Int(cmark_gfm_extensions_get_table_columns(node))
        let alignments = cmark_gfm_extensions_get_table_alignments(node)
        html += "<table>"
        var isInBody = false
        var row = cmark_node_first_child(node)
        while let current = row {
            let isHeader = cmark_gfm_extensions_get_table_row_is_header(current) != 0
            if isHeader { html += "<thead>" } else if !isInBody { html += "<tbody>"; isInBody = true }
            html += "<tr>"
            var cell = cmark_node_first_child(current), column = 0
            while let content = cell, column < columns {
                html += isHeader ? "<th scope=\"col\"" : "<td"
                let side: String? = switch alignments?[column] {
                case UInt8(ascii: "c"): "center"
                case UInt8(ascii: "r"): "right"
                default: nil
                }
                if let side {
                    html += " class=\""
                    add(.alignment(side))
                    html += "\""
                }
                html += ">"
                children(of: content)
                html += isHeader ? "</th>" : "</td>"
                cell = cmark_node_next(content)
                column += 1
            }
            html += isHeader ? "</tr></thead>" : "</tr>"
            row = cmark_node_next(current)
        }
        html += isInBody ? "</tbody></table>\n" : "</table>\n"
    }

    /// The text of a node without its markup.
    private func plainText(_ node: Node) -> String {
        var text = ""
        let iterator = cmark_iter_new(node)
        defer { cmark_iter_free(iterator) }
        while case let event = cmark_iter_next(iterator), event != CMARK_EVENT_DONE {
            guard event == CMARK_EVENT_ENTER, let current = cmark_iter_get_node(iterator) else { continue }
            switch cmark_node_get_type(current) {
            case CMARK_NODE_TEXT, CMARK_NODE_CODE: text += string(cmark_node_get_literal(current))
            case CMARK_NODE_SOFTBREAK, CMARK_NODE_LINEBREAK: text += " "
            default: break
            }
        }
        return text
    }

    /// `What's new?` becomes `whats-new`, as on GitHub.
    static func slug(_ text: String) -> String {
        let kept = text.lowercased().unicodeScalars.filter {
            $0.properties.isAlphabetic || ("0"..."9").contains($0) || $0 == "-" || $0 == "_" || $0 == " "
        }
        let slug = String(String.UnicodeScalarView(kept)).split(separator: " ").joined(separator: "-")
        return slug.isEmpty ? "section" : slug
    }

    static func escape(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 == UInt8(ascii: "&") || $0 == UInt8(ascii: "<") || $0 == UInt8(ascii: ">") || $0 == UInt8(ascii: "\"") }) else { return text }
        var out = ""
        for character in text.unicodeScalars {
            switch character {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.unicodeScalars.append(character)
            }
        }
        return out
    }

    /// Percent-encodes what a URL can't hold as it is, such as a space or an accent.
    static func encode(_ url: String) -> String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#[]@!$&'()*+,;=%".utf8)
        return url.utf8.map { allowed.contains($0) ? String(UnicodeScalar($0)) : "%" + (($0 < 16 ? "0" : "") + String($0, radix: 16, uppercase: true)) }.joined()
    }

    /// Links to a heading that is not there.
    private mutating func checkOwnLinks() {
        for link in ownLinks where !usedIDs.contains(link.id.removingPercentEncoding ?? link.id) {
            problems.append(ContentProblem(line: link.line, "links to #\(link.id), but no heading here has that id\(headings.isEmpty ? "" : "; there is \(headings.prefix(8).map { "#" + $0.id }.joined(separator: ", "))")"))
        }
    }
}
#endif
