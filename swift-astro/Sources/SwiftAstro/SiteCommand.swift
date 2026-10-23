import Foundation
internal import SwiftAstroHTTP

/// Command-line entry point for a site executable:
///
///     swift run MySite dev [--port 4321] [--host 127.0.0.1]
///     swift run -c release MySite build [--out dist] [--previous <dir with last deploy's sitemap.xml>]
///                                       [extension options, such as --image-cache <dir>]
///     swift run MySite preview [--dist dist] [--port 4321]
///     swift run SampleSite serve [--port 8080] [--host 127.0.0.1]
///     SWIFT_ASTRO_STAGE=production swift run SampleSite serve [--dist dist]
///
/// `dev` and `serve` render every route per request. Without a `serve:` closure they use a
/// small built-in server meant only for localhost, so static-only sites need nothing else.
/// Production `serve` needs a real HTTP server, the `SwiftAstroServer` product of the
/// separate swift-astro-server package: use `ServerCommand.run(site)` from there, or pass
/// `serve:` yourself. `preview` serves a built `dist/` with its `_headers` and `_redirects`
/// applied, as Cloudflare Pages and Netlify would.
public enum SiteCommand {
    /// Starts an HTTP server for `SiteServer` on a host and port.
    public typealias Serve<Route: Routable> = @Sendable (SiteServer<Route>, String, Int) async throws -> Void

    public static func run<Route: Routable>(
        _ site: Site<Route>,
        arguments: [String] = Array(CommandLine.arguments.dropFirst()),
        serve: Serve<Route>? = nil
    ) async -> Int32 {
        func option(_ name: String) -> String? {
            guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        let command = arguments.first ?? "build"
        do {
            switch command {
            case "build":
                #if DEBUG
                // Debug builds render about 20 times slower (unspecialized generics,
                // unoptimized hashing); fine for `serve`, slow for a whole site.
                FileHandle.standardError.write(Data("swift-astro: this is a debug build; for production output use `swift build -c release` (about 20x faster to render).\n".utf8))
                #endif
                let out = URL(fileURLWithPath: option("--out") ?? "dist", relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
                let started = Date()
                let previous = option("--previous").map { URL(fileURLWithPath: $0, isDirectory: true) }
                var builder = StaticBuilder(site: site, outputDirectory: out.standardizedFileURL, previousSitemapDirectory: previous)
                builder.arguments = arguments
                let report = try await builder.build()
                print("swift-astro: built \(report.pages.count) pages (\(report.unchangedFiles) files unchanged, \(report.removedFiles.count) stale files removed; budgets: \(report.measuredPages) measured, \(report.reusedMeasurements) reused, \(report.unmeasuredPages) off), \(report.redirects.count) redirects, \(report.files.count) files into \(out.standardizedFileURL.path) in \(String(format: "%.2f", Date().timeIntervalSince(started)))s")
                for note in report.notes { print(note) }
                print("Route weights (\(report.compression.rawValue)):")
                for weight in report.weights {
                    let top = weight.largest.prefix(3).map { "\($0.name) \($0.size)" }.joined(separator: ", ")
                    print("  \(weight.path)  html \(weight.html)  css \(weight.css)  js \(weight.js)  wasm \(weight.wasm)  img \(weight.images)\(weight.lazyImages.bytes > 0 ? "  lazy img \(weight.lazyImages)" : "")  requests \(weight.requests)  [largest: \(top)]")
                }
                if !report.redirects.isEmpty {
                    print("Redirects (written to _redirects):")
                    for redirect in report.redirects { print("  \(redirect.from) -> \(redirect.to) \(redirect.permanent ? 308 : 307)") }
                }
                if !report.unappliedHeaders.isEmpty {
                    print("warning: static header mode is metaFallback; these headers are not applied:")
                    for header in report.unappliedHeaders { print("  - \(header)") }
                }
                for warning in report.warnings { print("warning: \(warning)") }
                print(site.staticHeaders == .headersFile ? "Headers for every page (written to _headers):" : "Headers the server would send (CSP and referrer go in <meta> tags):")
                for (name, value) in report.pageHeaders { print("  \(name): \(value)") }
                return 0
            case "serve", "dev":
                var site = site
                // Production headers (HSTS, upgrade-insecure-requests) break plain-http localhost.
                if ProcessInfo.processInfo.environment["SWIFT_ASTRO_STAGE"] == nil { site.stage = .development }
                let host = option("--host") ?? "127.0.0.1"
                let port = option("--port").flatMap(Int.init) ?? (command == "dev" ? 4321 : 8080)
                if site.stage == .production {
                    guard let serve else {
                        FileHandle.standardError.write(Data("swift-astro: production `serve` needs a real HTTP server. Add the SwiftAstroServer product from the swift-astro-server package and call ServerCommand.run(site), or deploy dist/ to a static host. To look at a production build locally, run `preview`.\n".utf8))
                        return 64
                    }
                    let dist = URL(fileURLWithPath: option("--dist") ?? "dist", isDirectory: true).standardizedFileURL
                    try await serve(SiteServer(site: site, prebuilt: dist), host, port)
                } else if let serve {
                    try await serve(SiteServer(site: site), host, port)
                } else {
                    let server = SiteServer(site: site)
                    let local = try LocalHTTPServer(host: host, port: port)
                    print("swift-astro: serving \(site.name) for development at \(local.url) (every route rendered on request; Control-C stops)")
                    if ProcessInfo.processInfo.environment["SWIFT_ASTRO_DEV_WATCHED"] == nil {
                        print("  Swift edits need a rebuild and restart: `swift package --disable-sandbox astro dev` does that for you.")
                    }
                    fflush(nil)
                    await local.run { request in
                        let served = await server.respond(method: request.method, path: request.path, query: request.query, headers: request.headers, body: request.body)
                        return HTTPResponse(status: served.status, headers: served.headers, body: served.body)
                    }
                }
                return 0
            case "preview":
                let dist = URL(fileURLWithPath: option("--dist") ?? "dist", isDirectory: true, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
                return await StaticSitePreview.serve(directory: dist, host: option("--host") ?? "127.0.0.1", port: option("--port").flatMap(Int.init) ?? 4321)
            default:
                FileHandle.standardError.write(Data("usage: dev [--host h] [--port n] | build [--out dir] [--previous dir] [extension options] | preview [--dist dir] [--host h] [--port n] | serve [--host h] [--port n] [--dist dir]\n".utf8))
                return 64
            }
        } catch {
            FileHandle.standardError.write(Data("swift-astro: \(error)\n".utf8))
            return 1
        }
    }
}
