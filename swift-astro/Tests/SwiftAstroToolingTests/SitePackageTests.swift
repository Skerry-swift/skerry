import Foundation
import SwiftAstroScaffold
import Testing

/// `swift-astro dev` and `build` find the site in `swift package describe --type json`.
/// The fixtures keep the fields SwiftPM 6.4 prints for a static site and for a site with
/// a server whose SwiftAstroServer is a target of the same package (swift-astro-server).
@Suite("site executables from swift package describe")
struct SitePackageTests {
    static let staticSite = #"""
    {"name": "blog", "products": [
      {"name": "BlogSite", "type": {"executable": null}, "targets": ["BlogSite"]},
      {"name": "BlogShared", "type": {"library": ["automatic"]}, "targets": ["BlogShared"]}],
     "targets": [
      {"name": "BlogSite", "type": "executable", "product_dependencies": ["cmark-gfm"], "target_dependencies": ["BlogShared"]},
      {"name": "BlogShared", "type": "library", "product_dependencies": ["SwiftAstro", "SwiftAstroPlugin"]},
      {"name": "BlogSiteTests", "type": "test", "target_dependencies": ["BlogSite"]}]}
    """#

    static let serverSite = #"""
    {"name": "swift-astro-server", "products": [
      {"name": "SwiftAstroServer", "type": {"library": ["automatic"]}, "targets": ["SwiftAstroServer"]},
      {"name": "SampleSite", "type": {"executable": null}, "targets": ["SampleSite"]},
      {"name": "migrate", "type": {"executable": null}, "targets": ["Migrate"]}],
     "targets": [
      {"name": "SwiftAstroServer", "type": "library", "product_dependencies": ["SwiftAstro", "Hummingbird"]},
      {"name": "SampleSite", "type": "executable", "product_dependencies": ["SampleSiteKit"], "target_dependencies": ["SwiftAstroServer"]},
      {"name": "Migrate", "type": "executable", "product_dependencies": ["ArgumentParser"]}]}
    """#

    @Test func aStaticSiteReachesSwiftAstroThroughALibrary() throws {
        let package = try SitePackage(describeJSON: Data(Self.staticSite.utf8))
        #expect(package.sites == [SitePackage.Site(product: "BlogSite", serves: false)])
        #expect(try package.site(named: nil).product == "BlogSite")
    }

    @Test func aSiteWithAServerTargetServes() throws {
        let package = try SitePackage(describeJSON: Data(Self.serverSite.utf8))
        // The other executable does not use SwiftAstro, so it is not a site.
        #expect(package.sites == [SitePackage.Site(product: "SampleSite", serves: true)])
    }

    @Test func choosingNamesTheProblem() throws {
        let two = Self.staticSite.replacingOccurrences(of: #""targets": ["BlogShared"]}],"#, with: #""targets": ["BlogShared"]}, {"name": "Docs", "type": {"executable": null}, "targets": ["BlogShared"]}],"#)
        let package = try SitePackage(describeJSON: Data(two.utf8))
        #expect(package.sites.map(\.product) == ["BlogSite", "Docs"])
        #expect(throws: ScaffoldError.self) { try package.site(named: nil) }
        #expect(try package.site(named: "Docs").product == "Docs")
        #expect(throws: ScaffoldError.self) { try package.site(named: "Nope") }
        let none = try SitePackage(describeJSON: Data(#"{"products": [], "targets": []}"#.utf8))
        #expect(throws: ScaffoldError.self) { try none.site(named: nil) }
        #expect(throws: ScaffoldError.self) { try SitePackage(describeJSON: Data("warning: x".utf8)) }
    }
}
