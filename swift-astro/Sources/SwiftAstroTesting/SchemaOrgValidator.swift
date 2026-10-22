import Foundation

/// Problems found in a page's JSON-LD.
public struct StructuredDataReport: Sendable, CustomStringConvertible {
    /// Invalid against schema.org or missing a property Google requires.
    public var errors: [String] = []
    /// Missing a property Google recommends.
    public var warnings: [String] = []
    /// Every `@type` seen, for coverage checks.
    public var types: [String] = []

    public var description: String {
        (errors.map { "error: " + $0 } + warnings.map { "warning: " + $0 }).joined(separator: "\n")
    }
}

/// An offline check of JSON-LD against the schema.org vocabulary the framework emits and
/// Google's structured-data requirements for those types. It covers:
///
/// - exactly one `application/ld+json` block, valid JSON, `@context` `https://schema.org`;
/// - every node's `@type` is a known schema.org type and every property is defined for that
///   type or one of its ancestors (the property table below, taken from schema.org);
/// - `@id`s are unique absolute URLs and every `{"@id": …}` reference resolves in the graph;
/// - dates are ISO 8601, URLs are absolute;
/// - Google's required properties per type, and recommended ones as warnings;
/// - for `FAQPage`, that every `mainEntity` is a `Question` with an `acceptedAnswer`.
///
/// The type table is a hand-maintained subset of schema.org, limited to what swift-astro
/// emits; an unknown type fails rather than passes. For a second opinion, paste the output
/// of `dist/` into https://validator.schema.org.
public enum SchemaOrgValidator {
    // MARK: Vocabulary (schema.org, subset)

    static let parents: [String: [String]] = [
        "Thing": [],
        "CreativeWork": ["Thing"],
        "WebSite": ["CreativeWork"],
        "WebPage": ["CreativeWork"],
        "CollectionPage": ["WebPage"],
        "ProfilePage": ["WebPage"],
        "FAQPage": ["WebPage"],
        "Comment": ["CreativeWork"],
        "Question": ["Comment"],
        "Answer": ["Comment"],
        "SoftwareSourceCode": ["CreativeWork"],
        "Article": ["CreativeWork"],
        "BlogPosting": ["SocialMediaPosting"],
        "SocialMediaPosting": ["Article"],
        "NewsArticle": ["Article"],
        "DiscussionForumPosting": ["SocialMediaPosting"],
        "MediaObject": ["CreativeWork"],
        "ImageObject": ["MediaObject"],
        "HowTo": ["CreativeWork"],
        "HowToStep": ["ItemList", "ListItem", "CreativeWork"],
        "SoftwareApplication": ["CreativeWork"],
        "Game": ["CreativeWork"],
        "VideoGame": ["SoftwareApplication", "Game"],
        "Intangible": ["Thing"],
        "ItemList": ["Intangible"],
        "BreadcrumbList": ["ItemList"],
        "ListItem": ["Intangible"],
        "Rating": ["Intangible"],
        "Offer": ["Intangible"],
        "AggregateRating": ["Rating"],
        "Organization": ["Thing"],
        "Person": ["Thing"],
    ]

