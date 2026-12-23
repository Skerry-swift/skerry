import Foundation
import Skerry

/// A file a visitor sent with a form. It is on disk, not in memory, and is deleted once
/// nothing holds this value, so move it or read it before the action ends.
///
///     struct PhotoInput: FormInput {
///         var photo: UploadedFile?
///
///         static let fields: [FormField<Self>] = [
///             .file("Photo", name: "photo", \.photo, types: [.jpeg, .png], maxSize: .mb(5)),
///         ]
///     }
public struct UploadedFile: Sendable {
    /// The name the visitor's device gave it, without folders. Show it, but never use it as a
    /// path or serve the file under it.
    public let filename: String
    /// Which of the field's types its first bytes match; the browser's claim is ignored.
    public let type: FileType
    public let size: ByteSize
    let file: TemporaryFile

    /// Where it is until the action ends.
    public var url: URL { file.url }

    /// Reads the whole file into memory.
    public func data() throws -> Data { try Data(contentsOf: file.url) }

    /// Moves it to `destination`, which must not exist yet, in a folder that does.
    public func move(to destination: URL) throws {
        try FileManager.default.moveItem(at: file.url, to: destination)
    }
}

/// A kind of file a field accepts, recognised by its first bytes.
///
/// There is none for SVG or HTML: they can hold scripts, which would run as your site when
/// someone opens the file. Matching the first bytes does not make a file safe to process, so
/// keep image and document libraries up to date.
public struct FileType: Sendable, Equatable, CustomStringConvertible {
    /// Shown to visitors, such as "JPEG".
    public let name: String
    public let mimeType: String
    /// Without dots; the first is the usual one.
    public let extensions: [String]
    let matches: @Sendable (_ start: Data) -> Bool

    /// How much of a file `matches` gets, or all of a shorter one.
    static let startLength = 512

    /// `matches` gets the file's first 512 bytes.
    public init(_ name: String, mimeType: String, extensions: [String], matches: @escaping @Sendable (_ start: Data) -> Bool) {
        self.name = name
        self.mimeType = mimeType
        self.extensions = extensions
        self.matches = matches
    }

    public static func == (a: Self, b: Self) -> Bool { a.mimeType == b.mimeType && a.name == b.name }
    public var description: String { name }

    public static let jpeg = FileType("JPEG", mimeType: "image/jpeg", extensions: ["jpg", "jpeg"]) { $0.starts(with: [0xFF, 0xD8, 0xFF]) }
    public static let png = FileType("PNG", mimeType: "image/png", extensions: ["png"]) { $0.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) }
    public static let gif = FileType("GIF", mimeType: "image/gif", extensions: ["gif"]) { $0.starts(with: Data("GIF87a".utf8)) || $0.starts(with: Data("GIF89a".utf8)) }
    public static let webp = FileType("WebP", mimeType: "image/webp", extensions: ["webp"]) { $0.starts(with: Data("RIFF".utf8)) && $0.dropFirst(8).starts(with: Data("WEBP".utf8)) }
    public static let avif = FileType("AVIF", mimeType: "image/avif", extensions: ["avif"]) { !brands($0).isDisjoint(with: ["avif", "avis"]) }
    /// Photos from iPhones. Most browsers cannot show them.
    public static let heic = FileType("HEIC", mimeType: "image/heic", extensions: ["heic", "heif"]) { !brands($0).isDisjoint(with: ["heic", "heix", "hevc", "hevx"]) }
    public static let pdf = FileType("PDF", mimeType: "application/pdf", extensions: ["pdf"]) { $0.starts(with: Data("%PDF-".utf8)) }
    /// Text without null bytes. HTML is text too, so serve it only as `text/plain`.
    public static let plainText = FileType("plain text", mimeType: "text/plain", extensions: ["txt"]) { !$0.isEmpty && !$0.contains(0) }

    /// The brands in the `ftyp` box that starts an AVIF or HEIC file.
    private static func brands(_ start: Data) -> Set<String> {
        let bytes = Array(start)
        guard bytes.count >= 12, bytes[4..<8].elementsEqual(Array("ftyp".utf8)) else { return [] }
        let size = bytes[..<4].reduce(0) { $0 << 8 | Int($1) }
        var brands: Set<String> = [String(decoding: bytes[8..<12], as: UTF8.self)]
        var index = 16
        while index + 4 <= min(size, bytes.count) {
            brands.insert(String(decoding: bytes[index..<index + 4], as: UTF8.self))
            index += 4
        }
        return brands
    }
}

/// Deleted from disk with its last reference.
final class TemporaryFile: Sendable {
    let url: URL

    /// Makes an empty file only this user can read.
    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "skerry-uploads", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        url = folder.appending(path: UUID().uuidString)
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// A file as it arrived, before its field's checks.
enum ReceivedFile: Sendable {
    case file(TemporaryFile, filename: String, size: Int, start: Data)
    /// Over the field's limit: what came was deleted.
    case tooLarge
}
