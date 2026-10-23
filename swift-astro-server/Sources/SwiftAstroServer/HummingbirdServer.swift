import Foundation
internal import HTTPTypes
internal import Hummingbird
import SwiftAstro

/// Serves a site with Hummingbird 2. Pass a development `SiteServer(site:)` to render every
/// route per request, or a production `SiteServer(site:prebuilt:)` to serve `dist/`.
public func serve<Route: Routable>(_ server: SiteServer<Route>, host: String = "127.0.0.1", port: Int = 8080) async throws {
    let site = server.site
    let responder = CallbackResponder<BasicRequestContext> { request, _ in
        var headers: [String: String] = [:]
        for field in request.headers { headers[field.name.canonicalName] = field.value }
        // Throws Hummingbird's 413 error past the limit, which it sends as the response.
        let body = try await request.body.collect(upTo: SiteServer<Route>.maxBodySize)
        let served = await server.respond(
            method: request.method.rawValue,
            path: request.uri.path,
            query: request.uri.query,
            headers: headers,
            body: Data(body.readableBytesView)
        )
        var fields = HTTPFields()
        for (name, value) in served.headers {
            if let name = HTTPField.Name(name) { fields.append(HTTPField(name: name, value: value)) }
        }
        return Response(
            status: HTTPResponse.Status(code: served.status),
            headers: fields,
            body: ResponseBody(byteBuffer: ByteBuffer(bytes: served.body))
        )
    }
    let app = Application(
        responder: responder,
        configuration: ApplicationConfiguration(address: .hostname(host, port: port), serverName: "swift-astro")
    )
    print("swift-astro: serving \(site.name) (\(server.servesPrebuilt ? "prebuilt dist, on-demand routes rendered" : "development, every route rendered")) at http://\(host):\(port)/")
    try await app.runService()
}

/// `SiteCommand` with `serve` wired to Hummingbird. Static-only sites use
/// `SiteCommand.run` from `SwiftAstro` and never compile the server stack.
///
///     exit(await ServerCommand.run(site))
public enum ServerCommand {
    public static func run<Route: Routable>(_ site: Site<Route>, arguments: [String] = Array(CommandLine.arguments.dropFirst())) async -> Int32 {
        await SiteCommand.run(site, arguments: arguments) { server, host, port in
            try await serve(server, host: host, port: port)
        }
    }
}