    static let properties: [String: Set<String>] = [
        "Thing": ["name", "description", "url", "image", "sameAs", "identifier", "alternateName", "mainEntityOfPage",
                  "potentialAction", "subjectOf", "disambiguatingDescription", "additionalType"],
        "CreativeWork": ["headline", "author", "publisher", "datePublished", "dateModified", "dateCreated", "inLanguage",
                         "isPartOf", "hasPart", "about", "mainEntity", "text", "commentCount", "comment", "genre", "keywords",
                         "thumbnailUrl", "aggregateRating", "review", "creator", "copyrightHolder", "copyrightYear", "license",
                         "contributor", "editor", "isAccessibleForFree", "offers", "video", "audio", "wordCount"],
        "WebSite": ["issn"],
        "WebPage": ["breadcrumb", "primaryImageOfPage", "lastReviewed", "significantLink", "relatedLink", "speakable",
                    "reviewedBy", "mainContentOfPage"],
        "Article": ["articleBody", "articleSection", "backstory", "pageStart", "pageEnd", "pagination"],
        "SocialMediaPosting": ["sharedContent"],
        "MediaObject": ["contentUrl", "embedUrl", "width", "height", "encodingFormat", "uploadDate", "duration", "contentSize"],
        "ImageObject": ["caption", "exifData", "representativeOfPage"],
        "HowTo": ["step", "totalTime", "estimatedCost", "supply", "tool", "yield", "prepTime", "performTime"],
        "SoftwareApplication": ["applicationCategory", "applicationSubCategory", "operatingSystem", "softwareVersion",
                                "downloadUrl", "installUrl", "featureList", "releaseNotes", "screenshot",
                                "softwareRequirements", "softwareHelp", "fileSize", "memoryRequirements", "storageRequirements"],
        "SoftwareSourceCode": ["codeRepository", "codeSampleType", "programmingLanguage", "runtimePlatform", "targetProduct"],
        "Comment": ["downvoteCount", "upvoteCount", "parentItem", "sharedContent"],
        "Question": ["acceptedAnswer", "answerCount", "suggestedAnswer", "eduQuestionType"],
        "Answer": ["answerExplanation"],
        "Offer": ["price", "priceCurrency", "availability", "priceValidUntil", "category", "seller", "itemOffered",
                  "eligibleRegion", "validFrom"],
        "Game": ["numberOfPlayers", "gameItem", "characterAttribute", "quest", "gameLocation"],
        "VideoGame": ["gamePlatform", "playMode", "gameServer", "gameTip", "actor", "director", "musicBy", "trailer", "cheatCode"],
        "Intangible": [],
        "ItemList": ["itemListElement", "numberOfItems", "itemListOrder"],
        "BreadcrumbList": [],
        "ListItem": ["position", "item", "nextItem", "previousItem"],
        "Rating": ["ratingValue", "bestRating", "worstRating", "ratingExplanation", "reviewAspect"],
        "AggregateRating": ["ratingCount", "reviewCount", "itemReviewed"],
        "Organization": ["logo", "address", "email", "telephone", "founder", "foundingDate", "legalName", "member",
                         "contactPoint", "brand", "parentOrganization"],
        "Person": ["jobTitle", "givenName", "familyName", "worksFor", "affiliation", "email", "birthDate", "knowsAbout",
                   "alumniOf", "honorificPrefix", "honorificSuffix"],
    ]

    static func allowedProperties(_ type: String) -> Set<String>? {
        guard parents[type] != nil else { return nil }
        var result = properties[type] ?? []
        for parent in parents[type] ?? [] { result.formUnion(allowedProperties(parent) ?? []) }
        return result
    }

    static func isA(_ type: String, _ ancestor: String) -> Bool {
        type == ancestor || (parents[type] ?? []).contains { isA($0, ancestor) }
    }

    static let dateProperties: Set<String> = ["datePublished", "dateModified", "dateCreated", "uploadDate", "lastReviewed"]
    static let urlProperties: Set<String> = ["url", "contentUrl", "embedUrl", "thumbnailUrl", "codeRepository", "downloadUrl", "installUrl"]

    // MARK: Entry points

    /// Extracts the JSON-LD blocks from an HTML document.
    public static func jsonLDBlocks(in html: String) -> [String] {
        let open = "<script type=\"application/ld+json\">"
        var blocks: [String] = []
        var rest = html[...]
        while let start = rest.range(of: open), let end = rest[start.upperBound...].range(of: "</script>") {
            blocks.append(String(rest[start.upperBound..<end.lowerBound]))
            rest = rest[end.upperBound...]
        }
        return blocks
    }

    public static func validate(html: String) -> StructuredDataReport {
        var report = StructuredDataReport()
        let blocks = jsonLDBlocks(in: html)
        guard blocks.count == 1 else {
            report.errors.append("expected exactly one JSON-LD block, found \(blocks.count)")
            return report
        }
        return validate(jsonLD: blocks[0])
    }

