import Foundation
import SwiftAstro

// swift package --disable-sandbox astro dev     serve at http://127.0.0.1:4321/ while you edit
// swift run -c release {{Target}} build             write the finished site to dist/
// swift run swift-astro preview                 serve dist/ the way Cloudflare or Netlify will
let site = makeSite(url: ProcessInfo.processInfo.environment["SITE_URL"] ?? "https://example.com")
exit(await SiteCommand.run(site))
