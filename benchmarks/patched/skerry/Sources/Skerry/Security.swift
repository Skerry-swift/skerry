/// Per-route security headers generated from what the framework knows about each page
/// (DESIGN.md, Security headers). Authors declare exceptions; the defaults are strict.
public struct SecurityPolicy: Sendable {
    public enum HSTS: Sendable {
        case standard
        /// Adds `preload`. Opt-in, since leaving the preload list is slow.
        case preload
    }

    var imageOrigins: [String] = []
    var hsts: HSTS = .standard
    var allowsPopups = false
    var reportOnly = false
    /// Script hashes for inline scripts (none in phase 1, which ships zero JavaScript).
    var scriptHashes: [String] = []

    public static var strict: Self { SecurityPolicy() }

    public func allowImages(from origin: String) -> Self {
        var copy = self
        copy.imageOrigins.append(origin)
        return copy
    }

    public func hsts(_ mode: HSTS) -> Self {
        var copy = self
        copy.hsts = mode
        return copy
    }

    /// COOP `same-origin-allow-popups`, for OAuth or payment popups.
    public var allowPopups: Self {
        var copy = self
        copy.allowsPopups = true
        return copy
    }

    /// Sends the report-only form of every policy, for rollout.
    public var reportingOnly: Self {
        var copy = self
        copy.reportOnly = true
        return copy
    }

    /// Where the headers will be applied.
    public enum Target: Sendable {
        /// The Hummingbird server, which also serves the report endpoint.
        case server
        /// A static host's header file; no report endpoint exists.
        case staticHost
    }

    /// The report endpoint the server serves and logs.
    public static let reportPath = "/_astro/reports"

    /// Headers for an HTML response.
    public func pageHeaders(stage: Stage, target: Target) -> [(String, String)] {
        var csp = [
            "default-src 'self'",
            "script-src " + (scriptHashes.isEmpty ? "'none'" : scriptHashes.map { "'\($0)'" }.joined(separator: " ")),
            "style-src 'self'",
            "img-src " + (["'self'"] + imageOrigins).joined(separator: " "),
            "object-src 'none'",
            "base-uri 'none'",
            "form-action 'self'",
            "frame-ancestors 'none'",
        ]
        // Upgrading on plain-http development servers would break localhost.
        if stage == .production { csp.append("upgrade-insecure-requests") }
        if target == .server { csp.append("report-to default") }

        var headers: [(String, String)] = []
        let suffix = reportOnly ? "-Report-Only" : ""
        headers.append(("Content-Security-Policy" + suffix, csp.joined(separator: "; ")))
        if stage == .production {
            headers.append(("Strict-Transport-Security", "max-age=63072000; includeSubDomains" + (hsts == .preload ? "; preload" : "")))
        }
        headers.append(("X-Content-Type-Options", "nosniff"))
        headers.append(("Referrer-Policy", "strict-origin-when-cross-origin"))
        headers.append(("Permissions-Policy" + (reportOnly ? "-Report-Only" : ""),
                        "camera=(), microphone=(), geolocation=(), payment=(), usb=(), serial=(), bluetooth=(), hid=(), display-capture=(), browsing-topics=()"))
        headers.append(("X-Frame-Options", "DENY"))
        headers.append(("Cross-Origin-Opener-Policy", allowsPopups ? "same-origin-allow-popups" : "same-origin"))
        headers.append(("Integrity-Policy" + suffix, target == .server
            ? "blocked-destinations=(script), endpoints=(default)"
            : "blocked-destinations=(script)"))
        if target == .server {
            headers.append(("Reporting-Endpoints", "default=\"\(Self.reportPath)\""))
        }
        if stage != .production {
            headers.append(("X-Robots-Tag", "noindex"))
        }
        return headers
    }

    /// Headers for a hashed asset under `/_astro/`.
    public func assetHeaders(stage: Stage) -> [(String, String)] {
        var headers = [
            ("Cache-Control", "public, max-age=31536000, immutable"),
            ("X-Content-Type-Options", "nosniff"),
            ("Cross-Origin-Resource-Policy", "same-origin"),
        ]
        if stage != .production { headers.append(("X-Robots-Tag", "noindex")) }
        return headers
    }
}
