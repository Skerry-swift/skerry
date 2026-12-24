import Foundation

/// The site executables of a package, read from SwiftPM's description of it for tools
/// (`swift package describe --type json`): every executable product whose target reaches
/// Skerry, and whether it also reaches SkerryServer.
public struct SitePackage: Sendable {
    public struct Site: Sendable, Equatable {
        public let product: String
        /// Links SkerryServer, so its own `dev` renders every route on request.
        public let serves: Bool

        public init(product: String, serves: Bool) {
            self.product = product
            self.serves = serves
        }
    }

    public let sites: [Site]
    /// Where each target keeps its `Public/` files, whether or not it has any: target name to
    /// a path relative to the package.
    public let publicFolders: [String: String]

    public init(describeJSON data: Data) throws {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let products = json["products"] as? [[String: Any]],
              let targets = json["targets"] as? [[String: Any]]
        else { throw ScaffoldError("`swift package describe --type json` printed something other than a package description") }
        var byName: [String: [String: Any]] = [:]
        for target in targets {
            if let name = target["name"] as? String { byName[name] = target }
        }
        publicFolders = byName.compactMapValues { target in
            (target["path"] as? String).map { $0 + "/Public" }
        }
        // The product and target names a target reaches through this package's targets.
        func reach(_ name: String, into reached: inout Set<String>) {
            guard reached.insert(name).inserted, let target = byName[name] else { return }
            reached.formUnion(target["product_dependencies"] as? [String] ?? [])
            for dependency in target["target_dependencies"] as? [String] ?? [] { reach(dependency, into: &reached) }
        }
        sites = products.compactMap { product in
            guard let name = product["name"] as? String,
                  let type = product["type"] as? [String: Any], type.keys.contains("executable"),
                  let main = (product["targets"] as? [String])?.first
            else { return nil }
            var reached: Set<String> = []
            reach(main, into: &reached)
            guard reached.contains("Skerry") || reached.contains("SkerryServer") else { return nil }
            return Site(product: name, serves: reached.contains("SkerryServer"))
        }
    }

    /// The site named by `--product`, or the only one.
    public func site(named product: String?) throws -> Site {
        if let product {
            guard let site = sites.first(where: { $0.product == product }) else {
                throw ScaffoldError("no executable named \(product) uses Skerry; the sites here are \(sites.map(\.product).joined(separator: ", "))")
            }
            return site
        }
        switch sites.count {
        case 1: return sites[0]
        case 0: throw ScaffoldError("this package has no executable that depends on Skerry; create one with `skerry new`")
        default: throw ScaffoldError("several executables use Skerry (\(sites.map(\.product).joined(separator: ", "))); pick one with --product")
        }
    }
}
