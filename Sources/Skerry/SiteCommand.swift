import Foundation

/// Command-line entry point for a site executable:
///
///     swift run -c release MySite build [--out dist] [--previous <dir with last deploy's sitemap.xml>]
///                                       [extension options, such as --image-cache <dir>]
///     swift run SampleSite serve [--port 8080] [--host 127.0.0.1]
///     SKERRY_STAGE=production swift run SampleSite serve [--dist dist]
///
/// `serve` and `dev` render every route per request and need an HTTP server, the
/// `SkerryServer` product (the package's Server trait): use
/// `ServerCommand.run(site)` from there, or pass `serve:` yourself. A static-only site has no
/// server of its own: the Skerry tool's `dev` (`swift run skerry dev`) builds it and
/// serves the output while you edit, and its `preview` serves `dist/` with its `_headers` and
/// `_redirects` applied. The tool holds the localhost server, so sites never compile it.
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
        let status = await run(command, site, arguments: arguments, option: option, serve: serve)
        for siteExtension in site.extensions { await siteExtension.shutdown() }
        return status
    }

    private static func run<Route: Routable>(
        _ command: String, _ site: Site<Route>, arguments: [String], option: (String) -> String?, serve: Serve<Route>?
    ) async -> Int32 {
        do {
            switch command {
            case "build":
                var site = site
                // The tool's `dev` runs a debug build on every save, into a folder it serves on localhost.
                let dev = ProcessInfo.processInfo.environment["SKERRY_DEV_WATCHED"] != nil
                // Production headers (HSTS, upgrade-insecure-requests) break plain-http localhost.
                if dev && ProcessInfo.processInfo.environment["SKERRY_STAGE"] == nil { site.stage = .development }
                #if DEBUG
                // Debug builds render about 20 times slower (unspecialized generics,
                // unoptimized hashing); fine for `serve` and `dev`, slow for a whole site.
                if !dev {
                    FileHandle.standardError.write(Data("skerry: this is a debug build; for production output use `swift build -c release` (about 20x faster to render).\n".utf8))
                }
                #endif
                let out = URL(fileURLWithPath: option("--out") ?? "dist", relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
                let started = Date()
                let previous = option("--previous").map { URL(fileURLWithPath: $0, isDirectory: true) }
                var builder = StaticBuilder(site: site, outputDirectory: out.standardizedFileURL, previousSitemapDirectory: previous)
                builder.arguments = arguments
                let report = try await builder.build()
                print("skerry: built \(report.pages.count) pages (\(report.unchangedFiles) files unchanged, \(report.removedFiles.count) stale files removed; budgets: \(report.measuredPages) measured, \(report.reusedMeasurements) reused, \(report.unmeasuredPages) off), \(report.redirects.count) redirects, \(report.files.count) files into \(out.standardizedFileURL.path) in \(String(format: "%.2f", Date().timeIntervalSince(started)))s")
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
            case "dev" where serve == nil, "preview":
                FileHandle.standardError.write(Data("skerry: `\(command)` is a command of the Skerry tool, which holds the localhost server so the site does not compile it. Run `swift run skerry \(command)`.\n".utf8))
                return 64
            case "serve", "dev":
                guard let serve else {
                    FileHandle.standardError.write(Data("skerry: this site was built without a server. Turn on Skerry's Server trait in Package.swift, add the SkerryServer product and call ServerCommand.run(site), or deploy dist/ to a static host. While you edit, run `swift run skerry dev`; to look at a build, `swift run skerry preview`.\n".utf8))
                    return 64
                }
                var site = site
                // Production headers (HSTS, upgrade-insecure-requests) break plain-http localhost.
                if ProcessInfo.processInfo.environment["SKERRY_STAGE"] == nil { site.stage = .development }
                let host = option("--host") ?? "127.0.0.1"
                let port = option("--port").flatMap(Int.init) ?? (command == "dev" ? 4321 : 8080)
                if site.stage == .production {
                    let dist = URL(fileURLWithPath: option("--dist") ?? "dist", isDirectory: true).standardizedFileURL
                    try await serve(SiteServer(site: site, prebuilt: dist), host, port)
                } else {
                    try await serve(SiteServer(site: site), host, port)
                }
                return 0
            default:
                for siteExtension in site.extensions where try await siteExtension.run(command: arguments, stage: site.stage) { return 0 }
                FileHandle.standardError.write(Data("usage: build [--out dir] [--previous dir] [extension options] | serve [--host h] [--port n] [--dist dir] | dev [--host h] [--port n] (with a server)\n".utf8))
                return 64
            }
        } catch {
            FileHandle.standardError.write(Data("skerry: \(error)\n".utf8))
            return 1
        }
    }
}