    public static func validate(jsonLD: String) -> StructuredDataReport {
        var report = StructuredDataReport()
        guard let object = try? JSONSerialization.jsonObject(with: Data(jsonLD.utf8)) as? [String: Any] else {
            report.errors.append("JSON-LD is not a JSON object")
            return report
        }
        if object["@context"] as? String != "https://schema.org" {
            report.errors.append("@context must be \"https://schema.org\"")
        }
        guard let graph = object["@graph"] as? [[String: Any]], !graph.isEmpty else {
            report.errors.append("expected a non-empty @graph array of objects")
            return report
        }
        var nodesByID: [String: [String: Any]] = [:]
        for node in graph {
            if let id = node["@id"] as? String {
                if nodesByID[id] != nil { report.errors.append("duplicate @id \(id)") }
                nodesByID[id] = node
            }
        }
        for node in graph {
            check(node, path: "@graph", nodes: nodesByID, report: &report, topLevel: true)
        }
        return report
    }

    // MARK: Node checks

    private static func check(_ node: [String: Any], path: String, nodes: [String: [String: Any]], report: inout StructuredDataReport, topLevel: Bool) {
        // A bare reference.
        if node.count == 1, let id = node["@id"] as? String {
            if nodes[id] == nil { report.errors.append("\(path): @id reference \(id) does not resolve in the graph") }
            return
        }
        guard let type = node["@type"] as? String else {
            report.errors.append("\(path): node has no @type")
            return
        }
        report.types.append(type)
        let where_ = "\(path) (\(type))"
        guard let allowed = allowedProperties(type) else {
            report.errors.append("\(where_): unknown schema.org type \(type)")
            return
        }
        if let id = node["@id"] as? String, !isAbsoluteURL(id) {
            report.errors.append("\(where_): @id \(id) is not an absolute URL")
        }
        if topLevel && node["@id"] == nil {
            report.errors.append("\(where_): top-level graph nodes need an @id")
        }
        for (key, value) in node where !key.hasPrefix("@") {
            if !allowed.contains(key) {
                report.errors.append("\(where_): \(key) is not a property of \(type)")
            }
            if dateProperties.contains(key) {
                if let string = value as? String, isISO8601(string) {} else {
                    report.errors.append("\(where_): \(key) must be an ISO 8601 date, got \(value)")
                }
            }
            if urlProperties.contains(key) {
                if let string = value as? String, isAbsoluteURL(string) {} else {
                    report.errors.append("\(where_): \(key) must be an absolute URL, got \(value)")
                }
            }
            if key == "sameAs", let list = value as? [String], let bad = list.first(where: { !isAbsoluteURL($0) }) {
                report.errors.append("\(where_): sameAs entry \(bad) is not an absolute URL")
            }
            let children: [Any] = (value as? [Any]) ?? [value]
            for child in children {
                if let object = child as? [String: Any] {
                    check(object, path: "\(path).\(key)", nodes: nodes, report: &report, topLevel: false)
                }
            }
        }
        googleRules(type: type, node: node, where_: where_, nodes: nodes, report: &report)
    }

    private static func resolve(_ value: Any?, nodes: [String: [String: Any]]) -> [String: Any]? {
        guard let object = value as? [String: Any] else { return nil }
        if object.count == 1, let id = object["@id"] as? String { return nodes[id] }
        return object
    }

