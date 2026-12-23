// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Store",
    platforms: [.iOS(.v27), .watchOS(.v27), .macOS(.v27)],
    products: [.library(name: "Store", targets: ["Store"])],
    dependencies: [
        .package(path: "../Core"),
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1"),
    ],
    targets: [
        .target(
            name: "Store",
            dependencies: ["Core", .product(name: "GRDB", package: "GRDB.swift")]
        ),
        .testTarget(name: "StoreTests", dependencies: ["Store"]),
    ]
)
