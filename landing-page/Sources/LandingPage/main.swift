import Foundation
import SwiftAstro

// swift run LandingPage build [--out dist]
let site = makeSite(url: ProcessInfo.processInfo.environment["SITE_URL"] ?? "https://swift-astro.dev")
exit(await SiteCommand.run(site))
