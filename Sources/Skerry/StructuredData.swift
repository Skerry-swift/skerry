import Foundation

// Typed schema.org page kinds (DESIGN.md, Worked example: structured data). The kind is a
// sum type, so properties exist only where schema.org and Google's rich results use them:
// `rating` lives on `.game`, steps on `.howTo`, and an exhaustive switch in `JSONLDGraph`
// decides what every kind emits.

/// What a page is, for its JSON-LD `@graph` and `og:type`.
public enum PageKind<Route: Routable>: Sendable {
    /// A plain `WebPage`.
    case website
    /// An `Article` or `BlogPosting`.
    case article(ArticleInfo)
    /// A `CollectionPage` whose `mainEntity` is an `ItemList` of routes.
    case collection([CollectionItem<Route>])
    /// A `ProfilePage` about a `Person`.
    case profile(Person)
    /// A `VideoGame`, the one kind that can carry an `AggregateRating`.
    case game(GameInfo)
    /// A `DiscussionForumPosting`.
    case discussion(ForumThread)
    /// A `HowTo` with ordered steps.
    case howTo(steps: [HowToStep])

    /// Shorthand for the common article case.
    public static func article(
        headline: String, published: Date, modified: Date? = nil,
        author: Person? = nil, style: ArticleInfo.Style = .blogPosting
    ) -> Self {
        .article(ArticleInfo(headline: headline, published: published, modified: modified, author: author, style: style))
    }
}

public struct ArticleInfo: Sendable {
    public enum Style: String, Sendable {
        case article = "Article"
        case blogPosting = "BlogPosting"
        case newsArticle = "NewsArticle"
    }

    public var headline: String
    public var published: Date
    public var modified: Date?
    /// Defaults to the site's publisher when it is a person.
    public var author: Person?
    public var style: Style

    public init(headline: String, published: Date, modified: Date? = nil, author: Person? = nil, style: Style = .blogPosting) {
        self.headline = headline
        self.published = published
        self.modified = modified
        self.author = author
        self.style = style
    }
}

public struct Person: Sendable {
    public var name: String
    public var url: String?
    public var jobTitle: String?
    public var description: String?
    public var sameAs: [String]

    public init(name: String, url: String? = nil, jobTitle: String? = nil, description: String? = nil, sameAs: [String] = []) {
        self.name = name
        self.url = url
        self.jobTitle = jobTitle
        self.description = description
        self.sameAs = sameAs
    }
}

public struct CollectionItem<Route: Routable>: Sendable {
    public var route: Route
    public var name: String

    public init(_ route: Route, name: String) {
        self.route = route
        self.name = name
    }
}

public struct GameInfo: Sendable {
    public var name: String
    public var genre: String?
    public var platforms: [String]
    public var rating: AggregateRating?

    public init(name: String, genre: String? = nil, platforms: [String] = [], rating: AggregateRating? = nil) {
        self.name = name
        self.genre = genre
        self.platforms = platforms
        self.rating = rating
    }
}

/// A review summary. `count` is required: a rating without a count is not valid for rich results.
public struct AggregateRating: Sendable {
    public var value: Double
    public var count: Int
    public var best: Double
    public var worst: Double

    public init(value: Double, count: Int, best: Double = 5, worst: Double = 1) {
        precondition(count > 0, "AggregateRating needs at least one rating")
        precondition((worst...best).contains(value), "AggregateRating value \(value) is outside \(worst)...\(best)")
        self.value = value
        self.count = count
        self.best = best
        self.worst = worst
    }
}

public struct ForumThread: Sendable {
    public var headline: String
    public var author: Person
    public var published: Date
    public var text: String?
    public var commentCount: Int

    public init(headline: String, author: Person, published: Date, text: String? = nil, commentCount: Int = 0) {
        self.headline = headline
        self.author = author
        self.published = published
        self.text = text
        self.commentCount = commentCount
    }
}

