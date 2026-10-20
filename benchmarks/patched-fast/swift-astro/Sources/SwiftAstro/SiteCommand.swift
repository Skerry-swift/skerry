import Foundation

/// Command-line entry point for a site executable:
///
///     swift run SampleSite build [--out dist] [--previous <dir with last deploy's sitemap.xml>]
///     swift run SampleSite serve [--port 8080] [--host 127.0.0.1]
///     SWIFT_ASTRO_STAGE=production swift run SampleSite serve [--dist dist]
public enum SiteCommand {
    public static func run<Route: Routable>(_ site: Site<Route>, arguments: [String] = Array(CommandLine.arguments.dropFirst())) async -> Int32 {
        func option(_ name: String) -> String? {
            guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        let command = arguments.first ?? "build"
        do {
            switch command {
            case "build":
                let out = URL(fileURLWithPath: option("--out") ?? "dist", relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
                let started = Date()
                let previous = option("--previous").map { URL(fileURLWithPath: $0, isDirectory: true) }
                let report = try await StaticBuilder(site: site, outputDirectory: out.standardizedFileURL, previousSitemapDirectory: previous).build()
                print("swift-astro: built \(report.pages.count) pages, \(report.redirects.count) redirects, \(report.files.count) files into \(out.standardizedFileURL.path) in \(String(format: "%.2f", Date().timeIntervalSince(started)))s")
                print("Route weights (\(report.compression.rawValue)):")
                for weight in report.weights {
                    let top = weight.largest.prefix(3).map { "\($0.name) \($0.size)" }.joined(separator: ", ")
                    print("  \(weight.path)  html \(weight.html)  css \(weight.css)  js \(weight.js)  wasm \(weight.wasm)  img \(weight.images)  requests \(weight.requests)  [largest: \(top)]")
                }
                if !report.redirects.isEmpty {
                    print("Redirects (written to _redirects):")
                    for redirect in report.redirects { print("  \(redirect.from) -> \(redirect.to) \(redirect.permanent ? 308 : 307)") }
                }
                for warning in report.warnings { print("warning: \(warning)") }
                print("Headers for every page (written to _headers):")
                for (name, value) in report.pageHeaders { print("  \(name): \(value)") }
                return 0
            case "serve":
                var site = site
                // Production headers (HSTS, upgrade-insecure-requests) break plain-http localhost.
                if ProcessInfo.processInfo.environment["SWIFT_ASTRO_STAGE"] == nil { site.stage = .development }
                let host = option("--host") ?? "127.0.0.1", port = option("--port").flatMap(Int.init) ?? 8080
                if site.stage == .production {
                    let dist = URL(fileURLWithPath: option("--dist") ?? "dist", isDirectory: true).standardizedFileURL
                    try await serve(SiteServer(site: site, prebuilt: dist), host: host, port: port)
                } else {
                    try await serve(SiteServer(site: site), host: host, port: port)
                }
                return 0
            default:
                FileHandle.standardError.write(Data("usage: build [--out dir] [--previous dir] | serve [--host h] [--port n] [--dist dir]\n".utf8))
                return 64
            }
        } catch {
            FileHandle.standardError.write(Data("swift-astro: \(error)\n".utf8))
            return 1
        }
    }
}
