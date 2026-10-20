import SwiftAstroShared

// `Route` itself is generated from routes.manifest. History stays in Swift, since its
// entries map captures to cases with closures.
extension Route {
    /// The site used to live under /blog/, and once ran a promo page.
    public static let history: [RouteChange] = [
        .renamed(from: "/blog/:slug") { .post(slug: $0["slug"]) },
        .removed("/promo", redirectTo: .home),
    ]
}
