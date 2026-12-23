import Foundation
import Skerry

/// Splits `multipart/form-data` (RFC 7578) as it arrives, holding at most one chunk and a
/// boundary's length.
struct MultipartParser {
    enum Event: Equatable {
        case part(name: String, filename: String?)
        case data(ArraySlice<UInt8>)
        case endOfPart
    }

    struct Malformed: Error {}

    static let maxHeaderSize = 8 * 1024
    static let maxParts = 200

    private enum State { case preamble, headers, body, finished }

    private let delimiter: [UInt8]
    // The first boundary may be the first line; the line break before it is implied.
    private var buffer: [UInt8] = [13, 10]
    private var state = State.preamble
    private var parts = 0

    var isFinished: Bool { state == .finished }
    var held: Int { buffer.count }

    /// Nil when `contentType` is not multipart/form-data with a usable boundary.
    init?(contentType: String) {
        guard contentType.lowercased().hasPrefix("multipart/form-data"), let boundary = Self.parameter("boundary", in: contentType),
              (1...70).contains(boundary.utf8.count), boundary.utf8.allSatisfy({ (32...126).contains($0) }) else { return nil }
        delimiter = Array(("\r\n--" + boundary).utf8)
    }

    mutating func parse(_ chunk: some Sequence<UInt8>) throws -> [Event] {
        var events: [Event] = []
        buffer.append(contentsOf: chunk)
        var start = 0
        loop: while true {
            switch state {
            case .preamble, .body:
                let found = Self.find(delimiter, in: buffer, from: start)
                // The end of the buffer may be the start of a boundary.
                let end = found ?? max(start, buffer.count - delimiter.count + 1)
                if state == .body, end > start { events.append(.data(buffer[start..<end])) }
                start = end
                guard let found else { break loop }
                // `--` ends the body; otherwise spaces and a line break come before the next part.
                var next = found + delimiter.count
                guard next + 2 <= buffer.count else { break loop }
                let isLast = buffer[next] == 45 && buffer[next + 1] == 45
                if !isLast {
                    while next < buffer.count, buffer[next] == 32 || buffer[next] == 9 { next += 1 }
                    guard next + 2 <= buffer.count else {
                        guard next - found < Self.maxHeaderSize else { throw Malformed() }
                        break loop
                    }
                    guard buffer[next] == 13, buffer[next + 1] == 10 else { throw Malformed() }
                }
                if state == .body { events.append(.endOfPart) }
                if isLast {
                    state = .finished
                } else {
                    // The line break stays, so empty headers also end with two.
                    start = next
                    state = .headers
                }
            case .headers:
                guard let end = Self.find([13, 10, 13, 10], in: buffer, from: start) else {
                    guard buffer.count - start < Self.maxHeaderSize else { throw Malformed() }
                    break loop
                }
                parts += 1
                guard end - start < Self.maxHeaderSize, parts <= Self.maxParts,
                      let headers = String(validating: buffer[start..<end], as: UTF8.self) else { throw Malformed() }
                events.append(try Self.part(headers))
                start = end + 4
                state = .body
            case .finished:
                start = buffer.count
                break loop
            }
        }
        buffer.removeFirst(start)
        return events
    }

    private static func part(_ headers: String) throws -> Event {
        for line in headers.components(separatedBy: "\r\n") {
            let pair = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2, pair[0].lowercased() == "content-disposition" else { continue }
            guard pair[1].lowercased().hasPrefix("form-data"), let name = parameter("name", in: pair[1]) else { break }
            return .part(name: unescaped(name), filename: parameter("filename", in: pair[1]).map(unescaped))
        }
        throw Malformed()
    }

    /// What browsers escape in names (the HTML standard's multipart encoding).
    private static func unescaped(_ text: String) -> String {
        text.replacingOccurrences(of: "%22", with: "\"").replacingOccurrences(of: "%0D", with: "\r").replacingOccurrences(of: "%0A", with: "\n")
    }

