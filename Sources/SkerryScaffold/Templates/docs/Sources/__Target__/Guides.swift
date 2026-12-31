import Foundation
import Skerry
import SkerryContent

/// What the lines between the `---` at the top of a documentation page hold.
struct Guide: Decodable, Sendable {
    let title: String
    let description: String
    /// The sidebar group it is listed under.
    let group: GuideGroup
    /// Its place in the group.
    let order: Int
    /// When the text last changed. Shown on the page and listed in the sitemap.
    let updated: Date
}

/// The sidebar's groups, in order.
enum GuideGroup: String, Decodable, CaseIterable, Sendable {
    case start, guides, reference

    var title: String {
        switch self {
        case .start: "Start here"
        case .guides: "Guides"
        case .reference: "Reference"
        }
    }
}

/// The Markdown files in `Content/docs/`. Add one and it gets a page and a sidebar entry.
/// Its file name is its address.
let guides = Collection<Guide>(loader: .files("docs/*.md", in: .module))

/// In reading order.
func orderedGuides() async throws -> [Entry<Guide>] {
    let all = try await guides.entries()
    return GuideGroup.allCases.flatMap { group in
        all.filter { $0.group == group }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }
}
