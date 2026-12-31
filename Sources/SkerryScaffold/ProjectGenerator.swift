import Foundation

/// The project templates `skerry new` can write. Every one is static-only: it depends
/// on Skerry alone, never on its Server or Database trait.
public enum ProjectTemplate: String, CaseIterable, Sendable {
    case landing, blog, docs, app

    public var summary: String {
        switch self {
        case .landing: "A one-page product site with a feature grid, questions and a privacy page."
        case .blog: "A blog with posts in Markdown, tags, drafts, a feed and an about page."
        case .docs: "A documentation site in Markdown, with a sidebar and a contents list."
        case .app: "A website for an iPhone or Mac app: home, support and privacy. A placeholder until `AppSite` ships in skerry-apple."
        }
    }

    /// The Skerry traits its pages need.
    var traits: [String] { self == .blog || self == .docs ? ["Content"] : [] }

    /// Template-specific rows for the project README's file table.
    var files: [(String, String)] {
        switch self {
        case .landing: [
            ("HomePage.swift", "The home page and the not-found page. The feature cards come from the `features` list."),
            ("PrivacyPage.swift", "The privacy policy, with the date it was last updated."),
        ]
        case .blog: [
            ("Content/posts/", "The posts, one Markdown file each. Add a file to publish it."),
            ("Content/pages/about.md", "The about page's text."),
            ("Posts.swift", "What the lines at the top of a post hold, which posts are shown, and the feed."),
            ("PostList.swift", "The post list, dates and tag links that pages share."),
            ("Pages.swift", "The home page, the post page, the tag page, the about page and the not-found page."),
        ]
        case .docs: [
            ("Content/docs/", "The documentation, one Markdown file per page. The lines at the top set its sidebar group and order."),
            ("Guides.swift", "What those lines hold, and the sidebar's groups."),
            ("Pages.swift", "The home page, the documentation page with its sidebar and contents list, and the not-found page."),
        ]
        case .app: [
            ("AppInfo.swift", "The app's name, tagline and App Store link, used by every page."),
            ("Pages.swift", "Home, support, privacy and the not-found page."),
        ]
        }
    }
}

public struct ScaffoldError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// Where a new project gets Skerry from.
public enum SkerrySource: Sendable, Equatable {
    /// The newest published Skerry: `latestRelease`, or `main` while there is none.
    case published
    /// A copy on this machine: the folder holding Skerry's `Package.swift`.
    case local(URL)

    /// The newest release's version, such as `"0.2.1"`. Set it in the commit that is tagged,
    /// so the tool in every release makes sites that ask for that release.
    static let latestRelease: String? = "0.2.1"

    static let url = "https://github.com/Skerry-swift/skerry.git"

    /// The `.package(…)` line for a published Skerry. Before 1.0 a minor version may break a
    /// site, so a site takes only patches until its owner changes the number.
    static func publishedDependency(release: String? = latestRelease, traits: [String] = []) -> String {
        let version = release.map { ".upToNextMinor(from: \"\($0)\")" } ?? "branch: \"main\""
        return ".package(url: \"\(url)\", \(version)\(list(traits)))"
    }

    /// `, traits: ["Content"]`, or nothing.
    static func list(_ traits: [String]) -> String {
        traits.isEmpty ? "" : ", traits: [" + traits.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
    }
}

/// Writes a new Skerry project from a template.
public struct ProjectGenerator: Sendable {
    /// The package name and folder, such as `my-site`.
    public let name: String
    public let template: ProjectTemplate
    /// The site's name as pages show it: `my-site` becomes `My Site` unless one is given.
    public let siteName: String
    /// The `.package(…)` line for Skerry in the new `Package.swift`.
    public let dependency: String
    /// What the new `Package.swift` calls Skerry in `.product(name:package:)`: `skerry`, from
    /// its URL, or a local copy's folder name, so a clone checked out as `/src` is `src`.
    public let packageIdentity: String

    /// - Parameters:
    ///   - skerry: where the project gets Skerry from. A local copy's path is written relative
    ///     to the new project when it is nearby, such as `../skerry`, and as an absolute path
    ///     otherwise.
    ///   - destination: the folder the project will be created in.
    ///   - siteName: the name pages show, when it is not the one made from `name`.
    public init(name: String, template: ProjectTemplate, siteName: String? = nil, skerry: SkerrySource = .published, destination: URL) throws {
        try Self.validate(name: name)
        if let siteName {
            // It is written into Swift string literals and quoted Markdown frontmatter as it is.
            guard !siteName.allSatisfy(\.isWhitespace), !siteName.contains(where: { $0 == "\"" || $0 == "\\" || $0.isNewline }) else {
                throw ScaffoldError("the site name cannot be empty or hold quotes, backslashes or line breaks")
            }
        }
        self.siteName = siteName ?? Self.siteName(for: name)
        self.name = name
        self.template = template
        switch skerry {
        case .published:
            dependency = SkerrySource.publishedDependency(traits: template.traits)
            packageIdentity = "skerry"
        case .local(let path):
            let relative = Self.relativePath(from: destination.appending(path: name), to: path)
            dependency = ".package(path: \"\(relative)\"\(SkerrySource.list(template.traits)))"
            // SwiftPM goes by the folder the path really leads to, as `relativePath` does.
            packageIdentity = path.standardizedFileURL.resolvingSymlinksInPath().lastPathComponent.lowercased()
        }
    }

