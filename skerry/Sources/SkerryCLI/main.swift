import Foundation
import SkerryHTTP
import SkerryScaffold

// The `skerry` tool: creates projects, and builds, serves and previews them. Inside a
// project it runs with `swift run skerry dev|build|preview`; `new` needs no project of
// its own, so it runs from a Skerry checkout:
//
//     swift run --package-path <checkout>/skerry skerry new my-site --template blog
//     swift run --package-path <checkout>/skerry skerry preview --dist my-site/dist

let usage = """
    usage: skerry new <name> [--template \(ProjectTemplate.allCases.map(\.rawValue).joined(separator: "|"))] [--skerry <path>]
           skerry dev [--port 4321] [--host 127.0.0.1] [--product <name>]
           skerry build [--out dist] [--product <name>]
           skerry preview [--dist dist] [--port 4321] [--host 127.0.0.1]
           skerry templates

    """

/// This checkout's Skerry package, which new projects depend on by path.
let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

var arguments = Array(CommandLine.arguments.dropFirst())

@MainActor func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    let value = arguments[index + 1]
    arguments.removeSubrange(index...index + 1)
    return value
}

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("skerry: \(message)\n".utf8))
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
    let skerry = option("--skerry").map { URL(fileURLWithPath: $0, relativeTo: cwd) } ?? checkout
    guard FileManager.default.fileExists(atPath: skerry.appending(path: "Package.swift").path) else {
        fail("no Skerry package at \(skerry.path); pass --skerry <path to the Skerry folder of your checkout>", code: 64)
    }
    guard let name = arguments.first, !name.hasPrefix("-") else { fail("name the project: skerry new my-site\n\(usage)", code: 64) }
    do {
        let generator = try ProjectGenerator(name: name, template: template, skerryPath: skerry, destination: cwd)
        let files = try generator.write(into: cwd)
        print("Created \(name)/ from the \(template.rawValue) template (\(files.count) files). \(template.summary)")
        print("""

            Next:
              cd \(name)
              swift run skerry dev       # serve at http://127.0.0.1:4321/ while you edit
              swift run skerry build     # write the finished site to dist/
              swift run skerry preview   # serve dist/ the way Cloudflare or Netlify will

            The first build fetches and compiles skerry, which takes 10–30 s.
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
