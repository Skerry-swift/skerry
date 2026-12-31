import Dispatch
import Foundation
import Synchronization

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
    /// The request body, up to ``LocalHTTPServer/maxBodySize``.
    public var body: Data

    public init(method: String, path: String, query: String? = nil, headers: [String: String] = [:], body: Data = Data()) {
        self.method = method
        self.path = path
        self.query = query
        self.headers = headers
        self.body = body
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
        body = Data()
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
    /// Keeps the connection open and sends these events instead of `body`.
    public var events: EventChannel?

    public init(status: Int, headers: [(String, String)] = [], body: Data = Data(), events: EventChannel? = nil) {
        self.status = status
        self.headers = headers
        self.body = body
        self.events = events
    }

    public func header(_ name: String) -> String? {
        headers.first { $0.0.lowercased() == name.lowercased() }?.1
    }
}

public struct LocalServerError: Error, CustomStringConvertible {
    public let description: String
}

/// A small HTTP/1.1 server for local development and preview, built on POSIX sockets with
/// no dependencies, so static-only sites can serve themselves without SkerryServer.
///
/// It is not for production: one thread per connection, `Connection: close` on every
/// response, no TLS, bodies only with `Content-Length` and up to 1 MB, and a 10 s read timeout.
public final class LocalHTTPServer: Sendable {
    public typealias Handler = @Sendable (HTTPRequest) async -> HTTPResponse

    /// The largest request body it reads; a larger one gets 413.
    public static let maxBodySize = 1 << 20

    private enum State { case idle, running, stopped }

