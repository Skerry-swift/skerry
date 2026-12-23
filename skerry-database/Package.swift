// swift-tools-version: 6.2
import PackageDescription

// Databases for Skerry: SQLite and Postgres behind `context.db`, with migrations and a
// fresh database per test. A package of its own, so sites without a database never resolve
// or compile the drivers and SwiftNIO.
let package = Package(
    name: "skerry-database",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SkerryDatabase", targets: ["SkerryDatabase"]),
    ],
    dependencies: [
        .package(name: "skerry", path: ".."),
        .package(url: "https://github.com/vapor/sqlite-nio.git", from: "1.12.0"),
        .package(url: "https://github.com/vapor/postgres-nio.git", from: "1.29.0"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.30.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.80.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.6.0"),
    ],
    targets: [
        .target(
            name: "SkerryDatabase",
            dependencies: [
                .product(name: "Skerry", package: "skerry"),
                .product(name: "SQLiteNIO", package: "sqlite-nio"),
                .product(name: "PostgresNIO", package: "postgres-nio"),
                .product(name: "NIOSSL", package: "swift-nio-ssl"),
                .product(name: "Logging", package: "swift-log"),
            ]
        ),
        .testTarget(
            name: "SkerryDatabaseTests",
            dependencies: [
                "SkerryDatabase",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "Skerry", package: "skerry"),
                .product(name: "SkerryActions", package: "skerry"),
            ]
        ),
    ]
)
