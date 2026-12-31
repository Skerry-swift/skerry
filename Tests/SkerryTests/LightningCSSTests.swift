import Foundation
@testable import Skerry
import Testing

struct LightningCSSTests {
    /// A stand-in for the tool, so these run where it is not installed.
    private func fake(_ script: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "fake-lightningcss-\(UUID().uuidString)")
        try Data(("#!/bin/sh\n" + script + "\n").utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private func site() -> Site<TestRoute> {
        var site = makeTestSite()
        let css = PublicAsset(source: "styles.css", contents: Data(".a { & img { color: #ff0000 } }".utf8))
        site.stylesheets = [css]
        site.assets = [css]
        return site
    }

    @Test func aProcessedStylesheetReplacesTheOriginal() throws {
        var site = site()
        let original = site.stylesheets[0]
        // Writes its arguments where the stylesheet would go: $5 is the output file.
        try site.processStylesheets(with: LightningCSS(targets: "chrome >= 1", executable: fake("echo \"$@\" > \"$5\"")))
        let processed = site.stylesheets[0]
        #expect(String(decoding: try processed.data(), as: UTF8.self) == "--minify --targets chrome >= 1 --output-file out.css styles.css\n")
        #expect(processed.href != original.href)
        #expect(site.assets == [processed])
    }

    @Test func itsErrorsNameTheFile() throws {
        var site = site()
        let tool = try fake("echo 'unexpected }' >&2; exit 1")
        let error = #expect(throws: SiteBuildError.self) { try site.processStylesheets(with: LightningCSS(executable: tool)) }
        #expect(error?.problems == ["lightningcss failed on Public/styles.css: unexpected }"])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKERRY_TEST_LIGHTNINGCSS"] != nil))
    func theRealToolLowersNestingAndMinifies() throws {
        var site = site()
        let tool = URL(filePath: ProcessInfo.processInfo.environment["SKERRY_TEST_LIGHTNINGCSS"]!)
        try site.processStylesheets(with: LightningCSS(targets: "chrome >= 100", executable: tool))
        #expect(String(decoding: try site.stylesheets[0].data(), as: UTF8.self) == ".a img{color:red}")
    }
}