    private let socket: Int32
    /// A byte written to `wake.write` ends the accepting thread.
    private let wake: (read: Int32, write: Int32)
    private let state = Mutex(State.idle)
    private let finished = DispatchSemaphore(value: 0)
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
                throw LocalServerError(description: "not allowed to listen on \(host):\(port) (\(error)); ports below 1024 need root, so pass --port with a higher number")
            }
            throw LocalServerError(description: "cannot listen on \(host):\(port): \(error)")
        }
        guard listen(fd, 64) == 0 else {
            close(fd)
            throw LocalServerError(description: "cannot listen on \(host):\(port): \(Glue.lastError)")
        }
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else {
            close(fd)
            throw LocalServerError(description: "cannot open a pipe: \(Glue.lastError)")
        }
        // A client can leave between `poll` and `accept`, which must not wait for another.
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        wake = (ends[0], ends[1])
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
        let isFirst = state.withLock { state in
            guard case .idle = state else { return false }
            state = .running
            return true
        }
        guard isFirst else { return }
        let socket = socket, wake = wake.read, finished = finished, log = log
        let thread = Thread {
            defer { finished.signal() }
            var waiting = [pollfd(fd: socket, events: Int16(POLLIN), revents: 0), pollfd(fd: wake, events: Int16(POLLIN), revents: 0)]
            while true {
                guard poll(&waiting, 2, -1) > 0 else {
                    if errno == EINTR { continue }
                    return
                }
                if waiting[1].revents != 0 { return }
                let client = accept(socket, nil, nil)
                if client < 0 {
                    if [EINTR, ECONNABORTED, EAGAIN, EWOULDBLOCK].contains(errno) { continue }
                    return
                }
                // Darwin's `accept` passes the listening socket's flags on.
                _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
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

    /// True when something accepts connections at `host` and `port`.
    public static func isListening(host: String, port: Int) -> Bool {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = streamSocket
        var info: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &info) == 0, let first = info else { return false }
        defer { freeaddrinfo(info) }
        let fd = Glue.socket(first.pointee.ai_family, streamSocket, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return connect(fd, first.pointee.ai_addr, first.pointee.ai_addrlen) == 0
    }

    /// Stops accepting connections. The socket is closed once the accepting thread is done
    /// with it: the next one opened gets the same number, and the thread would use that.
    public func stop() {
        let previous = state.withLock { state in
            defer { state = .stopped }
            return state
        }
        switch previous {
        case .stopped: return
        case .idle: break
        case .running:
            Glue.signal(wake.write)
            finished.wait()
        }
        close(socket)
        close(wake.read)
        close(wake.write)
    }

    private static func handle(_ client: Int32, handler: @escaping Handler, log: Bool) {
        defer { close(client) }
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        #if canImport(Darwin)
        var yes: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        #endif

        guard let (head, leftover) = readHead(client), var request = HTTPRequest(head: head) else {
            send(client, plain(400, "Bad Request"), head: false)
            return
        }
        if request.headers["transfer-encoding"] != nil {
            send(client, plain(411, "Length Required"), head: false)
            return
        }
        if let declared = request.headers["content-length"] {
            guard let length = Int(declared), length >= 0 else {
                send(client, plain(400, "Bad Request"), head: false)
                return
            }
            guard length <= maxBodySize else {
                send(client, plain(413, "Content Too Large"), head: false)
                return
            }
            guard let body = readBody(client, length: length, leftover: leftover) else {
                send(client, plain(400, "Bad Request"), head: false)
                return
            }
            request.body = body
        }

        let started = Date()
        let box = ResponseBox()
        let done = DispatchSemaphore(value: 0)
        Task { [request] in
            box.response = await handler(request)
            done.signal()
        }
        done.wait()
        let response = box.response ?? HTTPResponse(status: 500)
        if let events = response.events {
            stream(events, to: client, headers: response.headers)
            return
        }
        send(client, response, head: request.method == "HEAD")
        if log {
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            let location = response.header("Location").map { " -> \($0)" } ?? ""
            print("  \(request.method) \(request.path)\(request.query.map { "?" + $0 } ?? "") \(response.status)\(location) \(ms) ms")
            fflush(nil)
        }
    }

    private static func plain(_ status: Int, _ text: String) -> HTTPResponse {
        HTTPResponse(status: status, headers: [("Content-Type", "text/plain; charset=utf-8")], body: Data((text + "\n").utf8))
    }

    /// Reads a body of `length` bytes, starting with those read past the head; nil when the
    /// connection ends or times out first.
    private static func readBody(_ client: Int32, length: Int, leftover: [UInt8]) -> Data? {
        var body = Data(leftover.prefix(length))
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while body.count < length {
            let count = recv(client, &buffer, min(buffer.count, length - body.count), 0)
            if count <= 0 { return nil }
            body.append(contentsOf: buffer[0..<count])
        }
        return body
    }

    /// Reads up to the blank line ending the request head. Returns the head and the body
    /// bytes read past it.
    private static func readHead(_ client: Int32) -> (String, [UInt8])? {
        var data = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let end: [UInt8] = [13, 10, 13, 10]
        while data.count < 64 * 1024 {
            let count = recv(client, &buffer, buffer.count, 0)
            if count <= 0 { return nil }
            data.append(contentsOf: buffer[0..<count])
            if let range = data.firstRange(of: end) {
                return (String(decoding: data[..<range.lowerBound], as: UTF8.self), Array(data[range.upperBound...]))
            }
        }
        return nil
    }

    /// Sends events until the browser goes away, which only a write shows: hence a comment
    /// every 15 s when there is nothing to send.
    private static func stream(_ events: EventChannel, to client: Int32, headers: [(String, String)]) {
        var position = events.end
        var head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nConnection: close\r\n"
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        guard write(Array((head + "\r\nretry: 500\n\n").utf8), to: client) else { return }
        while let new = events.events(after: position, timeout: 15) {
            position += new.count
            let text = new.isEmpty ? ":\n\n" : new.map { "event: \($0)\ndata:\n\n" }.joined()
            guard write(Array(text.utf8), to: client) else { return }
        }
    }

    private static func send(_ client: Int32, _ response: HTTPResponse, head: Bool) {
        var text = "HTTP/1.1 \(response.status) \(reason(response.status))\r\n"
        for (name, value) in response.headers where !["content-length", "connection"].contains(name.lowercased()) {
            text += "\(name): \(value)\r\n"
        }
        text += "Content-Length: \(response.body.count)\r\nConnection: close\r\n\r\n"
        var bytes = Array(text.utf8)
        if !head { bytes += response.body }
        _ = write(bytes, to: client)
    }

    /// False when the connection closed first.
    private static func write(_ bytes: [UInt8], to client: Int32) -> Bool {
        var sent = 0
        while sent < bytes.count {
            let count = bytes[sent...].withUnsafeBytes { Glue.send(client, $0.baseAddress, $0.count) }
            if count <= 0 { return false }
            sent += count
        }
        return true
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
        case 206: "Partial Content"
        case 308: "Permanent Redirect"
        case 400: "Bad Request"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 411: "Length Required"
        case 413: "Content Too Large"
        case 416: "Range Not Satisfiable"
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

    /// Writes one byte to a pipe.
    static func signal(_ fd: Int32) {
        var byte: UInt8 = 0
        _ = write(fd, &byte, 1)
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
