import Foundation
import Skerry

/// Part of an on-demand page that follows its data while the page is open:
///
///     Live(Tag.comments(post.id)) {
///         CommentList(comments)
///     }
///
/// The content is ordinary page content, complete without JavaScript. When something calls
/// `cache.invalidate(Tag.comments(post.id))`, as an action does after it saves, the server
/// renders the page again and sends its live parts that changed to every browser showing it.
/// Loading, middleware and access rules all run again, so a browser never gets what a reload
/// would not show it.
///
/// Set `site.live` to turn the stream on. A form can't be inside, since an update would throw
/// away what someone is typing; put it next to the live part.
public struct Live<Content: HTML>: HTML {
    let tags: [any CacheTag]
    let isAnnounced: Bool
    let content: Content

    /// - Parameters:
    ///   - tags: what the content depends on: the tags to invalidate when it changes.
    ///   - announced: has screen readers read each update out, once they finish what they are
    ///     saying. For short, important text, such as a status; a busy list would never stop
    ///     talking.
    public init(_ tags: any CacheTag..., announced: Bool = false, @HTMLBuilder content: () -> Content) {
        precondition(!tags.isEmpty, "Live needs at least one tag, to know when to update")
        self.tags = tags
        self.isAnnounced = announced
        self.content = content()
    }

    public var body: some HTML {
        let keys = Set(tags.map(\.cacheKey))
        let name = "sk-live-" + SHA256.hex(Array(keys.sorted().joined(separator: "\n").utf8)).prefix(8)
        let id = PageRendering.uniqueID(name)
        let html = LiveNesting.$isInside.withValue(true) { content.render() }
        let region = LiveRegion(id: id, tags: keys, html: html)
        report(html)
        PageRendering.record(region)
        // Without the setting there is no stream to open, and the page stays as it is.
        let stream = PageRendering.siteExtension(LiveUpdates.self) == nil ? nil
            : PageRendering.currentPath.map { PageRendering.href(LiveUpdates.path + $0) }
        return Group {
            div(
                .id(id), .custom(name: "data-sk-live", value: stream ?? ""), .custom(name: "data-sk-v", value: region.version)
            ) { RawHTML(unsafe: html) }
                .attributes(.custom(name: "aria-live", value: "polite"), when: isAnnounced)
            if stream != nil { InlineScript(LiveScript.script) }
        }
    }

    private func report(_ html: String) {
        guard PageRendering.stage != nil else { return }
        if LiveNesting.isInside {
            PageRendering.problem("has a Live inside a Live; the outer one already updates everything in it")
        }
        if PageRendering.request == nil {
            PageRendering.problem("renders Live, but it is prerendered, so there is no server to follow; make it an OnDemandPage, and keep it fast with context.cache.set(…)")
        } else if PageRendering.siteExtension(LiveUpdates.self) == nil {
            PageRendering.problem("renders Live, but the site has no live updates; set site.live = LiveUpdates()")
        }
        if html.contains("<form") {
            PageRendering.problem("has a form inside Live, where an update would throw away what someone is typing; put the form outside it")
        }
    }
}

extension Live: Sendable where Content: Sendable {}

enum LiveNesting {
    @TaskLocal static var isInside = false
}

/// What a page recorded about one `Live`.
struct LiveRegion: Sendable, Equatable {
    let id: String
    let tags: Set<String>
    let html: String
    /// Changes when the content does.
    let version: String

    init(id: String, tags: Set<String>, html: String) {
        self.id = id
        self.tags = tags
        self.html = html
        self.version = String(SHA256.hex(Array(html.utf8)).prefix(16))
    }
}
