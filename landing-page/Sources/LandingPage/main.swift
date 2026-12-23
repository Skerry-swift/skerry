import Foundation
import Skerry

// swift run LandingPage build [--out dist]
let site = makeSite(url: ProcessInfo.processInfo.environment["SITE_URL"] ?? "https://skerry-swift.github.io")
exit(await SiteCommand.run(site))
