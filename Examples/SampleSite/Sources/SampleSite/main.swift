import Foundation
import SampleSiteKit
import Skerry
import SkerryImages
import SkerryServer

// swift run SampleSite build [--out dist]
// swift run SampleSite serve [--port 8080]
// A missing or malformed variable stops here, before anything is built or served.
let env = Env.loadOrExit(SampleEnv.self)
var site = makeSampleSite(env: env)
site.imageEncoder = .libvips
exit(await ServerCommand.run(site))
