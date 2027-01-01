// swift-tools-version: 6.4
import PackageDescription

// Asks the rules in the Rust core about a week that somebody else made, such as one that Claude suggested. For the
// iPhone only. The joined core is in BarVideo, which was the first to need it.
let package = Package(
    name: "RustRules",
    platforms: [.iOS(.v27), .macOS(.v27)],
    products: [.library(name: "RustRules", targets: ["RustRules"])],
    dependencies: [
        .package(path: "../../packages/Core"),
        .package(path: "../../packages/Store"),
        .package(path: "../AppLogic"),
        .package(path: "../BarVideo"),
    ],
    targets: [
        .target(name: "RustRules", dependencies: ["Core", "Store", "AppLogic", "BarVideo"]),
        .testTarget(
            name: "RustRulesTests",
            dependencies: ["RustRules", "AppLogic", .product(name: "Invented", package: "AppLogic")]),
    ]
)
