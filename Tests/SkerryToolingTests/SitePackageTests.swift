import Foundation
import SkerryScaffold
import Testing

/// `skerry dev` and `build` find the site in `swift package describe --type json`.
/// The fixtures keep the fields SwiftPM 6.4 prints for a static site and for a site with
/// a server whose SkerryServer is a target of the same package.
@Suite("site executables from swift package describe")
struct SitePackageTests {
    static let staticSite = #"""
    {"name": "blog", "products": [
      {"name": "BlogSite", "type": {"executable": null}, "targets": ["BlogSite"]},
      {"name": "BlogShared", "type": {"library": ["automatic"]}, "targets": ["BlogShared"]}],
     "targets": [
      {"name": "BlogSite", "type": "executable", "product_dependencies": ["cmark-gfm"], "target_dependencies": ["BlogShared"]},
      {"name": "BlogShared", "type": "library", "path": "Sources/BlogShared", "product_dependencies": ["Skerry", "SkerryPlugin"]},
      {"name": "BlogSiteTests", "type": "test", "target_dependencies": ["BlogSite"]}]}
    """#

    static let serverSite = #"""
    {"name": "site-with-server", "products": [
      {"name": "SkerryServer", "type": {"library": ["automatic"]}, "targets": ["SkerryServer"]},
      {"name": "SampleSite", "type": {"executable": null}, "targets": ["SampleSite"]},
      {"name": "migrate", "type": {"executable": null}, "targets": ["Migrate"]}],
     "targets": [
      {"name": "SkerryServer", "type": "library", "product_dependencies": ["Skerry", "Hummingbird"]},
      {"name": "SampleSite", "type": "executable", "product_dependencies": ["SampleSiteKit"], "target_dependencies": ["SkerryServer"]},
      {"name": "Migrate", "type": "executable", "product_dependencies": ["ArgumentParser"]}]}
    """#

    @Test func aStaticSiteReachesSkerryThroughALibrary() throws {
        let package = try SitePackage(describeJSON: Data(Self.staticSite.utf8))
        #expect(package.sites == [SitePackage.Site(product: "BlogSite", serves: false)])
        #expect(try package.site(named: nil).product == "BlogSite")
        #expect(package.publicFolders == ["BlogShared": "Sources/BlogShared/Public"])
    }

    @Test func aSiteWithAServerTargetServes() throws {
        let package = try SitePackage(describeJSON: Data(Self.serverSite.utf8))
        // The other executable does not use Skerry, so it is not a site.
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
