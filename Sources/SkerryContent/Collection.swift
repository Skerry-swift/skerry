#if Content
import Foundation
import Skerry
import Synchronization

/// A folder of Markdown files with typed frontmatter:
///
///     struct Post: Decodable, Sendable {
///         let title: String
///         let date: Date
///         var tags: [String]?
///     }
///
///     let posts = Collection<Post>(loader: .files("posts/*.md", in: .module))
///
/// The files live in the target's `Content/` folder, which `Package.swift` declares with
/// `resources: [.copy("Content")]`. Every file is read, decoded and checked the first time a
/// page asks for an entry, and all the mistakes are reported together, each with its file and
/// line; the build fails on them.
public final class Collection<Schema: Decodable & Sendable>: Sendable {
    private let loader: ContentLoader
    private let loaded = Mutex<Result<[Entry<Schema>], SiteBuildError>?>(nil)

    public init(loader: ContentLoader) {
        self.loader = loader
    }

    /// Every entry, ordered by id. Sort by what the frontmatter holds:
    /// `try await posts.entries().sorted { $0.date > $1.date }`.
    public func entries() async throws -> [Entry<Schema>] {
        try load().get()
    }

    /// The entry with this id. Throws `PageError.notFound` when there is none, so a page's
    /// `load` can pass a route's slug straight in.
    public func entry(_ id: String) async throws -> Entry<Schema> {
        // Entries are in id order.
        let entries = try load().get()
        var low = 0, high = entries.count
        while low < high {
            let middle = (low + high) / 2
            if entries[middle].id < id { low = middle + 1 } else { high = middle }
        }
        guard low < entries.count, entries[low].id == id else { throw PageError.notFound }
        return entries[low]
    }

    private func load() -> Result<[Entry<Schema>], SiteBuildError> {
        loaded.withLock { loaded in
            if let loaded { return loaded }
            let result = read()
            loaded = result
            return result
        }
    }

    private func read() -> Result<[Entry<Schema>], SiteBuildError> {
        let files: [ContentFile]
        do { files = try loader.files() } catch { return .failure(error) }
        let results = Mutex([Result<Entry<Schema>, SiteBuildError>?](repeating: nil, count: files.count))
        DispatchQueue.concurrentPerform(iterations: files.count) { index in
            let result = Self.entry(from: files[index])
            results.withLock { $0[index] = result }
        }
        var entries: [Entry<Schema>] = [], problems: [String] = []
        for result in results.withLock({ $0 }) {
            switch result {
            case .success(let entry)?: entries.append(entry)
            case .failure(let error)?: problems += error.problems
            case nil: break
            }
        }
        return problems.isEmpty ? .success(entries) : .failure(SiteBuildError(problems))
    }

    static func entry(from file: ContentFile) -> Result<Entry<Schema>, SiteBuildError> {
        var problems: [ContentProblem] = []
        var data: Schema?
        var markdown: Markdown?
        do {
            let parts = try Frontmatter.split(try file.text())
            do { data = try Frontmatter.decode(Schema.self, from: parts.yaml) } catch { problems.append(error) }
            markdown = Markdown(parsing: parts.body, firstLine: parts.bodyLine, file: file.displayPath, problems: &problems)
        } catch let problem as ContentProblem {
            problems.append(problem)
        } catch {
            problems.append(ContentProblem(line: 1, "can't be read as UTF-8 text"))
        }
        if problems.isEmpty, let data, let markdown {
            return .success(Entry(id: file.id, data: data, body: markdown))
        }
        return .failure(SiteBuildError(problems.map { "\(file.displayPath):\($0)" }))
    }
}

/// One file of a ``Collection``. Its frontmatter's properties are read straight from the
/// entry: `post.title` is `post.data.title`.
@dynamicMemberLookup
public struct Entry<Schema: Sendable>: Sendable, Identifiable {
    /// The file's path without its extension, from where the collection's pattern starts to
    /// vary: `hello-world` for `posts/hello-world.md`.
    public let id: String
    public let data: Schema
    /// The Markdown under the frontmatter, ready to place in a page.
    public let body: Markdown

    public subscript<Value>(dynamicMember path: KeyPath<Schema, Value>) -> Value {
        data[keyPath: path]
    }
}

/// Where a collection's entries come from.
public struct ContentLoader: Sendable {
    let files: @Sendable () throws(SiteBuildError) -> [ContentFile]