    /// The executable target and module name: `my-site` becomes `MySite`.
    public var targetName: String { Self.targetName(for: name) }

    static func targetName(for name: String) -> String {
        name.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined()
    }

    static func siteName(for name: String) -> String {
        name.split(whereSeparator: { $0 == "-" || $0 == "_" })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    /// Module names the new target cannot take, because the package imports them.
    static let reservedNames: Set<String> = [
        "Skerry", "SkerryContent", "SkerryShared", "SkerryTesting", "SkerryHTTP", "Elementary",
        "Foundation", "Testing", "XCTest", "Route", "Site", "Swift",
    ]

    static func validate(name: String) throws {
        guard let first = name.first, first.isASCII, first.isLetter else {
            throw ScaffoldError("the project name must start with a letter, like my-site")
        }
        guard name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
            throw ScaffoldError("the project name can only use letters, digits, - and _, like my-site")
        }
        let target = targetName(for: name)
        guard !reservedNames.contains(target) else {
            throw ScaffoldError("\(name) would make a module named \(target), which clashes with a module the site imports; pick another name")
        }
    }

    /// Every file of the project, as paths relative to its folder and their contents.
    public func files() throws -> [(path: String, contents: String)] {
        guard let root = Bundle.module.resourceURL?.appending(path: "Templates") else {
            throw ScaffoldError("the templates are missing from the Skerry tool's bundle")
        }
        var byPath: [String: URL] = [:]
        for layer in ["common", template.rawValue] {
            let base = root.appending(path: layer)
            guard let enumerator = FileManager.default.enumerator(atPath: base.path) else { continue }
            for case let relative as String in enumerator {
                let url = base.appendingPathComponent(relative)
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                byPath[relative] = url
            }
        }
        return try byPath.keys.sorted().map { key in
            let text = try String(contentsOf: byPath[key]!, encoding: .utf8)
            return (outputPath(key), substitute(text))
        }
    }

    /// Writes the project into `destination/name` and returns the paths it wrote.
    @discardableResult
    public func write(into destination: URL) throws -> [String] {
        let folder = destination.appending(path: name)
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.path), let contents = try? fm.contentsOfDirectory(atPath: folder.path), !contents.isEmpty {
            throw ScaffoldError("\(folder.path) already exists and is not empty")
        }
        let files = try files()
        for file in files {
            let url = folder.appending(path: file.path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.contents.utf8).write(to: url)
        }
        return files.map(\.path)
    }

    private func outputPath(_ templatePath: String) -> String {
        var path = templatePath.replacingOccurrences(of: "__Target__", with: targetName)
        if path.hasSuffix(".template") { path = String(path.dropLast(".template".count)) }
        // SwiftPM drops dot files from resource bundles, so they are stored without the dot.
        if path == "gitignore" { path = ".gitignore" }
        return path
    }

    private func substitute(_ text: String) -> String {
        let rows = template.files.map { "| `Sources/\(targetName)/\($0.0)` | \($0.1) |\n" }.joined()
        return text
            .replacingOccurrences(of: "{{PackageName}}", with: name)
            .replacingOccurrences(of: "{{Target}}", with: targetName)
            .replacingOccurrences(of: "{{SiteName}}", with: siteName)
            .replacingOccurrences(of: "{{SkerryDependency}}", with: dependency)
            .replacingOccurrences(of: "{{SkerryPackage}}", with: packageIdentity)
            .replacingOccurrences(of: "{{TemplateSummary}}", with: template.summary)
            .replacingOccurrences(of: "{{TemplateFiles}}", with: rows)
    }

    /// A relative path from one folder to another, such as `../skerry`.
    static func relativePath(from: URL, to: URL) -> String {
        // The new folder does not exist yet, so resolve symlinks (macOS's /tmp, say) on its parent.
        let start = from.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().pathComponents + [from.lastPathComponent]
        let target = to.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        var common = 0
        while common < start.count, common < target.count, start[common] == target[common] { common += 1 }
        let ups = start.count - common
        // Far apart (only / in common, say), a relative path is harder to read than the real one.
        if ups > 3 { return "/" + target.dropFirst().joined(separator: "/") }
        let parts = Array(repeating: "..", count: ups) + target[common...]
        return parts.isEmpty ? "." : parts.joined(separator: "/")
    }
}
