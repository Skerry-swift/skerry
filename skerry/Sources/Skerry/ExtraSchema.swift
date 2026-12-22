import Foundation

// Extra JSON-LD nodes a page adds to its one `@graph` with `PageMeta(extraSchema:)`
// (DESIGN.md, Generated schema.org types). `PageKind` stays the primary API; these cover
// what it does not, starting with a project's own page: `SoftwareSourceCode`,
// `SoftwareApplication` and `FAQPage`. They are hand-written until the generated
// `Schema.*` module lands, and that module's types can conform to `SchemaNode` too.

/// A node a page adds to its JSON-LD `@graph`. Every node has an `@id` on the page, so other
/// nodes can refer to it with ``SchemaReference/node(_:)``.
public protocol SchemaNode: Sendable {
    /// The node's `@id` as a fragment of the page URL, without `#`, such as `software`.
    var id: String { get }
    /// The node as JSON-LD, with `@type` first.
    func jsonLD(in context: SchemaContext) -> JSON
}

/// Where a node is being written: the URLs it needs to build `@id`s and absolute links.
public struct SchemaContext: Sendable {
    /// The site's origin, without a trailing slash.
    public let baseURL: String
    /// The page's absolute URL, or the home page for pages without a URL of their own.
    public let pageURL: String

    /// An `@id` on this page: `https://example.com/about/#software`.
    public func id(_ fragment: String) -> String {
        pageURL + "#" + fragment
    }

    /// Resolves a root-relative URL against the site.
    public func absolute(_ url: String) -> String {
        url.hasPrefix("/") ? baseURL + url : url
    }

    /// `{"@id": …}` for a reference.
    public func ref(_ reference: SchemaReference) -> JSON {
        let id: String = switch reference {
        case .website: baseURL + "/#website"
        case .publisher: baseURL + "/#publisher"
        case .webPage: pageURL + "#webpage"
        case .node(let fragment): self.id(fragment)
        case .id(let absolute): absolute
        }
        return .object([("@id", .string(id))])
    }
}

/// A link to another node in the page's graph, so extra nodes never spell the framework's
/// `@id`s by hand.
public enum SchemaReference: Sendable, Hashable {
    /// The site's `WebSite` node.
    case website
    /// The site's publisher (`Organization` or `Person`).
    case publisher
    /// The page's own `WebPage` node.
    case webPage
    /// Another extra node on this page, by its `id`.
    case node(String)
    /// Any other absolute `@id` in the page's graph, such as an article's `…/#article`.
    /// References must resolve on the page; the build checks.
    case id(String)
}

extension JSONObject {
    /// A node with `@type` and `@id` first.
    init(type: String, id: String) {
        self.init()
        set("@type", type)
        set("@id", id)
    }

    /// One value as a string, several as an array, none as nothing.
    mutating func set(_ key: String, _ values: [String]) {
        if values.count == 1 { set(key, values[0]) }
        if values.count > 1 { set(key, .array(values.map(JSON.string))) }
    }
}

// MARK: - Software

/// A project's source code: its repository, language and license. Link it to the
/// ``SoftwareApplication`` it builds with `targetProduct: .node("app")`.
public struct SoftwareSourceCode: SchemaNode {
    public var id: String
    public var name: String
    public var description: String?
    /// The repository's web URL, such as `https://github.com/owner/name`.
    public var codeRepository: String
    public var programmingLanguage: String?
    /// What the code runs on, such as `Swift 6.4`.
    public var runtimePlatform: String?
    /// A URL to the license, such as `https://opensource.org/license/apache-2-0`.
    public var license: String?
    /// The project's home page. Defaults to the page itself.
    public var url: String?
    public var keywords: [String]
    public var author: SchemaReference?
    public var publisher: SchemaReference?
    public var targetProduct: SchemaReference?

    public init(
        id: String = "software",
        name: String,
        description: String? = nil,
        codeRepository: String,
        programmingLanguage: String? = nil,
        runtimePlatform: String? = nil,
        license: String? = nil,
        url: String? = nil,
        keywords: [String] = [],
        author: SchemaReference? = nil,
        publisher: SchemaReference? = .publisher,
        targetProduct: SchemaReference? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.codeRepository = codeRepository
        self.programmingLanguage = programmingLanguage
        self.runtimePlatform = runtimePlatform
        self.license = license
        self.url = url
        self.keywords = keywords
        self.author = author
        self.publisher = publisher
        self.targetProduct = targetProduct
    }