    /// `name=value` or `name="value"` after the first semicolon, quotes respected.
    static func parameter(_ wanted: String, in header: String) -> String? {
        var rest = header[...]
        guard let first = rest.firstIndex(of: ";") else { return nil }
        rest = rest[rest.index(after: first)...]
        while let equals = rest.firstIndex(of: "=") {
            let name = rest[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            rest = rest[rest.index(after: equals)...]
            let value: Substring
            if rest.first == "\"" {
                rest = rest.dropFirst()
                guard let close = rest.firstIndex(of: "\"") else { return nil }
                value = rest[..<close]
                rest = rest[rest.index(after: close)...]
                rest = rest.firstIndex(of: ";").map { rest[rest.index(after: $0)...] } ?? ""
            } else {
                let end = rest.firstIndex(of: ";") ?? rest.endIndex
                value = rest[..<end]
                rest = end == rest.endIndex ? "" : rest[rest.index(after: end)...]
            }
            if name == wanted { return value.trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    static func find(_ needle: [UInt8], in bytes: [UInt8], from start: Int) -> Int? {
        bytes.withUnsafeBufferPointer { bytes in
            guard bytes.count - start >= needle.count else { return nil }
            let first = needle[0], last = bytes.count - needle.count
            var index = start
            while index <= last {
                if bytes[index] == first {
                    var length = 1
                    while length < needle.count, bytes[index + length] == needle[length] { length += 1 }
                    if length == needle.count { return index }
                }
                index += 1
            }
            return nil
        }
    }
}

/// Takes a form with files as it arrives. Text stays in memory, up to the limit for any form;
/// files go to disk, each up to its field's limit. Nothing is written until the form has shown
/// a valid token and its sender may run the action, so the fields that say so come first.
actor UploadReceiver: BodyReceiver {
    struct Result {
        var fields: [String: String] = [:]
        var files: [String: ReceivedFile] = [:]
        /// Why the files were dropped, when no later check would find it.
        var refusal: Refusal?
        var isMalformed = false
        var isTooLarge = false
        var failure: (any Error)?
    }

    /// Past the limits, this much is still read and dropped, so the browser gets to the answer:
    /// one that is still sending when the connection closes shows an error of its own.
    static let drained = 100 << 20
    static let maxText = 1 << 20

    /// The middleware's answer from before the body came, so it runs once.
    nonisolated let visitor: Swift.Result<Visitor, any Error>
    private let authorize: @Sendable ([String: String]) async -> (limits: [String: Int], refusal: Refusal?)
    private let stopAfter: Int
    private var parser: MultipartParser
    private var result = Result()
    private var limits: [String: Int]?
    private var received = 0
    private var text = 0

    private enum Part {
        case text(name: String, bytes: [UInt8])
        case file(name: String, filename: String, TemporaryFile, FileHandle, size: Int, start: Data, limit: Int)
        case skipped
    }
    private var part = Part.skipped

    /// `authorize` gets the fields before the first file, and returns the size limit of each
    /// file field to keep, none when the post will be refused.
    init(
        parser: MultipartParser, visitor: Swift.Result<Visitor, any Error>, largestForm: Int,
        authorize: @escaping @Sendable ([String: String]) async -> (limits: [String: Int], refusal: Refusal?)
    ) {
        self.parser = parser
        self.visitor = visitor
        self.authorize = authorize
        self.stopAfter = largestForm + Self.maxText + Self.drained
    }

    /// Bytes in memory between chunks.
    var held: Int { parser.held + text }

    func receive(_ chunk: Data) async -> Bool {
        received += chunk.count
        guard received <= stopAfter else {
            result.isTooLarge = true
            part = .skipped
            result.files = [:]
            return false
        }
        do {
            for event in try parser.parse(chunk) { try await handle(event) }
        } catch is MultipartParser.Malformed {
            result.isMalformed = true
            return false
        } catch {
            result.failure = error
            return false
        }
        return !result.isTooLarge
    }

    func finish() -> Result {
        if !parser.isFinished, !result.isTooLarge, result.failure == nil { result.isMalformed = true }
        part = .skipped
        return result
    }

    private func handle(_ event: MultipartParser.Event) async throws {
        switch event {
        case .part(let name, let filename):
            text += name.utf8.count
            guard let filename else {
                part = result.fields[name] == nil ? .text(name: name, bytes: []) : .skipped
                return
            }
            if limits == nil {
                let answer = await authorize(result.fields)
                limits = answer.limits
                result.refusal = answer.refusal
            }
            guard let limit = limits?[name], result.files[name] == nil else { part = .skipped; return }
            let file = try TemporaryFile()
            part = .file(name: name, filename: filename, file, try FileHandle(forWritingTo: file.url), size: 0, start: Data(), limit: limit)
        case .data(let bytes):
            switch part {
            case .skipped: break
            case .text(let name, var value):
                text += bytes.count
                guard text <= Self.maxText else { result.isTooLarge = true; part = .skipped; return }
                part = .skipped  // so `value` is not copied
                value.append(contentsOf: bytes)
                part = .text(name: name, bytes: value)
            case .file(let name, let filename, let file, let handle, let size, var start, let limit):
                guard size + bytes.count <= limit else {
                    try? handle.close()
                    result.files[name] = .tooLarge
                    part = .skipped
                    return
                }
                if start.count < FileType.startLength { start.append(contentsOf: bytes.prefix(FileType.startLength - start.count)) }
                try handle.write(contentsOf: Data(bytes))
                part = .file(name: name, filename: filename, file, handle, size: size + bytes.count, start: start, limit: limit)
            }
        case .endOfPart:
            switch part {
            case .skipped: break
            case .text(let name, let bytes):
                guard let value = String(validating: bytes, as: UTF8.self) else { throw MultipartParser.Malformed() }
                result.fields[name] = value
            case .file(let name, let filename, let file, let handle, let size, let start, _):
                try handle.close()
                // No file chosen: browsers send an empty one without a name.
                if !filename.isEmpty || size > 0 {
                    result.files[name] = .file(file, filename: Self.cleaned(filename), size: size, start: start)
                }
            }
            part = .skipped
        }
    }

    /// The last path component, without control characters, and not longer than file systems allow.
    static func cleaned(_ filename: String) -> String {
        let last = filename.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let visible = String(String.UnicodeScalarView(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        let name = String(visible.prefix(200))
        return name.isEmpty || name == "." || name == ".." ? "file" : name
    }
}
