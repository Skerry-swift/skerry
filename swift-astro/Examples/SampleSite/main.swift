import Foundation
import SampleSiteKit
import SwiftAstro
import SwiftAstroServer

// swift run SampleSite build [--out dist]
// swift run SampleSite serve [--port 8080]
// A missing or malformed variable stops here, before anything is built or served.
let env = Env.loadOrExit(SampleEnv.self)
exit(await ServerCommand.run(makeSampleSite(env: env)))
