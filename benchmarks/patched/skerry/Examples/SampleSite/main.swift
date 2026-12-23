import Foundation
import SampleSiteKit
import Skerry

// swift run SampleSite build [--out dist]
// swift run SampleSite serve [--port 8080]
exit(await SiteCommand.run(makeSampleSite()))
