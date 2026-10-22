import Foundation
import SwiftAstroShared

/// Typed symbols for a target's `Assets/` folder: `ImageAsset` for JPEG, PNG, WebP and GIF
/// files, with dimensions read from their headers, and `FontFile` for WOFF2 files, with
/// metrics read from their tables. Encoding happens later, in the site's build step.
public enum AssetsGenerator {
    public struct Problem: Error, CustomStringConvertible {
        public let messages: [String]
        public var description: String { messages.joined(separator: "\n") }
    }

    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "gif"]

    /// `hero.jpg` → `hero`; `posts/first-post.png` → `postsFirstPost`.
    static func identifier(for relativePath: String) -> String {
        PublicAssetsGenerator.identifier(for: (relativePath as NSString).deletingPathExtension)
    }

    public static func source(assetsDir: URL) throws -> String {
        var files: [String] = []
        if let enumerator = FileManager.default.enumerator(at: assetsDir, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let url as URL in enumerator where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                let relative = String(url.standardizedFileURL.path.dropFirst(assetsDir.standardizedFileURL.path.count + 1))
                if !relative.hasPrefix(".") && !relative.contains("/.") { files.append(relative) }
            }
        }
        files.sort()
        var images: [(name: String, line: String, row: String)] = []
        var fonts: [(name: String, line: String)] = []
        var seen: [String: String] = [:]
        var problems: [String] = []
        let base = assetsDir.standardizedFileURL.path + "/"
        for relative in files {
            let ext = (relative as NSString).pathExtension.lowercased()
            let isImage = imageExtensions.contains(ext)
            guard isImage || ext == "woff2" else {
                // Licenses and notes may sit next to fonts; anything else is a mistake.
                if ["txt", "md"].contains(ext) || relative.lowercased().contains("license") { continue }
                let hint = ext == "svg" ? "SVG files go in Public/ until the SVG pass lands"
                    : ["ttf", "otf", "woff"].contains(ext) ? "convert it to WOFF2"
                    : "Assets/ holds JPEG, PNG, WebP and GIF images and WOFF2 fonts"
                problems.append("error: \(base)\(relative): unsupported asset type .\(ext); \(hint)")
                continue
            }
            let name = identifier(for: relative)
            let kind = isImage ? "ImageAsset" : "FontFile"
            if let other = seen[kind + "." + name] {
                problems.append("error: \(base)\(relative): Assets/\(relative) and Assets/\(other) both map to \(kind).\(name)")
                continue
            }
            seen[kind + "." + name] = relative
            let bytes = try [UInt8](Data(contentsOf: assetsDir.appendingPathComponent(relative)))
            let hex = String(SHA256.hex(bytes).prefix(10))
            let hash = swiftLiteral(hex)
            let url = "Bundle.module.url(forResource: \(swiftLiteral("Assets/" + relative)), withExtension: nil)"
            do {
                if isImage {
                    guard !relative.contains("\t"), !relative.contains("\n"), !relative.contains("\"#") else {
                        problems.append("error: \(base)\(relative): image file names cannot contain tabs, line breaks or \"#")
                        continue
                    }
                    let header = try ImageHeader.read(bytes)
                    let row = [relative, header.format.rawValue, String(header.width), String(header.height), header.hasAlpha ? "1" : "0", hex].joined(separator: "\t")
                    images.append((name, """
                        /// `Assets/\(relative)`, \(header.width)×\(header.height) \(header.format.rawValue.uppercased())
                        static var \(name): ImageAsset { imageAssetTable.images[\(images.count)] }
                    """, row))
                } else {
                    let m = try FontMetricsReader.read(bytes)
                    let range = m.weightRange.map { "\($0.lowerBound)...\($0.upperBound)" } ?? "nil"
                    fonts.append((name, """
                        /// `Assets/\(relative)`, weight \(m.weightRange.map { "\($0.lowerBound)–\($0.upperBound)" } ?? String(m.weight))\(m.italic ? ", italic" : "")
                        static let \(name) = FontFile(
                            source: \(swiftLiteral(relative)), contentHash: \(hash),
                            metrics: FontMetrics(
                                unitsPerEm: \(m.unitsPerEm), ascender: \(m.ascender), descender: \(m.descender), lineGap: \(m.lineGap),
                                averageWidth: \(m.averageWidth), weight: \(m.weight), weightRange: \(range), italic: \(m.italic)
                            ),
                            url: \(url)
                        )
                    """))
                }
            } catch {
                problems.append("error: \(base)\(relative): \(error)")
            }
        }
        if !problems.isEmpty { throw Problem(messages: problems) }
        var lines = [
            "// Generated by SwiftAstroPlugin from Assets/. Do not edit.",
            "import Foundation",
            "import SwiftAstroAssets",
        ]
        if !images.isEmpty {
            // One raw string for every image: thousands of images compile as one literal.
            lines += ["", "private let imageAssetTable = ImageAssetTable(#\"\"\""]
            lines += images.map(\.row)
            lines += ["\"\"\"#, bundle: Bundle.module)", "", "extension ImageAsset {"]
            lines += images.map(\.line)
            lines.append("")
            lines.append("    /// Every image in Assets/, in path order.")
            lines.append("    static var all: [ImageAsset] { imageAssetTable.images }")
            lines.append("}")
        }
        if !fonts.isEmpty {
            lines += ["", "extension FontFile {"]
            lines += fonts.map(\.line)
            lines.append("}")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
