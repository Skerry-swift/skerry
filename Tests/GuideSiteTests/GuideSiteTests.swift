#if Server && Database && Content
import Foundation
import Skerry
import SkerryDatabase
import SkerryTesting
import Testing
@testable import GuideSite

@Suite struct GuideSiteTests {
    @Test func everyPageRenders() async throws {
        var site = try makeFullSite(env: Env.load(AppEnv.self, from: ["SESSION_KEY": String(repeating: "k", count: 40)]))
        site.stage = .development
        site.database = .temporary(migrations: migrations)
        let check = try await checkEveryRoute(site)
        #expect(check.prerendered.sorted() == ["/", "/about/", "/archive/2025/", "/archive/2026/", "/contact/thanks/", "/posts/hello-world/", "/posts/second-post/"])
        #expect(try await render(Route.search(query: "second"), in: site).contains("A second post"))
        #expect(try await render(Route.contact, in: site).contains("Your email address"))

        let db = try #require(site.database)
        try await db.query("INSERT INTO entries (id, name, signed_at) VALUES ('1', 'Grace', \(Date()))")
        try await rename("1", to: "Ada", in: db)
        #expect(try await render(Route.guestbook, in: site).contains("Ada, "))
    }

    /// Every Swift and manifest sample in the documentation is code from this site or the
    /// sample site, so it compiles. Indentation may differ, and `// …` stands for lines left
    /// out. `<!-- unchecked: why -->` above a block excuses it.
    @Test func theDocumentationShowsCodeThatCompiles() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func lines(_ text: some StringProtocol) -> [String] {
            text.split(separator: "\n").map { $0.split(separator: " ").joined(separator: " ") }.filter { !$0.isEmpty }
        }
        var sources: [[String]] = []
        for folder in ["Examples/GuideSite", "Examples/SampleSiteKit", "Examples/SampleSite/Sources/SampleSite", "Tests/GuideSiteTests"] {
            let url = root.appending(path: folder)
            for name in try FileManager.default.contentsOfDirectory(atPath: url.path) where name.hasSuffix(".swift") || name == "routes.manifest" {
                sources.append(lines(try String(contentsOf: url.appending(path: name), encoding: .utf8)))
            }
        }
        func isShown(_ part: [String]) -> Bool {
            sources.contains { source in source.indices.contains { source[$0...].starts(with: part) } }
        }

        let docs = root.appending(path: "landing-page/Sources/LandingPage/Content/docs")
        var checked = 0
        for file in try FileManager.default.contentsOfDirectory(atPath: docs.path) where file.hasSuffix(".md") {
            let text = try String(contentsOf: docs.appending(path: file), encoding: .utf8)
            for match in text.matches(of: /(<!-- unchecked: .+ -->\n)?```(swift|manifest)\n((?s:.*?))\n```/) where match.1 == nil {
                for part in lines(match.3).split(separator: "// …") {
                    #expect(isShown(Array(part)), "\(file) shows code that is in no example:\n\(part.joined(separator: "\n"))")
                    checked += 1
                }
            }
        }
        #expect(checked > 50)
    }
}
#endif
