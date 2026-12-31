import Testing

/// Static accessibility checks on a rendered page, without a browser: controls have names,
/// ids are unique, references to ids land, and there is one `main` (DESIGN.md, Proving it).
///
/// A pass is not conformance. It cannot tell whether a name makes sense, what CSS hides, or
/// anything about color, focus and reading order.
public func accessibilityProblems(in html: String) -> [String] {
    let elements = parse(html)
    var problems: [String] = []

    var ids: [String: Int] = [:]
    for element in elements {
        if let id = element.attributes["id"], !id.isEmpty { ids[id, default: 0] += 1 }
    }
    for (id, count) in ids.sorted(by: { $0.key < $1.key }) where count > 1 {
        problems.append("\(count) elements have the id \"\(id)\"")
    }

    for element in elements {
        for attribute in ["aria-labelledby", "aria-describedby", "aria-controls", "commandfor", "popovertarget", "for"] {
            guard attribute != "for" || element.name == "label", let value = element.attributes[attribute] else { continue }
            for id in value.split(whereSeparator: \.isWhitespace) where ids[String(id)] == nil {
                problems.append("<\(element.name) \(attribute)=\"\(value)\"> points at an id the page does not have: \(id)")
            }
        }
    }

    let labelled = Set(elements.compactMap { $0.name == "label" && !$0.text.isBlank ? $0.attributes["for"] : nil })
    for element in elements where !element.isHidden {
        let type = element.attributes["type"]?.lowercased() ?? "text"
        let isUnnamed = element.text.isBlank && !element.hasNameAttribute
        switch element.name {
        case "a" where element.attributes["href"] != nil, "button", "summary":
            if isUnnamed { problems.append("\(element.description) has no accessible name") }
        case "input" where ["submit", "reset"].contains(type):
            break  // The browser names these.
        case "input" where ["button", "image"].contains(type):
            let value = element.attributes[type == "image" ? "alt" : "value"] ?? ""
            if value.isBlank && !element.hasNameAttribute { problems.append("\(element.description) has no accessible name") }
        case "input" where type == "hidden":
            break
        case "input", "select", "textarea":
            let byID = element.attributes["id"].map(labelled.contains) ?? false
            if !byID && !element.isInLabel && !element.hasNameAttribute { problems.append("\(element.description) has no label") }
        default:
            break
        }
    }

    let mains = elements.filter { $0.name == "main" && !$0.isHidden }.count
    if mains != 1 { problems.append("the page has \(mains) <main> elements, but should have one") }
    return problems
}

/// Swift Testing assertion: records an issue for each of ``accessibilityProblems(in:)``.
///
///     expectAccessible(try await render(Route.home, in: site))
public func expectAccessible(_ html: String, sourceLocation: SourceLocation = #_sourceLocation) {
    for problem in accessibilityProblems(in: html) {
        Issue.record(Comment(rawValue: problem), sourceLocation: sourceLocation)
    }
}

private struct Element {
    var name: String
    var attributes: [String: String]
    /// What names the element from inside: its text, and its images' `alt`.
    var text = ""
    var isInLabel = false
    /// Under `hidden` or `aria-hidden="true"`.
    var isHidden = false

    var hasNameAttribute: Bool {
        ["aria-label", "aria-labelledby", "title"].contains { !(attributes[$0] ?? "").isBlank }
    }

    var description: String {
        let shown = ["id", "name", "type", "href", "class"].compactMap { key in attributes[key].map { " \(key)=\"\($0)\"" } }
        return "<\(name)\(shown.joined())>"
    }
}

private extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
}

private let voidElements: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]

/// Elements in document order, from the framework's own HTML: tags are balanced and text is
/// escaped, so a `<` followed by a letter or `/` is a real tag.
private func parse(_ html: String) -> [Element] {
    var elements: [Element] = []
    var open: [Int] = []
    var rest = html[...]

    func addText(_ text: Substring) {
        guard !text.isEmpty, !open.contains(where: { elements[$0].attributes["aria-hidden"] == "true" }) else { return }
        for index in open { elements[index].text += text }
    }

    while let start = rest.firstIndex(of: "<") {
        addText(rest[..<start])
        rest = rest[start...]
        if rest.hasPrefix("<!--") {
            rest = rest.range(of: "-->").map { rest[$0.upperBound...] } ?? ""
            continue
        }
        // The end of the tag: the first `>` outside a quoted attribute value.
        var quote: Character?
        var end = rest.endIndex
        for index in rest.indices {
            let character = rest[index]
            if let current = quote {
                if character == current { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == ">" {
                end = index
                break
            }
        }
        var tag = rest[rest.index(after: rest.startIndex)..<end]
        rest = end == rest.endIndex ? "" : rest[rest.index(after: end)...]
        if tag.hasPrefix("!") { continue }
        if tag.hasPrefix("/") {
            let name = tag.dropFirst().lowercased()
            if let depth = open.lastIndex(where: { elements[$0].name == name }) { open.removeSubrange(depth...) }
            continue
        }
        let name = tag.prefix { !$0.isWhitespace && $0 != "/" }.lowercased()
        tag = tag.dropFirst(name.count)
        var element = Element(name: name, attributes: attributes(in: tag))
        element.isInLabel = open.contains { elements[$0].name == "label" }
        element.isHidden = element.attributes["hidden"] != nil || element.attributes["aria-hidden"] == "true"
            || open.contains { elements[$0].isHidden }
        if name == "script" || name == "style" {
            rest = rest.range(of: "</\(name)>").map { rest[$0.upperBound...] } ?? ""
            continue
        }
        if name == "img" { addText((element.attributes["alt"] ?? "")[...]) }
        elements.append(element)
        if !voidElements.contains(name) && !tag.hasSuffix("/") { open.append(elements.count - 1) }
    }
    return elements
}

private func attributes(in tag: Substring) -> [String: String] {
    var found: [String: String] = [:]
    var rest = tag
    while true {
        rest = rest.drop { $0.isWhitespace || $0 == "/" }
        let name = rest.prefix { !$0.isWhitespace && $0 != "=" && $0 != "/" }
        if name.isEmpty { return found }
        rest = rest.dropFirst(name.count).drop(while: \.isWhitespace)
        var value = Substring()
        if rest.first == "=" {
            rest = rest.dropFirst().drop(while: \.isWhitespace)
            if let quote = rest.first, quote == "\"" || quote == "'" {
                value = rest.dropFirst().prefix { $0 != quote }
                rest = rest.dropFirst(value.count + 2)
            } else {
                value = rest.prefix { !$0.isWhitespace }
                rest = rest.dropFirst(value.count)
            }
        }
        found[name.lowercased()] = String(value)
    }
}