public struct HowToStep: Sendable {
    public var name: String
    public var text: String

    public init(name: String, text: String) {
        self.name = name
        self.text = text
    }
}

/// Who publishes the site: the `publisher` of every page and the default article author
/// when it is a person.
public enum Publisher: Sendable {
    case organization(name: String, logo: String? = nil, sameAs: [String] = [])
    case person(Person)

    var name: String {
        switch self {
        case .organization(let name, _, _): name
        case .person(let person): person.name
        }
    }
}

/// Builds one JSON-LD `@graph` per page: the `WebSite`, its publisher, the page node and
/// the page kind's main entity, linked by `@id`.
struct JSONLDGraph<Route: Routable> {
    let site: Site<Route>
    let meta: PageMeta<Route>
    /// Absolute URL of the page, or nil for status pages.
    let pageURL: String?
    /// The page's breadcrumb trail; a `BreadcrumbList` needs at least two steps.
    var breadcrumbs: [Breadcrumb] = []

    /// The page's indexable videos, known once it has rendered.
    var videos: [VideoListing] = []

    private func videoNodes(pageURL: String) -> [JSON] {
        videos.enumerated().map { index, video in
            var node = JSONObject()
            node.set("@type", "VideoObject")
            node.set("@id", pageURL + "#video-\(index + 1)")
            node.set("name", video.title)
            node.set("description", video.description)
            node.set("thumbnailUrl", site.baseURL + video.thumbnailPath)
            node.set("contentUrl", site.baseURL + video.path)
            node.set("uploadDate", ISODate.timestamp(video.uploaded))
            if let duration = video.duration { node.set("duration", "PT\(duration)S") }
            return node.json
        }
    }

