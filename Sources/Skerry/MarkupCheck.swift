/// Checks on a page's finished HTML for markup the type system cannot see, mostly from
/// `RawHTML(unsafe:)` and attribute escape hatches: a second JSON-LD block, which
/// `SchemaOrgValidator` rejects, and inline styles, event handlers and `javascript:` URLs,
/// which the CSP blocks in browsers (DESIGN.md, Security headers: "a resource the policy would block is
/// a build error"). The static build fails on these, and the server logs them.
enum MarkupCheck {
    /// Problems in a rendered document. Text is escaped by Elementary, so every `<` followed
    /// by a letter here is a real tag.
    static func problems(in html: String) -> [String] {
        var scanner = Scanner(Array(html.utf8))
        var jsonLDBlocks = 0
        var inlineStyles: [String] = []
        var styleElements = 0
        var inlineScripts: [String] = []
        while let tag = scanner.nextTag() {
            if let style = tag.attributes["style"] {
                inlineStyles.append("<\(tag.name) style=\"\(style)\">")
            }
            for (name, value) in tag.attributes.sorted(by: { $0.key < $1.key }) {
                // Every attribute that starts with "on" is an event handler.
                if name.hasPrefix("on") {
                    inlineScripts.append("<\(tag.name) \(name)=\"\(value)\"> is an inline event handler")
                } else if urlAttributes.contains(name), isScriptURL(value) {
                    inlineScripts.append("<\(tag.name) \(name)=\"\(value)\"> is a javascript: URL")
                }
            }
            switch tag.name {
            case "script":
                if tag.attributes["type"]?.lowercased() == "application/ld+json" { jsonLDBlocks += 1 }
                scanner.skip(pastClosing: "script")
            case "style":
                styleElements += 1
                scanner.skip(pastClosing: "style")
            default:
                break
            }
        }
        var problems: [String] = []
        if jsonLDBlocks > 1 {
            problems.append("the page has \(jsonLDBlocks) JSON-LD blocks, but a page has one @graph; add the extra nodes with PageMeta(extraSchema:) instead of another <script type=\"application/ld+json\">")
        }
        for style in inlineStyles.prefix(5) {
            problems.append("\(style) is an inline style, which the page's Content-Security-Policy (style-src 'self') blocks; move the rule to a stylesheet in Public/ or use a layout primitive (Stack, Grid, .padding(), .frame())")
        }
        if inlineStyles.count > 5 {
            problems.append("and \(inlineStyles.count - 5) more inline style attributes")
        }
        for script in inlineScripts.prefix(5) {
            problems.append("\(script), which the page's Content-Security-Policy (script-src) blocks; use a link, a form, or an element that needs no script, such as <details> or Dialog")
        }
        if inlineScripts.count > 5 {
            problems.append("and \(inlineScripts.count - 5) more inline handlers or javascript: URLs")
        }
        if styleElements > 0 {
            problems.append("the page has \(styleElements) <style> element\(styleElements == 1 ? "" : "s"), which the page's Content-Security-Policy (style-src 'self') blocks; move the rules to a stylesheet in Public/")
        }
        return problems
    }

    private static let urlAttributes: Set<String> = ["href", "src", "action", "formaction", "data", "xlink:href"]

    /// Whether a browser would run this URL. It ignores leading spaces and control
    /// characters, and tabs and newlines anywhere in the scheme.
    private static func isScriptURL(_ value: String) -> Bool {
        let url = value.unicodeScalars.drop { $0.value <= 0x20 }.lazy.filter { $0 != "\t" && $0 != "\n" && $0 != "\r" }
        return String(String.UnicodeScalarView(url.prefix(11))).lowercased() == "javascript:"
    }

    struct Tag {
        var name: String
        var attributes: [String: String] = [:]
    }

    /// A forgiving tag scanner: enough HTML tokenizing to find start tags and their
    /// attributes, skipping comments, end tags and the doctype.
    struct Scanner {
        let bytes: [UInt8]
        var index = 0

        init(_ bytes: [UInt8]) {
            self.bytes = bytes
        }

        mutating func nextTag() -> Tag? {
            while index < bytes.count {
                guard bytes[index] == UInt8(ascii: "<") else { index += 1; continue }
                index += 1
                if starts(with: Array("!--".utf8)) {
                    skip(past: Array("-->".utf8))
                    continue
                }
                guard index < bytes.count, isLetter(bytes[index]) else { continue }
                let name = readName().lowercased()
                var tag = Tag(name: name)
                while index < bytes.count {
                    skipSpace()
                    guard index < bytes.count else { break }
                    if bytes[index] == UInt8(ascii: ">") { index += 1; break }
                    if bytes[index] == UInt8(ascii: "/") { index += 1; continue }
                    let attribute = readName().lowercased()
                    if attribute.isEmpty { index += 1; continue }
                    skipSpace()
                    var value = ""
                    if index < bytes.count, bytes[index] == UInt8(ascii: "=") {
                        index += 1
                        skipSpace()
                        value = readValue()
                    }
                    if tag.attributes[attribute] == nil { tag.attributes[attribute] = value }
                }
                return tag
            }
            return nil
        }

        /// Moves past `</name>`, for elements whose content is not markup.
        mutating func skip(pastClosing name: String) {
            while index < bytes.count {
                if bytes[index] == UInt8(ascii: "<"), index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: "/") {
                    let start = index
                    index += 2
                    if readName().lowercased() == name {
                        skip(past: [UInt8(ascii: ">")])
                        return
                    }
                    index = start + 1
                } else {
                    index += 1
                }
            }
        }

        private mutating func skip(past pattern: [UInt8]) {
            while index < bytes.count {
                if starts(with: pattern) { index += pattern.count; return }
                index += 1
            }
        }

        private func starts(with pattern: [UInt8]) -> Bool {
            guard index + pattern.count <= bytes.count else { return false }
            for offset in pattern.indices where bytes[index + offset] != pattern[offset] { return false }
            return true
        }

        private mutating func readName() -> String {
            let start = index
            while index < bytes.count {
                let b = bytes[index]
                if b == UInt8(ascii: " ") || b == UInt8(ascii: "\t") || b == UInt8(ascii: "\n") || b == UInt8(ascii: "\r")
                    || b == UInt8(ascii: ">") || b == UInt8(ascii: "/") || b == UInt8(ascii: "=") { break }
                index += 1
            }
            return String(decoding: bytes[start..<index], as: UTF8.self)
        }

        private mutating func readValue() -> String {
            guard index < bytes.count else { return "" }
            let quote = bytes[index]
            if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                index += 1
                let start = index
                while index < bytes.count, bytes[index] != quote { index += 1 }
                let value = String(decoding: bytes[start..<index], as: UTF8.self)
                index = min(index + 1, bytes.count)
                return value
            }
            let start = index
            while index < bytes.count, bytes[index] != UInt8(ascii: ">"), !isSpace(bytes[index]) { index += 1 }
            return String(decoding: bytes[start..<index], as: UTF8.self)
        }

        private mutating func skipSpace() {
            while index < bytes.count, isSpace(bytes[index]) { index += 1 }
        }

        private func isSpace(_ b: UInt8) -> Bool {
            b == UInt8(ascii: " ") || b == UInt8(ascii: "\t") || b == UInt8(ascii: "\n") || b == UInt8(ascii: "\r")
        }

        private func isLetter(_ b: UInt8) -> Bool {
            (b >= UInt8(ascii: "a") && b <= UInt8(ascii: "z")) || (b >= UInt8(ascii: "A") && b <= UInt8(ascii: "Z"))
        }
    }
}
