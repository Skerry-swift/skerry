import Foundation
import SkerryShared

/// Tells the browsers showing a site under `skerry dev` when to follow a change. It has a
/// port of its own so one script serves both kinds of site, whether this process or the
/// site's own server sends the pages, and stays connected while that server restarts. Open
/// tabs also don't use up the few connections a browser allows per address.
public struct ReloadServer: Sendable {
    private let channel = EventChannel()
    private let server: LocalHTTPServer
    private let reload: DevReload

    /// Listens on `port`, so a tab from an earlier `dev` finds it again, or on any free port
    /// when that one is taken.
    public init(host: String, port: Int) throws {
        server = try (try? LocalHTTPServer(host: host, port: port, log: false)) ?? LocalHTTPServer(host: host, port: 0, log: false)
        reload = DevReload(port: server.port)
        server.start { [channel] _ in
            // Any page may listen: the events say only that something changed.
            HTTPResponse(status: 200, headers: [("Access-Control-Allow-Origin", "*")], events: channel)
        }
    }

    /// What a site that serves itself needs in its environment to add the script.
    public var environment: [String: String] { [DevReload.portVariable: String(server.port)] }

    /// Loads the open pages again, or only swaps their stylesheets.
    public func send(stylesOnly: Bool = false) {
        channel.publish(stylesOnly ? "styles" : "reload")
    }

    /// `respond`'s answer with the reload script added to pages.
    public func respond(_ request: HTTPRequest, with respond: (HTTPRequest) -> HTTPResponse) -> HTTPResponse {
        var request = request
        request.headers = request.headers.filter { !DevReload.isConditional($0.key) }
        var response = respond(request)
        var body = [UInt8](response.body)
        reload.apply(headers: &response.headers, body: &body)
        response.body = Data(body)
        return response
    }

    public func stop() {
        channel.close()
        server.stop()
    }
}