    func build() -> JSON {
        let siteURL = site.baseURL + "/"
        let websiteID = siteURL + "#website"
        let publisherID = siteURL + "#publisher"
        var nodes: [JSON] = []

        var website = JSONObject()
        website.set("@type", "WebSite")
        website.set("@id", websiteID)
        website.set("url", siteURL)
        website.set("name", site.name)
        website.set("description", site.description)
        website.set("inLanguage", site.language)
        website.set("publisher", ref(publisherID))
        nodes.append(website.json)
        nodes.append(publisherNode(id: publisherID))

        guard let pageURL else { return graph(nodes + extraNodes(pageURL: siteURL)) }
        let pageID = pageURL + "#webpage"
        var page = JSONObject()
        page.set("@id", pageID)
        page.set("url", pageURL)
        page.set("name", meta.title)
        page.set("description", meta.description)
        page.set("isPartOf", ref(websiteID))
        page.set("inLanguage", site.language)
        if let image = meta.image {
            page.set("primaryImageOfPage", imageObject(image))
        }
        let breadcrumbID = pageURL + "#breadcrumb"
        if breadcrumbs.count > 1 {
            page.set("breadcrumb", ref(breadcrumbID))
        }

        switch meta.kind {
        case .website:
            page.set("@type", "WebPage")
            nodes.append(page.json.withTypeFirst())

        case .article(let info):
            let articleID = pageURL + "#article"
            page.set("@type", "WebPage")
            page.set("mainEntity", ref(articleID))
            var article = JSONObject()
            article.set("@type", info.style.rawValue)
            article.set("@id", articleID)
            article.set("headline", info.headline)
            article.set("description", meta.description)
            article.set("datePublished", ISODate.timestamp(info.published))
            article.set("dateModified", ISODate.timestamp(info.modified ?? info.published))
            article.set("author", author(info.author, publisherID: publisherID))
            article.set("publisher", ref(publisherID))
            article.set("mainEntityOfPage", ref(pageID))
            article.set("inLanguage", site.language)
            if let image = meta.image { article.set("image", .string(absolute(image.url))) }
            nodes.append(page.json.withTypeFirst())
            nodes.append(article.json)

        case .collection(let items):
            page.set("@type", "CollectionPage")
            var list = JSONObject()
            list.set("@type", "ItemList")
            list.set("numberOfItems", .int(items.count))
            list.set("itemListElement", .array(items.enumerated().map { index, item in
                var element = JSONObject()
                element.set("@type", "ListItem")
                element.set("position", .int(index + 1))
                element.set("url", site.baseURL + item.route.path)
                element.set("name", item.name)
                return element.json
            }))
            page.set("mainEntity", list.json)
            nodes.append(page.json.withTypeFirst())

        case .profile(let person):
            let personID = pageURL + "#person"
            page.set("@type", "ProfilePage")
            page.set("mainEntity", ref(personID))
            nodes.append(page.json.withTypeFirst())
            nodes.append(personNode(person, id: personID))

        case .game(let game):
            let gameID = pageURL + "#game"
            page.set("@type", "WebPage")
            page.set("mainEntity", ref(gameID))
            var node = JSONObject()
            node.set("@type", "VideoGame")
            node.set("@id", gameID)
            node.set("name", game.name)
            node.set("description", meta.description)
            node.set("url", pageURL)
            node.set("genre", game.genre)
            if !game.platforms.isEmpty { node.set("gamePlatform", .array(game.platforms.map(JSON.string))) }
            if let rating = game.rating {
                var r = JSONObject()
                r.set("@type", "AggregateRating")
                r.set("ratingValue", .double(rating.value))
                r.set("ratingCount", .int(rating.count))
                r.set("bestRating", .double(rating.best))
                r.set("worstRating", .double(rating.worst))
                node.set("aggregateRating", r.json)
            }
            nodes.append(page.json.withTypeFirst())
            nodes.append(node.json)

        case .discussion(let thread):
            let postID = pageURL + "#posting"
            page.set("@type", "WebPage")
            page.set("mainEntity", ref(postID))
            var post = JSONObject()
            post.set("@type", "DiscussionForumPosting")
            post.set("@id", postID)
            post.set("headline", thread.headline)
            post.set("text", thread.text)
            post.set("url", pageURL)
            post.set("datePublished", ISODate.timestamp(thread.published))
            post.set("author", personNode(thread.author, id: nil))
            post.set("commentCount", .int(thread.commentCount))
            nodes.append(page.json.withTypeFirst())
            nodes.append(post.json)

        case .howTo(let steps):
            let howToID = pageURL + "#howto"
            page.set("@type", "WebPage")
            page.set("mainEntity", ref(howToID))
            var howTo = JSONObject()
            howTo.set("@type", "HowTo")
            howTo.set("@id", howToID)
            howTo.set("name", meta.title)
            howTo.set("description", meta.description)
            howTo.set("step", .array(steps.enumerated().map { index, step in
                var s = JSONObject()
                s.set("@type", "HowToStep")
                s.set("position", .int(index + 1))
                s.set("name", step.name)
                s.set("text", step.text)
                return s.json
            }))
            nodes.append(page.json.withTypeFirst())
            nodes.append(howTo.json)
        }
        if breadcrumbs.count > 1 {
            var list = JSONObject()
            list.set("@type", "BreadcrumbList")
            list.set("@id", breadcrumbID)
            list.set("itemListElement", .array(breadcrumbs.enumerated().map { index, crumb in
                var element = JSONObject()
                element.set("@type", "ListItem")
                element.set("position", .int(index + 1))
                element.set("name", crumb.name)
                element.set("item", site.baseURL + crumb.path)
                return element.json
            }))
            nodes.append(list.json)
        }
        return graph(nodes + videoNodes(pageURL: pageURL) + extraNodes(pageURL: pageURL))
    }

    /// The page's `extraSchema` nodes.
    private func extraNodes(pageURL: String) -> [JSON] {
        let context = SchemaContext(baseURL: site.baseURL, pageURL: pageURL)
        return meta.extraSchema.map { $0.jsonLD(in: context).withTypeFirst() }
    }

