import Elementary
import Foundation
import Skerry

/// A site's compiled islands: one WebAssembly module and the JavaScript that runs it.
///
/// Set it after `site.security`:
/// ```swift
/// site.islands = try Islands(directory: URL(filePath: "Client/dist"))
/// ```
public struct Islands: SiteExtension {
    let wasm: PublicAsset
    let loader: PublicAsset

    /// Reads `App.wasm` and `runtime.js`, as `swift package js` writes them.
    public init(directory: URL) throws {
        let module = try Data(contentsOf: directory.appending(path: "App.wasm"))
        let runtime = try String(contentsOf: directory.appending(path: "runtime.js"), encoding: .utf8)
        self.init(wasm: module, runtime: runtime)
    }

    public init(wasm module: Data, runtime: String) {
        let wasm = PublicAsset(source: "islands.wasm", contents: module)
        // One file, so that one `integrity` covers all the script the page runs.
        let script = runtime.replacingOccurrences(of: "export { SwiftRuntime };", with: "")
        self.wasm = wasm
        self.loader = PublicAsset(
            source: "islands.js",
            contents: Data((script + Loader.source(wasm: PageRendering.href(wasm.href), integrity: wasm.integrity)).utf8)
        )
    }

    public var assets: [PublicAsset] { [wasm, loader] }

    /// The loader's `<script>`, written once per page.
    func script(for island: String) -> LoaderScript {
        PageRendering.record(IslandUse(name: island))
        return LoaderScript(loader: loader)
    }

    public func build(_ pages: [RenderedPageRecords], output: any BuildOutput, context: ExtensionBuildContext) async throws -> ExtensionBuildResult {
        var contributors: [String: [RouteWeight.Contributor]] = [:]
        var weights = [
            try weight(of: loader, .js, name: "island loader"),
            try weight(of: wasm, .wasm, name: "islands.wasm"),
        ]
        for i in weights.indices { weights[i].raisesBudget = true }
        for page in pages where page.records.contains(where: { $0 is IslandUse }) {
            if let path = page.path { contributors[path] = weights }
        }
        return ExtensionBuildResult(contributors: contributors)
    }

    private func weight(of asset: PublicAsset, _ kind: RouteWeight.Kind, name: String) throws -> RouteWeight.Contributor {
        let data = try asset.data()
        return RouteWeight.Contributor(kind: kind, name: name, size: ByteSize(bytes: ByteMeasure.estimate(data)), uncompressed: data.count)
    }
}

private final class LoaderWritten: Sendable {}

struct LoaderScript: HTML, Sendable {
    let loader: PublicAsset

    var body: some HTML {
        if PageRendering.uniqueID("sk-island-loader") == "sk-island-loader" {
            script(.type(.module), .src(PageRendering.href(loader.href)), .integrity(loader.integrity)) {}
        }
    }
}

extension Site {
    public var islands: Islands? {
        get { siteExtension(Islands.self) }
        set {
            guard let newValue else { return }
            setSiteExtension(newValue)
            security.allowIslandModules()
        }
    }
}
