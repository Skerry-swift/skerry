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
    /// Set for a site with islands, whose loader is a file and whose module needs compiling.
    var allowsIslands = false

    package mutating func allowIslandModules() {
        allowsIslands = true
    }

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
    public static let reportPath = "/_skerry/reports"

    /// Headers for an HTML response. `basePath` is the site's ``Site/basePath``, which the
    /// server's report endpoint sits under.
    /// `scripts` are the page's own inline scripts, allowed by hash.
    public func pageHeaders(stage: Stage, target: Target, basePath: String = "", scripts: [PageScript] = []) -> [(String, String)] {
        let scriptHashes = scriptHashes + scripts.map(\.hash)
        var scriptSources = scriptHashes.map { "'\($0)'" }
        if allowsIslands { scriptSources += ["'self'", "'wasm-unsafe-eval'"] }
        var csp = [
            "default-src 'self'",
            "script-src " + (scriptSources.isEmpty ? "'none'" : scriptSources.joined(separator: " ")),
            "style-src 'self'",
            "img-src " + (["'self'"] + imageOrigins).joined(separator: " "),
            "object-src 'none'",
            "base-uri 'none'",
            "form-action 'self'",
            "frame-ancestors 'none'",
        ]
        // Upgrading on plain-http development servers would break localhost.
        if stage == .production { csp.append("upgrade-insecure-requests") }
        // report-uri for browsers without report-to support (MDN recommends both for now).
        if target == .server { csp += ["report-to default", "report-uri \(basePath + Self.reportPath)"] }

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
            headers.append(("Reporting-Endpoints", "default=\"\(basePath + Self.reportPath)\""))
        }
        if stage != .production {
            headers.append(("X-Robots-Tag", "noindex"))
        }
        return headers
    }

    /// Headers a page's own `PageSecurity` adds: COEP for cross-origin isolation. The
    /// server version names the report endpoint, as every reporting policy must.
    public func isolationHeaders(_ page: PageSecurity, target: Target) -> [(String, String)] {
        guard let embedder = page.embedderPolicy else { return [] }
        let value = embedder.rawValue + (target == .server ? "; report-to=\"default\"" : "")
        return [("Cross-Origin-Embedder-Policy" + (reportOnly ? "-Report-Only" : ""), value)]
    }

    /// The CSP that still works as `<meta http-equiv>`: browsers ignore `frame-ancestors`,
    /// `report-to` and `report-uri` there.
    public func metaContentSecurityPolicy(stage: Stage) -> String {
        let header = pageHeaders(stage: stage, target: .staticHost).first { $0.0.hasPrefix("Content-Security-Policy") }?.1 ?? ""
        return header.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("frame-ancestors") && !$0.hasPrefix("report-") }
            .joined(separator: "; ")
    }

    /// What a host without a header file loses, for the build report.
    public func unappliedWithoutHeaderFile(stage: Stage) -> [String] {
        var lost = ["Content-Security-Policy: frame-ancestors (ignored in <meta>; framing is not blocked)"]
        for (name, _) in pageHeaders(stage: stage, target: .staticHost) where !name.hasPrefix("Content-Security-Policy") && name != "Referrer-Policy" {
            lost.append(name)
        }
        lost += [
            "Cache-Control on pages (host default applies)",
            "Last-Modified on pages",
            "Cache-Control: immutable on /_skerry/ assets",
            "Cross-Origin-Resource-Policy on /_skerry/ assets",
        ]
        if reportOnly { lost.insert("Report-only mode (a <meta> CSP cannot be report-only; it is enforced)", at: 0) }
        return lost
    }

    /// Headers for a hashed asset under `/_skerry/`.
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