    /// Problems a graph would carry: two top-level nodes with one `@id`, or a reference to
    /// an `@id` no node has. The build fails on them, as `SchemaOrgValidator` would.
    static func problems(in graph: JSON) -> [String] {
        guard case .object(let root) = graph, case .array(let nodes)? = root.first(where: { $0.0 == "@graph" })?.1 else { return [] }
        var ids: [String: Int] = [:]
        var references: [String] = []
        func collectReferences(_ value: JSON) {
            switch value {
            case .object(let pairs):
                if pairs.count == 1, pairs[0].0 == "@id", case .string(let id) = pairs[0].1 { references.append(id); return }
                for (_, child) in pairs { collectReferences(child) }
            case .array(let items): items.forEach(collectReferences)
            default: break
            }
        }
        for node in nodes {
            guard case .object(let pairs) = node else { continue }
            if case .string(let id)? = pairs.first(where: { $0.0 == "@id" })?.1 { ids[id, default: 0] += 1 }
            for (key, value) in pairs where key != "@id" { collectReferences(value) }
        }
        var problems = ids.filter { $0.value > 1 }.keys.sorted().map {
            "two JSON-LD nodes have the @id \($0); give the PageMeta(extraSchema:) node another id"
        }
        problems += Set(references).subtracting(ids.keys).sorted().map {
            "a JSON-LD reference to \($0) does not resolve; no node on the page has that @id"
        }
        return problems
    }

    private func graph(_ nodes: [JSON]) -> JSON {
        .object([("@context", "https://schema.org"), ("@graph", .array(nodes))])
    }

    private func ref(_ id: String) -> JSON {
        .object([("@id", .string(id))])
    }

    private func absolute(_ url: String) -> String {
        url.hasPrefix("/") ? site.baseURL + url : url
    }

    private func imageObject(_ image: SocialImage) -> JSON {
        var node = JSONObject()
        node.set("@type", "ImageObject")
        node.set("url", absolute(image.url))
        if let width = image.width { node.set("width", .int(width)) }
        if let height = image.height { node.set("height", .int(height)) }
        return node.json
    }

    private func publisherNode(id: String) -> JSON {
        switch site.publisher {
        case .organization(let name, let logo, let sameAs):
            var node = JSONObject()
            node.set("@type", "Organization")
            node.set("@id", id)
            node.set("name", name)
            node.set("url", site.baseURL + "/")
            if let logo {
                var image = JSONObject()
                image.set("@type", "ImageObject")
                image.set("url", absolute(logo))
                node.set("logo", image.json)
            }
            if !sameAs.isEmpty { node.set("sameAs", .array(sameAs.map(JSON.string))) }
            return node.json
        case .person(let person):
            return personNode(person, id: id)
        }
    }

    private func personNode(_ person: Person, id: String?) -> JSON {
        var node = JSONObject()
        node.set("@type", "Person")
        node.set("@id", id)
        node.set("name", person.name)
        node.set("url", person.url.map(absolute))
        node.set("jobTitle", person.jobTitle)
        node.set("description", person.description)
        if !person.sameAs.isEmpty { node.set("sameAs", .array(person.sameAs.map(JSON.string))) }
        return node.json
    }

    private func author(_ explicit: Person?, publisherID: String) -> JSON {
        if let explicit { return personNode(explicit, id: nil) }
        switch site.publisher {
        case .person: return ref(publisherID)
        case .organization(let name, _, _):
            // Google asks for a person or organization author; fall back to the organization.
            return .object([("@type", "Organization"), ("name", .string(name)), ("url", .string(site.baseURL + "/"))])
        }
    }
}

extension JSON {
    /// Moves `@type` to the front of an object so the output reads naturally.
    func withTypeFirst() -> JSON {
        guard case .object(let pairs) = self, let type = pairs.first(where: { $0.0 == "@type" }) else { return self }
        return .object([type] + pairs.filter { $0.0 != "@type" })
    }
}