    public func jsonLD(in context: SchemaContext) -> JSON {
        var node = JSONObject(type: "SoftwareSourceCode", id: context.id(id))
        node.set("name", name)
        node.set("description", description)
        node.set("url", context.absolute(url ?? context.pageURL))
        node.set("codeRepository", codeRepository)
        node.set("programmingLanguage", programmingLanguage)
        node.set("runtimePlatform", runtimePlatform)
        node.set("license", license)
        node.set("keywords", keywords)
        node.set("author", author.map(context.ref))
        node.set("publisher", publisher.map(context.ref))
        node.set("targetProduct", targetProduct.map(context.ref))
        return node.json
    }
}

/// An app or tool people install or use. Google's software-app rich result also needs an
/// offer with a price and a rating or review; the validator warns when they are missing.
public struct SoftwareApplication: SchemaNode {
    public var id: String
    public var name: String
    public var description: String?
    /// A schema.org category such as `DeveloperApplication` or `GameApplication`.
    public var applicationCategory: String?
    public var operatingSystem: String?
    public var softwareVersion: String?
    public var downloadURL: String?
    public var url: String?
    public var offer: Offer?
    public var rating: AggregateRating?
    public var publisher: SchemaReference?

    public init(
        id: String = "app",
        name: String,
        description: String? = nil,
        applicationCategory: String? = nil,
        operatingSystem: String? = nil,
        softwareVersion: String? = nil,
        downloadURL: String? = nil,
        url: String? = nil,
        offer: Offer? = nil,
        rating: AggregateRating? = nil,
        publisher: SchemaReference? = .publisher
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.applicationCategory = applicationCategory
        self.operatingSystem = operatingSystem
        self.softwareVersion = softwareVersion
        self.downloadURL = downloadURL
        self.url = url
        self.offer = offer
        self.rating = rating
        self.publisher = publisher
    }

    public func jsonLD(in context: SchemaContext) -> JSON {
        var node = JSONObject(type: "SoftwareApplication", id: context.id(id))
        node.set("name", name)
        node.set("description", description)
        node.set("url", context.absolute(url ?? context.pageURL))
        node.set("applicationCategory", applicationCategory)
        node.set("operatingSystem", operatingSystem)
        node.set("softwareVersion", softwareVersion)
        node.set("downloadUrl", downloadURL.map(context.absolute))
        node.set("offers", offer?.json)
        if let rating {
            var r = JSONObject()
            r.set("@type", "AggregateRating")
            r.set("ratingValue", .double(rating.value))
            r.set("ratingCount", .int(rating.count))
            r.set("bestRating", .double(rating.best))
            r.set("worstRating", .double(rating.worst))
            node.set("aggregateRating", r.json)
        }
        node.set("publisher", publisher.map(context.ref))
        return node.json
    }
}

/// A price for a ``SoftwareApplication``. Free software is `Offer.free`.
public struct Offer: Sendable {
    public var price: Decimal
    /// ISO 4217, such as `USD`.
    public var currency: String

    public init(price: Decimal, currency: String) {
        self.price = price
        self.currency = currency
    }

    public static var free: Offer { Offer(price: 0, currency: "USD") }

    var json: JSON {
        .object([("@type", "Offer"), ("price", .string("\(price)")), ("priceCurrency", .string(currency))])
    }
}

// MARK: - FAQ

/// Questions and answers shown on the page. Google shows FAQ rich results only for
/// well-known government and health sites, but the markup is still valid for every site.
/// The questions must be visible on the page.
public struct FAQPage: SchemaNode {
    public var id: String
    public var questions: [Question]

    public init(id: String = "faq", _ questions: [Question]) {
        precondition(!questions.isEmpty, "FAQPage needs at least one Question")
        self.id = id
        self.questions = questions
    }

    public func jsonLD(in context: SchemaContext) -> JSON {
        var node = JSONObject(type: "FAQPage", id: context.id(id))
        node.set("url", context.pageURL)
        node.set("isPartOf", context.ref(.website))
        node.set("mainEntity", .array(questions.map(\.json)))
        return node.json
    }
}

/// One question on an ``FAQPage``, with its accepted answer.
public struct Question: Sendable {
    public var name: String
    public var answer: Answer

    public init(_ name: String, answer: String) {
        self.name = name
        self.answer = Answer(answer)
    }

    var json: JSON {
        .object([("@type", "Question"), ("name", .string(name)), ("acceptedAnswer", answer.json)])
    }
}

/// The text of an answer. Google allows a few basic HTML tags in it; plain text is safest.
public struct Answer: Sendable {
    public var text: String

    public init(_ text: String) {
        self.text = text
    }

    var json: JSON {
        .object([("@type", "Answer"), ("text", .string(text))])
    }
}
