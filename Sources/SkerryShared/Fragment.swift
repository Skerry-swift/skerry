/// A typed link target inside a page: a heading `id`. Declare each once,
///
///     extension Fragment {
///         static let installation = Fragment("installation", aliases: ["install"])
///     }
///
/// then use it on the heading (`Heading("Installation", id: .installation)`) and in links
/// (`Link(to: .post(slug: "hello"), fragment: .installation)`). Aliases are old ids kept
/// after a rename, so existing deep links still land on the heading.
public struct Fragment: Hashable, Sendable {
    public let id: String
    public let aliases: [String]

    public init(_ id: String, aliases: [String] = []) {
        for value in [id] + aliases {
            precondition(Fragment.isValidID(value), "Fragment id must be letters, digits, - or _, got \(value)")
        }
        self.id = id
        self.aliases = aliases
    }

    package static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.unicodeScalars.allSatisfy { $0.properties.isAlphabetic || ("0"..."9").contains($0) || $0 == "-" || $0 == "_" }
    }
}

/// Anything a heading `id` can come from: a page type's `Anchors` enum, or a site-wide
/// `Fragment` for anchors shared across pages.
public protocol AnchorID: Sendable {
    var id: String { get }
    /// Old ids kept after a rename.
    var aliases: [String] { get }
}

extension Fragment: AnchorID {}

/// A page type's heading ids, declared as `enum Anchors: String, PageAnchor { case installation }`.
/// Links name them with the page type, `fragment: PostPage.Anchors.installation`, and the
/// build checks that the route resolves to that page type.
public protocol PageAnchor: AnchorID, RawRepresentable, CaseIterable where RawValue == String {}

public extension PageAnchor {
    var id: String { rawValue }
    var aliases: [String] { [] }
}

/// The `Anchors` of a page with no linkable headings.
public enum NoAnchors: String, PageAnchor {
    case _none
}
