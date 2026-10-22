import Dispatch
import Foundation

#if canImport(Glibc)
import Glibc
private let streamSocket = Int32(SOCK_STREAM.rawValue)
#elseif canImport(Musl)
import Musl
private let streamSocket = Int32(SOCK_STREAM)
#else
import Darwin
private let streamSocket = SOCK_STREAM
#endif

/// One HTTP request, as the local servers see it.
public struct HTTPRequest: Sendable {
    public var method: String
    public var path: String
    public var query: String?
    /// Header names are lowercased.
    public var headers: [String: String]

    public init(method: String, path: String, query: String? = nil, headers: [String: String] = [:]) {
        self.method = method
        self.path = path
        self.query = query
        self.headers = headers
    }

    /// Parses a request head: the request line and header lines, without the blank line.
    init?(head: String) {
        var lines = head.components(separatedBy: "\r\n")
        let parts = lines.removeFirst().split(separator: " ")
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else { return nil }
        method = String(parts[0])
        let target = String(parts[1])
        guard target.hasPrefix("/") else { return nil }
        if let mark = target.firstIndex(of: "?") {
            path = String(target[..<mark])
            query = String(target[target.index(after: mark)...])
        } else {
            path = target
            query = nil
        }
        headers = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
    }
}

/// One HTTP response. `Content-Length` and `Connection` are added when it is sent.
public struct HTTPResponse: Sendable {
    public var status: Int
    public var headers: [(String, String)]
    public var body: Data

    public init(status: Int, headers: [(String, String)] = [], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public func header(_ name: String) -> String? {
        headers.first { $0.0.lowercased() == name.lowercased() }?.1
    }
}

public struct LocalServerError: Error, CustomStringConvertible {
    public let description: String
}

/// A small HTTP/1.1 server for local development and preview, built on POSIX sockets with
/// no dependencies, so static-only sites can serve themselves without swift-astro-server.
///
/// It is not for production: one thread per connection, `Connection: close` on every
/// response, no TLS, no request bodies beyond 1 MB, and a 10 s read timeout.
public final class LocalHTTPServer: Sendable {
    public typealias Handler = @Sendable (HTTPRequest) async -> HTTPResponse

    private let socket: Int32
    /// The port it listens on; differs from the one asked for when that was 0.
    public let port: Int
    public let host: String
    private let log: Bool

    /// Binds and listens; throws with a readable message when the port is taken.
    public init(host: String = "127.0.0.1", port: Int, log: Bool = true) throws {
        signal(SIGPIPE, SIG_IGN)
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = streamSocket
        hints.ai_flags = AI_PASSIVE
        var info: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &info) == 0, let first = info else {
            throw LocalServerError(description: "cannot resolve host \(host)")
        }
        defer { freeaddrinfo(info) }
        let fd = Glue.socket(first.pointee.ai_family, streamSocket, 0)
        guard fd >= 0 else { throw LocalServerError(description: "cannot open a socket: \(Glue.lastError)") }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        guard bind(fd, first.pointee.ai_addr, first.pointee.ai_addrlen) == 0 else {
            let error = Glue.lastError
            close(fd)
            if errno == EADDRINUSE {
                throw LocalServerError(description: "port \(port) on \(host) is already in use; pass --port with another number, such as \(port + 1)")
            }
            if errno == EPERM || errno == EACCES {
                throw LocalServerError(description: "not allowed to listen on \(host):\(port) (\(error)). Through `swift package astro`, add --disable-sandbox: `swift package --disable-sandbox astro …`")
            }
            throw LocalServerError(description: "cannot listen on \(host):\(port): \(error)")
        }
        guard listen(fd, 64) == 0 else {
            close(fd)
            throw LocalServerError(description: "cannot listen on \(host):\(port): \(Glue.lastError)")
        }
        socket = fd
        self.host = host
        self.port = Glue.boundPort(fd) ?? port
        self.log = log
    }

    /// The address to open in a browser.
    public var url: String {
        "http://\(host.contains(":") ? "[\(host)]" : host):\(port)/"
    }

    /// Accepts connections on a background thread and returns at once.
    public func start(_ handler: @escaping Handler) {
        let socket = socket, log = log
        let thread = Thread {
            while true {
                let client = accept(socket, nil, nil)
                if client < 0 {
                    if errno == EINTR || errno == ECONNABORTED { continue }
                    return
                }
                let connection = Thread { Self.handle(client, handler: handler, log: log) }
                connection.start()
            }
        }
        thread.start()
    }

