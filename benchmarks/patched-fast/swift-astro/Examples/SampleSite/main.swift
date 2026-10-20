import Foundation
import SampleSiteKit
import SwiftAstro

// swift run SampleSite build [--out dist]
// swift run SampleSite serve [--port 8080]
exit(await SiteCommand.run(makeSampleSite()))
