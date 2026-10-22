import Foundation
import SwiftAstro

/// PageKind has no SoftwareSourceCode or FAQPage, and PageMeta takes no extra nodes yet
/// (DESIGN.md's `extraSchema:` is not built), so these are written by hand into a second
/// JSON-LD block. They cannot reference the framework's @graph ids except by string.
enum ExtraSchema {
    static func homeGraph(siteURL: String) -> RawHTML {
        let graph: [String: Any] = [
            "@context": "https://schema.org",
            "@graph": [
                [
                    "@type": "SoftwareSourceCode",
                    "@id": siteURL + "/#software",
                    "name": "swift-astro",
                    "description": "A full-stack Swift web framework modeled on Astro: HTML-first, zero JavaScript by default, typed end to end.",
                    "codeRepository": githubURL,
                    "programmingLanguage": "Swift",
                    "runtimePlatform": "Swift 6.4",
                    "url": siteURL + "/",
                    "publisher": ["@id": siteURL + "/#publisher"],
                ],
                [
                    "@type": "FAQPage",
                    "@id": siteURL + "/#faq",
                    "mainEntity": Copy.faqs.map { faq in
                        [
                            "@type": "Question",
                            "name": faq.question,
                            "acceptedAnswer": ["@type": "Answer", "text": faq.answer],
                        ] as [String: Any]
                    },
                ],
            ],
        ]
        let data = try! JSONSerialization.data(withJSONObject: graph, options: [.sortedKeys, .withoutEscapingSlashes])
        let json = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: ">", with: "\\u003e")
            .replacingOccurrences(of: "&", with: "\\u0026")
        return RawHTML(unsafe: "<script type=\"application/ld+json\">\(json)</script>")
    }
}
