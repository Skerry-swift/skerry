import Foundation
import Skerry
import Synchronization
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The checks every form post passes before its action runs: a field people never see, a
/// minimum time to fill the form in, and a limit on posts from one address. They need no
/// JavaScript. The request must also come from the site's own page, with the token that
/// page's form carried; that is not adjustable.
public struct Protection: Sendable {
    /// Faster than this is a script.
    let minimumFillTime: Int
    let limit: Int
    let window: Int

    /// Three seconds to fill the form in, and 10 posts in 10 minutes from one address.
    public static let standard = Protection()

    /// Fill time is at least one second, and there is always a rate limit.
    public init(minimumFillTime: Duration = .seconds(3), limit: Int = 10, per window: Duration = .seconds(600)) {
        precondition(minimumFillTime >= .seconds(1), "The minimum fill time cannot be under a second")
        precondition(limit > 0 && window >= .seconds(1), "A rate limit needs a positive limit and window")
        self.minimumFillTime = Int(minimumFillTime.components.seconds)
        self.limit = limit
        self.window = Int(window.components.seconds)
    }
}

/// Why a post was refused before its action ran.
public enum Refusal: Sendable, Equatable {
    /// It came from another site.
    case crossSite
    /// The form's token is missing, does not match the visitor's session, or is too old.
    case expired
    /// The hidden field was filled in.
    case honeypot
    case tooFast
    case rateLimited

    var status: Int { self == .rateLimited ? 429 : 403 }

    /// The error codes a form accepts for them; a filled honeypot and a cross-site post look alike.
    var code: String {
        switch self {
        case .crossSite, .honeypot: "form.refused"
        case .expired: "form.expired"
        case .tooFast: "form.tooFast"
        case .rateLimited: "form.rateLimited"
        }
    }

    var message: String { Self.messages[code]! }

    static let failedCode = "form.failed"
    static let messages = [
        "form.refused": "This form could not be sent.",
        "form.expired": "This form has expired. Please send it again.",
        "form.tooFast": "That was very quick. Please wait a moment and send it again.",
        "form.rateLimited": "Too many attempts. Please try again in a few minutes.",
        failedCode: "Something went wrong. Please try again.",
    ]
}

enum OriginCheck {
    /// Whether the post came from the site itself, from what browsers say about it. A client
    /// that says nothing is left to the token check.
    static func passes(_ request: RequestInfo, baseURL: String) -> Bool {
        // `none` is the person themself, such as reloading the result of a post.
        if let site = request.header("sec-fetch-site"), site != "same-origin", site != "none" { return false }
        guard let origin = request.header("origin") else { return true }
        guard let originHost = host(of: origin) else { return false }  // "null" too
        return originHost == request.header("host")?.lowercased() || originHost == host(of: baseURL)
    }

    /// `host[:port]` of an absolute URL, lowercased, without the scheme's default port.
    private static func host(of url: String) -> String? {
        guard let components = URLComponents(string: url), let host = components.host, let scheme = components.scheme else { return nil }
        guard let port = components.port, port != (scheme == "https" ? 443 : 80) else { return host.lowercased() }
        return "\(host.lowercased()):\(port)"
    }
}

/// Counts posts per action and address, in this process: each server instance has its own.
final class RateLimiter: Sendable {
    /// Beyond this many addresses, the ones seen longest ago are forgotten.
    static let maxKeys = 20_000

    private let posts = Mutex<[String: [Double]]>([:])

    /// Counts a post, and returns whether it is within the limit. Refused posts are not
    /// counted, so waiting out the window is always enough.
    func allows(_ key: String, _ protection: Protection, now: Date) -> Bool {
        let time = now.timeIntervalSince1970
        return posts.withLock { posts in
            var recent = (posts[key] ?? []).filter { $0 > time - Double(protection.window) }
            guard recent.count < protection.limit else {
                posts[key] = recent
                return false
            }
            if posts[key] == nil, posts.count >= Self.maxKeys {
                // Drops half at once, so a flood of addresses does not sort on every post.
                let oldest = posts.sorted { ($0.value.last ?? 0) < ($1.value.last ?? 0) }.prefix(Self.maxKeys / 2)
                for (key, _) in oldest { posts[key] = nil }
            }
            recent.append(time)
            posts[key] = recent
            return true
        }
    }

    /// The address a limit applies to: an IPv4 address, or an IPv6 /64, which is what one
    /// connection usually gets. `trustedProxies` counts the proxies that add to
    /// `X-Forwarded-For`; anything before their entries is the client's own claim.
    static func client(_ request: RequestInfo, trustedProxies: Int) -> String {
        var address = request.clientAddress ?? "unknown"
        if trustedProxies > 0, let forwarded = request.header("x-forwarded-for") {
            let hops = forwarded.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if !hops.isEmpty { address = hops[max(0, hops.count - trustedProxies)] }
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, address, &v6) == 1 else { return address }
        let bytes = withUnsafeBytes(of: &v6) { Array($0) }
        // An IPv4 client on a dual-stack socket: ::ffff:192.0.2.1.
        if bytes[..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF {
            return bytes[12...].map(String.init).joined(separator: ".")
        }
        return bytes[..<8].map { String($0, radix: 16) }.joined(separator: ":") + "::/64"
    }
}
