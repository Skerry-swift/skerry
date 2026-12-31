import Elementary
import Skerry

/// When the loader fetches an island's module and mounts it.
public enum IslandTrigger: Sendable, Hashable {
    /// As soon as the loader runs.
    case load
    /// When the browser is first idle.
    case idle
    /// When the island scrolls into view.
    case visible

    var name: String {
        switch self {
        case .load: "load"
        case .idle: "idle"
        case .visible: "visible"
        }
    }
}

/// What a page records for each island it holds, for the build's size report.
struct IslandUse: Sendable {
    let name: String
}

/// A part of the page that a WebAssembly module takes over. The content is the server-rendered
/// HTML, which stays when the browser cannot run the module or the island never loads.
///
/// `name` is the island's export, `island_<name>_mount`. `props` become `data-` attributes,
/// which the island reads from its element.
public struct Island<Content: HTML & Sendable>: HTML, Sendable {
    let name: String
    let trigger: IslandTrigger
    let props: [String: String]
    let content: Content

    public init(_ name: String, on trigger: IslandTrigger = .visible, props: [String: String] = [:], @HTMLBuilder content: () -> Content) {
        self.name = name
        self.trigger = trigger
        self.props = props
        self.content = content()
    }

    public var body: some HTML {
        if let bundle = PageRendering.siteExtension(Islands.self) {
            div(.data("sk-island", value: name), .data("sk-on", value: trigger.name)) {
                content
            }
            .attributes(contentsOf: props.sorted { $0.key < $1.key }.map { .data($0.key, value: $0.value) })
            bundle.script(for: name)
        } else {
            content
            let _ = PageRendering.problem("the island \"\(name)\" needs site.islands")
        }
    }
}