    /// Serves until the process is stopped (Control-C).
    public func run(_ handler: @escaping Handler) async {
        start(handler)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    /// Stops accepting connections.
    public func stop() {
        shutdown(socket, Int32(SHUT_RDWR))
        close(socket)
    }

    private static func handle(_ client: Int32, handler: @escaping Handler, log: Bool) {
        defer { close(client) }
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        #if canImport(Darwin)
        var yes: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        #endif

        guard let (head, leftover) = readHead(client), let request = HTTPRequest(head: head) else {
            send(client, HTTPResponse(status: 400, headers: [("Content-Type", "text/plain; charset=utf-8")], body: Data("Bad Request\n".utf8)), head: false)
            return
        }
        // Drain a small body (a CSP report, say) so closing the socket does not reset it.
        if let length = request.headers["content-length"].flatMap(Int.init), length > leftover, length <= 1 << 20 {
            var remaining = length - leftover
            var buffer = [UInt8](repeating: 0, count: 16 * 1024)
            while remaining > 0 {
                let count = recv(client, &buffer, min(buffer.count, remaining), 0)
                if count <= 0 { break }
                remaining -= count
            }
        }

        let started = Date()
        let box = ResponseBox()
        let done = DispatchSemaphore(value: 0)
        Task {
            box.response = await handler(request)
            done.signal()
        }
        done.wait()
        let response = box.response ?? HTTPResponse(status: 500)
        send(client, response, head: request.method == "HEAD")
        if log {
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            let location = response.header("Location").map { " -> \($0)" } ?? ""
            print("  \(request.method) \(request.path)\(request.query.map { "?" + $0 } ?? "") \(response.status)\(location) \(ms) ms")
            fflush(nil)
        }
    }

    /// Reads up to the blank line ending the request head. Returns the head and how many
    /// body bytes were read past it.
    private static func readHead(_ client: Int32) -> (String, Int)? {
        var data = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let end: [UInt8] = [13, 10, 13, 10]
        while data.count < 64 * 1024 {
            let count = recv(client, &buffer, buffer.count, 0)
            if count <= 0 { return nil }
            data.append(contentsOf: buffer[0..<count])
            if let range = data.firstRange(of: end) {
                return (String(decoding: data[..<range.lowerBound], as: UTF8.self), data.count - range.upperBound)
            }
        }
        return nil
    }

    private static func send(_ client: Int32, _ response: HTTPResponse, head: Bool) {
        var text = "HTTP/1.1 \(response.status) \(reason(response.status))\r\n"
        for (name, value) in response.headers where !["content-length", "connection"].contains(name.lowercased()) {
            text += "\(name): \(value)\r\n"
        }
        text += "Content-Length: \(response.body.count)\r\nConnection: close\r\n\r\n"
        var bytes = Array(text.utf8)
        if !head { bytes += response.body }
        var sent = 0
        while sent < bytes.count {
            let count = bytes[sent...].withUnsafeBytes { Glue.send(client, $0.baseAddress, $0.count) }
            if count <= 0 { return }
            sent += count
        }
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 204: "No Content"
        case 301: "Moved Permanently"
        case 302: "Found"
        case 303: "See Other"
        case 304: "Not Modified"
        case 307: "Temporary Redirect"
        case 308: "Permanent Redirect"
        case 400: "Bad Request"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 500: "Internal Server Error"
        default: "Status"
        }
    }
}

private final class ResponseBox: @unchecked Sendable {
    var response: HTTPResponse?
}

/// Platform differences between Darwin and Glibc socket calls.
enum Glue {
    static func socket(_ family: Int32, _ type: Int32, _ proto: Int32) -> Int32 {
        #if canImport(Glibc) || canImport(Musl)
        Glibc.socket(family, type, proto)
        #else
        Darwin.socket(family, type, proto)
        #endif
    }

    static func send(_ fd: Int32, _ pointer: UnsafeRawPointer?, _ count: Int) -> Int {
        #if canImport(Glibc) || canImport(Musl)
        Glibc.send(fd, pointer, count, Int32(MSG_NOSIGNAL))
        #else
        Darwin.send(fd, pointer, count, 0)
        #endif
    }

    static var lastError: String { String(cString: strerror(errno)) }

    static func boundPort(_ fd: Int32) -> Int? {
        var storage = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let result = withUnsafeMutablePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard result == 0 else { return nil }
        return withUnsafePointer(to: &storage) { pointer -> Int? in
            switch Int32(pointer.pointee.ss_family) {
            case AF_INET:
                return pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { Int(UInt16(bigEndian: $0.pointee.sin_port)) }
            case AF_INET6:
                return pointer.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { Int(UInt16(bigEndian: $0.pointee.sin6_port)) }
            default:
                return nil
            }
        }
    }
}
