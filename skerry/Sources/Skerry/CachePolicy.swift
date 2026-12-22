/// How long a page may be reused, overriding the defaults in DESIGN.md's Caching table:
///
///     PageMeta(title: …, description: …).cache(.public(maxAge: .minutes(5)))
///
/// Prerendered pages keep their ETag, so a cached copy is revalidated cheaply when it expires.
public enum CachePolicy: Sendable, Equatable {
    /// Prerendered: `public, max-age=0, must-revalidate`. On demand: `private, no-cache`.
    case `default`
    /// Browsers and CDNs may reuse the page for `maxAge`; CDNs for `sharedMaxAge` when set.
    case `public`(maxAge: CacheAge, sharedMaxAge: CacheAge? = nil)
    /// Only the visitor's browser may reuse the page, for `maxAge`.
    case `private`(maxAge: CacheAge)
    /// Never stored.
    case noStore

    func headerValue(for rendering: Rendering) -> String {
        switch self {
        case .default:
            rendering == .prerender ? "public, max-age=0, must-revalidate" : "private, no-cache"
        case .public(let maxAge, let shared):
            "public, max-age=\(maxAge.seconds)" + (shared.map { ", s-maxage=\($0.seconds)" } ?? "")
        case .private(let maxAge):
            "private, max-age=\(maxAge.seconds)"
        case .noStore:
            "no-store"
        }
    }
}

public struct CacheAge: Sendable, Equatable {
    public let seconds: Int

    public static func seconds(_ n: Int) -> Self { CacheAge(seconds: n) }
    public static func minutes(_ n: Int) -> Self { CacheAge(seconds: n * 60) }
    public static func hours(_ n: Int) -> Self { CacheAge(seconds: n * 3600) }
    public static func days(_ n: Int) -> Self { CacheAge(seconds: n * 86400) }
}

/// How a static host gets the security headers.
public enum StaticHeaders: Sendable {
    /// A `_headers` file (Netlify, Cloudflare Pages). The default.
    case headersFile
    /// For hosts that read no header file: CSP and referrer policy as `<meta>` tags in each
    /// page, no `_headers` file, and the build lists every header it could not apply.
    case metaFallback
}
