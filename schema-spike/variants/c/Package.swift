// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SchemaSpikeC",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SchemaOrgActions", dependencies: ["SchemaOrgCore"]),
        .target(name: "SchemaOrgCommerce", dependencies: ["SchemaOrgCore"]),
        .target(name: "SchemaOrgCore", dependencies: []),
        .target(name: "SchemaOrgCreativeWorks", dependencies: ["SchemaOrgCore"]),
        .target(name: "SchemaOrgEvents", dependencies: ["SchemaOrgCore"]),
        .target(name: "SchemaOrgHealth", dependencies: ["SchemaOrgCore"]),
        .target(name: "SchemaOrgIntangibles", dependencies: ["SchemaOrgCore"]),
        .target(name: "SchemaOrgPlacesOrganizations", dependencies: ["SchemaOrgCore"]),
        .target(name: "SchemaOrg", dependencies: ["SchemaOrgActions", "SchemaOrgCommerce", "SchemaOrgCore", "SchemaOrgCreativeWorks", "SchemaOrgEvents", "SchemaOrgHealth", "SchemaOrgIntangibles", "SchemaOrgPlacesOrganizations"]),
        .executableTarget(name: "App", dependencies: ["SchemaOrg"]),
    ],
    swiftLanguageModes: [.v5]
)
