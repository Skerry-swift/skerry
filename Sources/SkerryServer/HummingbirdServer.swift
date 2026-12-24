#if Server
import Foundation
internal import HTTPTypes
internal import Hummingbird
internal import ServiceLifecycle
import Skerry

/// Keeps the connection's IP address, for per-address rate limits.
struct ServerContext: Hummingbird.RequestContext {
    var coreContext: CoreRequestContextStorage
    let clientAddress: String?

    init(source: ApplicationRequestContextSource) {
        coreContext = .init(source: source)
        clientAddress = source.channel.remoteAddress?.ipAddress
    }
}

/// Serves a site with Hummingbird 2. Pass a development `SiteServer(site:)` to render every
/// route per request, or a production `SiteServer(site:prebuilt:)` to serve `dist/`.
public func serve<Route: Routable>(_ server: SiteServer<Route>, host: String = "127.0.0.1", port: Int = 8080) async throws {
    let site = server.site
    let app = Application(
        responder: makeResponder(server),
        configuration: ApplicationConfiguration(address: .hostname(host, port: port), serverName: "skerry")
    )
    print("skerry: serving \(site.name) (\(server.servesPrebuilt ? "prebuilt dist, on-demand routes rendered" : "development, every route rendered")) at http://\(host):\(port)\(site.href("/"))")
    try await app.runService()
}

/// Passes requests to `server` and its responses back.
func makeResponder<Route: Routable>(_ server: SiteServer<Route>) -> CallbackResponder<ServerContext> {
    CallbackResponder { request, context in
        var headers: [String: String] = [:]
        for field in request.headers { headers[field.name.canonicalName] = field.value }
        // Swift HTTP Types keeps Host apart from the other headers.
        if let authority = request.head.authority { headers["Host"] = authority }
        // By hand, since an error thrown here, as `collect(upTo:)` does, is sent as a 500.
        var body = ByteBuffer()
        var isCutShort = false
        let receiver = await server.receiver(
            method: request.method.rawValue, path: request.uri.path, query: request.uri.query, headers: headers, clientAddress: context.clientAddress
        )
        if let receiver {
            for try await chunk in request.body {
                guard await receiver.receive(Data(buffer: chunk)) else {
                    isCutShort = true
                    break
                }
            }
        }
        if receiver == nil { for try await chunk in request.body {
            guard body.readableBytes + chunk.readableBytes <= SiteServer<Route>.maxBodySize else {
                return Response(status: .contentTooLarge, headers: [.contentType: "text/plain; charset=utf-8", .connection: "close"], body: ResponseBody(byteBuffer: ByteBuffer(string: "Content Too Large\n")))
            }
            body.writeImmutableBuffer(chunk)
        } }
        let served = await server.respond(
            method: request.method.rawValue,
            path: request.uri.path,
            query: request.uri.query,
            headers: headers,
            body: Data(buffer: body),
            clientAddress: context.clientAddress,
            receiver: receiver
        )
        var fields = HTTPFields()
        if isCutShort { fields[.connection] = "close" }
        for (name, value) in served.headers {
            if let name = HTTPField.Name(name) { fields.append(HTTPField(name: name, value: value)) }
        }
        if let events = served.events {
            // Ended when the server stops, which otherwise waits for every connection, and as soon
            // as the browser leaves, which otherwise shows only when the second write fails.
            let pieces = events.map { ByteBuffer(data: $0) }.cancelOnGracefulShutdown()
            return Response(status: HTTPResponse.Status(code: served.status), headers: fields, body: ResponseBody { writer in
                try await request.body.withCancellationOnInboundClose {
                    for await piece in pieces { try await writer.write(piece) }
                }
                try await writer.finish(nil)
            })
        }
        return Response(
            status: HTTPResponse.Status(code: served.status),
            headers: fields,
            body: ResponseBody(byteBuffer: ByteBuffer(bytes: served.body))
        )
    }
}

/// `SiteCommand` with `serve` wired to Hummingbird. Static-only sites use
/// `SiteCommand.run` from `Skerry` and never compile the server stack.
///
///     exit(await ServerCommand.run(site))
public enum ServerCommand {
    public static func run<Route: Routable>(_ site: Site<Route>, arguments: [String] = Array(CommandLine.arguments.dropFirst())) async -> Int32 {
        await SiteCommand.run(site, arguments: arguments) { server, host, port in
            try await serve(server, host: host, port: port)
        }
    }
}
#else
@available(*, unavailable, message: "Turn on Skerry's Server trait in Package.swift: .package(url: \"https://github.com/Skerry-swift/skerry.git\", …, traits: [\"Server\"])")
public enum ServerCommand {}
#endif