    /// Files in the target's `Content/` folder: `"posts/*.md"` for one folder, or
    /// `"docs/**/*.md"` for a folder and all those inside it, whose ids then hold slashes.
    /// Pass `in: .module`, the bundle of the target whose folder it is.
    public static func files(_ pattern: String, in bundle: Bundle) -> ContentLoader {
        ContentLoader { () throws(SiteBuildError) in
            let bundled = bundle.url(forResource: "Content", withExtension: nil)
            // Under `skerry dev`, the source folder, so an edit needs no compile.
            let source = DevSources.folder("Content", inBundle: bundle.bundleURL)
            guard let folder = source ?? bundled else {
                throw SiteBuildError(["the target has no Content/ folder; create it beside the Swift files and add resources: [.copy(\"Content\")] to the target in Package.swift"])
            }
            return try matches(pattern, in: folder, displayedAs: source.map { path(of: $0) } ?? "Content")
        }
    }

    /// The folder relative to the current one, which is the package under `skerry dev`.
    private static func path(of folder: URL) -> String {
        let current = FileManager.default.currentDirectoryPath + "/"
        return folder.path.hasPrefix(current) ? String(folder.path.dropFirst(current.count)) : folder.path
    }

    static func matches(_ pattern: String, in folder: URL, displayedAs name: String) throws(SiteBuildError) -> [ContentFile] {
        var parts = pattern.split(separator: "/").map(String.init)
        let last = parts.popLast() ?? ""
        let isDeep = parts.last == "**"
        if isDeep { parts.removeLast() }
        guard last.hasPrefix("*."), last.count > 2, !last.dropFirst().contains("*"), !parts.contains(where: { $0.contains("*") || $0 == ".." }) else {
            throw SiteBuildError(["\"\(pattern)\" is not a pattern .files understands; write it like \"posts/*.md\", or \"docs/**/*.md\" to include folders"])
        }
        let ending = String(last.dropFirst())
        let base = parts.reduce(folder) { $0.appending(path: $1) }
        let prefix = parts.map { $0 + "/" }.joined()
        // On Linux a missing folder gives an empty enumerator, not nil.
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: base.path, isDirectory: &isFolder), isFolder.boolValue,
              let enumerator = FileManager.default.enumerator(atPath: base.path) else {
            throw SiteBuildError(["\(name)/\(prefix) does not exist, but a collection reads \"\(pattern)\""])
        }
        var files: [ContentFile] = []
        for case let path as String in enumerator {
            guard path.hasSuffix(ending), isDeep || !path.contains("/"), !path.hasPrefix("."), !path.contains("/.") else { continue }
            files.append(ContentFile(id: String(path.dropLast(ending.count)), displayPath: "\(name)/\(prefix)\(path)", url: base.appending(path: path)))
        }
        return files.sorted { $0.id < $1.id }
    }
}

struct ContentFile: Sendable {
    let id: String
    /// What messages call the file.
    let displayPath: String
    let url: URL

    func text() throws -> String {
        let text = try String(contentsOf: url, encoding: .utf8)
        // Windows line endings and a byte order mark would throw off the parsers.
        return (text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text).replacingOccurrences(of: "\r\n", with: "\n")
    }
}

/// A mistake in a content file. Printed as `3:7: error: …`, after the file's path.
struct ContentProblem: Error, Equatable, CustomStringConvertible {
    let line: Int
    let column: Int?
    let message: String

    init(line: Int, column: Int? = nil, _ message: String) {
        self.line = line
        self.column = column
        self.message = message
    }

    var description: String { "\(line):\(column.map { "\($0):" } ?? "") error: \(message)" }
}
#else
import Foundation

// The type itself stays available: Swift passes over an unavailable one and finds the
// standard library's `Collection` instead, whose errors say nothing about traits.
public struct Collection<Schema: Sendable>: Sendable {
    @available(*, unavailable, message: "Turn on Skerry's Content trait in Package.swift: .package(url: \"https://github.com/Skerry-swift/skerry.git\", …, traits: [\"Content\"])")
    public init(loader: ContentLoader) {}
}

public struct ContentLoader: Sendable {
    public static func files(_ pattern: String, in bundle: Bundle) -> ContentLoader { ContentLoader() }
}

@available(*, unavailable, message: "Turn on Skerry's Content trait in Package.swift: .package(url: \"https://github.com/Skerry-swift/skerry.git\", …, traits: [\"Content\"])")
public enum Entry<Schema> {}

@available(*, unavailable, message: "Turn on Skerry's Content trait in Package.swift: .package(url: \"https://github.com/Skerry-swift/skerry.git\", …, traits: [\"Content\"])")
public enum Markdown {}

@available(*, unavailable, message: "Turn on Skerry's Content trait in Package.swift: .package(url: \"https://github.com/Skerry-swift/skerry.git\", …, traits: [\"Content\"])")
public enum HighlightedCode {}
#endif
