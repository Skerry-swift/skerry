import Foundation
import SwiftAstroHTTP
import SwiftAstroScaffold

// The `swift-astro` tool: creates projects, and builds, serves and previews them. Inside a
// project it runs with `swift run swift-astro dev|build|preview`; `new` needs no project of
// its own, so it runs from a swift-astro checkout:
//
//     swift run --package-path <checkout>/swift-astro swift-astro new my-site --template blog
//     swift run --package-path <checkout>/swift-astro swift-astro preview --dist my-site/dist

let usage = """
    usage: swift-astro new <name> [--template \(ProjectTemplate.allCases.map(\.rawValue).joined(separator: "|"))] [--swift-astro <path>]
           swift-astro dev [--port 4321] [--host 127.0.0.1] [--product <name>]
           swift-astro build [--out dist] [--product <name>]
           swift-astro preview [--dist dist] [--port 4321] [--host 127.0.0.1]
           swift-astro templates

    """

/// This checkout's swift-astro package, which new projects depend on by path.
let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

var arguments = Array(CommandLine.arguments.dropFirst())

@MainActor func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    let value = arguments[index + 1]
    arguments.removeSubrange(index...index + 1)
    return value
}

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("swift-astro: \(message)\n".utf8))
    exit(code)
}

let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)

switch arguments.first {
case "new":
    arguments.removeFirst()
    let templateName = option("--template") ?? "landing"
    guard let template = ProjectTemplate(rawValue: templateName) else {
        fail("unknown template \(templateName); choose one of \(ProjectTemplate.allCases.map(\.rawValue).joined(separator: ", "))", code: 64)
    }
    let swiftAstro = option("--swift-astro").map { URL(fileURLWithPath: $0, relativeTo: cwd) } ?? checkout
    guard FileManager.default.fileExists(atPath: swiftAstro.appending(path: "Package.swift").path) else {
        fail("no swift-astro package at \(swiftAstro.path); pass --swift-astro <path to the swift-astro folder of your checkout>", code: 64)
    }
    guard let name = arguments.first, !name.hasPrefix("-") else { fail("name the project: swift-astro new my-site\n\(usage)", code: 64) }
    do {
        let generator = try ProjectGenerator(name: name, template: template, swiftAstroPath: swiftAstro, destination: cwd)
        let files = try generator.write(into: cwd)
        print("Created \(name)/ from the \(template.rawValue) template (\(files.count) files). \(template.summary)")
        print("""

            Next:
              cd \(name)
              swift run swift-astro dev       # serve at http://127.0.0.1:4321/ while you edit
              swift run swift-astro build     # write the finished site to dist/
              swift run swift-astro preview   # serve dist/ the way Cloudflare or Netlify will

            The first build fetches and compiles swift-astro, which takes 10–30 s.
            """)
    } catch {
        fail("\(error)")
    }

case "dev", "build":
    let command = arguments.removeFirst()
    let product = option("--product")
    do {
        let runner = try SiteRunner(directory: cwd, product: product)
        if command == "dev" {
            try await runner.dev(arguments: arguments)
        } else {
            try runner.release(arguments: arguments)
        }
    } catch {
        fail("\(error)")
    }

case "preview":
    arguments.removeFirst()
    let dist = URL(fileURLWithPath: option("--dist") ?? "dist", isDirectory: true, relativeTo: cwd)
    let host = option("--host") ?? "127.0.0.1"
    let port = option("--port").flatMap(Int.init) ?? 4321
    exit(await StaticSitePreview.serve(directory: dist, host: host, port: port))

case "templates":
    for template in ProjectTemplate.allCases {
        print("\(template.rawValue.padding(toLength: 9, withPad: " ", startingAt: 0)) \(template.summary)")
    }

case "help", "--help", "-h", nil:
    print(usage, terminator: "")

case let command?:
    fail("unknown command \(command)\n\(usage)", code: 64)
}