    /// Required and recommended properties from Google Search Central's structured data docs
    /// for the types swift-astro emits.
    private static func googleRules(type: String, node: [String: Any], where_: String, nodes: [String: [String: Any]], report: inout StructuredDataReport) {
        func require(_ key: String) {
            if node[key] == nil { report.errors.append("\(where_): Google requires \(key)") }
        }
        func recommend(_ key: String) {
            if node[key] == nil { report.warnings.append("\(where_): Google recommends \(key)") }
        }
        func requireNamedAuthor() {
            let authors: [Any] = (node["author"] as? [Any]) ?? (node["author"].map { [$0] } ?? [])
            if authors.isEmpty { report.errors.append("\(where_): Google requires author") }
            for author in authors {
                guard let resolved = resolve(author, nodes: nodes), let authorType = resolved["@type"] as? String,
                      isA(authorType, "Person") || isA(authorType, "Organization"), resolved["name"] is String else {
                    report.errors.append("\(where_): author must be a Person or Organization with a name")
                    continue
                }
            }
        }

        if isA(type, "DiscussionForumPosting") {
            requireNamedAuthor()
            require("datePublished")
            if node["text"] == nil && node["image"] == nil && node["video"] == nil {
                report.errors.append("\(where_): Google requires text, image or video")
            }
        } else if isA(type, "Article") {
            require("headline")
            requireNamedAuthor()
            require("datePublished")
            recommend("dateModified")
            recommend("image")
            if let headline = node["headline"] as? String, headline.count > 110 {
                report.warnings.append("\(where_): headline is over 110 characters")
            }
        }
        if type == "VideoGame" || type == "SoftwareApplication" {
            require("name")
            if let rating = node["aggregateRating"] as? [String: Any] {
                if rating["ratingValue"] == nil { report.errors.append("\(where_): aggregateRating needs ratingValue") }
                if rating["ratingCount"] == nil && rating["reviewCount"] == nil {
                    report.errors.append("\(where_): aggregateRating needs ratingCount or reviewCount")
                }
            }
        }
        if type == "SoftwareApplication" {
            // Google's software-app rich result needs both; the markup is valid without them.
            if (resolve(node["offers"], nodes: nodes))?["price"] == nil {
                report.warnings.append("\(where_): Google needs offers with a price for a software app rich result")
            }
            if node["aggregateRating"] == nil && node["review"] == nil {
                report.warnings.append("\(where_): Google needs aggregateRating or review for a software app rich result")
            }
        }
        if type == "Offer" {
            require("price")
            if node["price"] != nil { require("priceCurrency") }
        }
        if type == "FAQPage" {
            let questions = (node["mainEntity"] as? [Any]) ?? (node["mainEntity"].map { [$0] } ?? [])
            if questions.isEmpty { report.errors.append("\(where_): FAQPage needs mainEntity with at least one Question") }
            for question in questions where (resolve(question, nodes: nodes)?["@type"] as? String) != "Question" {
                report.errors.append("\(where_): every FAQPage mainEntity must be a Question")
                break
            }
        }
        if type == "Question" {
            require("name")
            require("acceptedAnswer")
        }
        if type == "Answer" { require("text") }
        if type == "SoftwareSourceCode" {
            require("name")
            recommend("codeRepository")
        }
        if type == "ListItem" {
            require("position")
            if node["url"] == nil && node["item"] == nil { report.errors.append("\(where_): ListItem needs url or item") }
        }
        if type == "HowTo" {
            require("name")
            if (node["step"] as? [Any])?.isEmpty ?? true { report.errors.append("\(where_): HowTo needs at least one step") }
        }
        if type == "HowToStep" { require("text") }
        if type == "BreadcrumbList" {
            // Google: each ListItem needs name and position, and item except the last.
            let items = node["itemListElement"] as? [Any] ?? []
            if items.isEmpty { report.errors.append("\(where_): BreadcrumbList needs itemListElement") }
            for (index, raw) in items.enumerated() {
                let item = resolve(raw, nodes: nodes) ?? [:]
                if item["name"] == nil { report.errors.append("\(where_): breadcrumb \(index + 1) needs name") }
                if item["position"] as? Int != index + 1 { report.errors.append("\(where_): breadcrumb positions must count from 1 in order") }
                if item["item"] == nil && index < items.count - 1 { report.errors.append("\(where_): breadcrumb \(index + 1) needs item") }
            }
        }
        if type == "ProfilePage" {
            guard let entity = resolve(node["mainEntity"], nodes: nodes), let entityType = entity["@type"] as? String,
                  isA(entityType, "Person") || isA(entityType, "Organization"), entity["name"] is String else {
                report.errors.append("\(where_): ProfilePage mainEntity must be a named Person or Organization")
                return
            }
        }
        if type == "Organization" || type == "Person" || type == "WebSite" { require("name") }
        if isA(type, "WebPage") || type == "WebSite" { require("url") }
    }

    static func isAbsoluteURL(_ s: String) -> Bool {
        guard let url = URL(string: s), let scheme = url.scheme, scheme == "https" || scheme == "http" else { return false }
        return url.host != nil
    }

    static func isISO8601(_ s: String) -> Bool {
        let full = ISO8601DateFormatter()
        if full.date(from: s) != nil { return true }
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        return day.date(from: s) != nil
    }
}
