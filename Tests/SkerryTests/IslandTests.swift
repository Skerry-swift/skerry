import Foundation
import Testing
import Elementary
import Skerry
@testable import SkerryIslands

struct IslandTests {
    @Test func theLoaderHoldsTheRuntimeAndTheModuleAddress() throws {
        let islands = Islands(wasm: Data([0, 97, 115, 109]), runtime: "class SwiftRuntime{}\nexport { SwiftRuntime };\n")
        let source = String(decoding: try islands.loader.data(), as: UTF8.self)
        #expect(source.contains("class SwiftRuntime{}"))
        #expect(!source.contains("export {"))
        #expect(source.contains(islands.wasm.href))
        #expect(source.contains(islands.wasm.integrity))
        #expect(islands.wasm.contentType == "application/wasm")
    }

    @Test func theCSPAllowsIslandsOnlyWhenTheSiteHasThem() {
        var policy = SecurityPolicy.strict
        func csp() -> String {
            policy.pageHeaders(stage: .production, target: .staticHost).first { $0.0 == "Content-Security-Policy" }!.1
        }
        #expect(csp().contains("script-src 'none'"))
        policy.allowIslandModules()
        #expect(csp().contains("script-src 'self' 'wasm-unsafe-eval'"))
    }
}
