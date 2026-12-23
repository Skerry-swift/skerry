import Foundation
import Skerry

// swift run skerry dev        serve at http://127.0.0.1:4321/ while you edit
// swift run skerry build      write the finished site to dist/
// swift run skerry preview    serve dist/ the way Cloudflare or Netlify will
let site = makeSite(url: ProcessInfo.processInfo.environment["SITE_URL"] ?? "https://example.com")
exit(await SiteCommand.run(site))
