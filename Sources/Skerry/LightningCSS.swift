import Foundation

/// The [lightningcss](https://lightningcss.dev) command-line tool, which rewrites newer CSS
/// syntax, such as nesting, for older browsers and minifies it.
public struct LightningCSS: Sendable {
    /// Browsers that have everything Baseline called widely available in December 2026,
    /// as a browserslist query.
    public static let widelyAvailable = "chrome >= 126, edge >= 126, firefox >= 127, safari >= 17.5, ios_saf >= 17.5"

    public var targets: String
    /// Where the tool is; nil looks for `lightningcss` on `PATH`.
    public var executable: URL?

    public init(targets: String = LightningCSS.widelyAvailable, executable: URL? = nil) {
        self.targets = targets
        self.executable = executable
    }

    private func find() -> URL? {
        if let executable { return executable }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return path.split(separator: ":").lazy
            .map { URL(filePath: String($0)).appending(path: "lightningcss") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// `css` rewritten for the targets and minified. `name` is the file in error messages.
    func transform(_ css: Data, name: String, as label: String? = nil) throws -> Data {
        guard let tool = find() else {
            throw SiteBuildError(["lightningcss is not on PATH; install it (the lightningcss-cli package) or pass LightningCSS(executable:)"])
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "skerry-css-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = (name as NSString).lastPathComponent
        try css.write(to: folder.appending(path: file))

        let process = Process()
        process.executableURL = tool
        process.currentDirectoryURL = folder
        process.arguments = ["--minify", "--targets", targets, "--output-file", "out.css", file]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let message = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw SiteBuildError(["lightningcss failed on \(label ?? "Public/" + name): " + String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)])
        }
        return try Data(contentsOf: folder.appending(path: "out.css"))
    }
}

extension Site {
    /// Runs the site's own stylesheets through lightningcss, and serves the results under
    /// addresses hashed from them. Call it once, after `stylesheets` is set.
    ///
    ///     try site.processStylesheets()
    ///
    /// Generated stylesheets that hold a ``Style`` go through it too, as pages render; those
    /// with only layout classes are left as they are. `@import` is not bundled.
    public mutating func processStylesheets(with tool: LightningCSS = LightningCSS()) throws {
        cssTool = tool
        for (index, original) in stylesheets.enumerated() {
            let processed = PublicAsset(source: original.source, contents: try tool.transform(try original.data(), name: original.source))
            stylesheets[index] = processed
            assets = assets.map { $0 == original ? processed : $0 }
        }
    }
}
