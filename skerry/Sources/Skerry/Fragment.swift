/// A `Link(to:fragment:)` recorded while rendering, for the build's anchor check.
public struct FragmentLink: Sendable {
    public let route: any Routable
    public let id: String
    /// The `Anchors` enum the fragment came from, or nil for a site-wide `Fragment`.
    public let owner: ObjectIdentifier?
    let ownerName: String?

    init(route: any Routable, anchor: some AnchorID) {
        self.route = route
        self.id = anchor.id
        if anchor is any PageAnchor {
            owner = ObjectIdentifier(type(of: anchor))
            ownerName = String(reflecting: type(of: anchor))
        } else {
            owner = nil
            ownerName = nil
        }
    }
}

/// A type-erased heading anchor.
struct AnyAnchor: Sendable, Hashable {
    let id: String
    let aliases: [String]

    init(_ anchor: some AnchorID) {
        id = anchor.id
        aliases = anchor.aliases
    }
}
