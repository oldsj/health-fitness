// swift-tools-version: 6.4
import PackageDescription

// What the phone and watch apps do that isn't a screen, so that it can be tested without Xcode.
let package = Package(
    name: "AppLogic",
    platforms: [.iOS(.v27), .watchOS(.v27), .macOS(.v27)],
    products: [
        .library(name: "AppLogic", targets: ["AppLogic"]),
        // Invented workouts and sore spots. For tests and the test copy only.
        .library(name: "Invented", targets: ["Invented"]),
    ],
    dependencies: [
        .package(path: "../../packages/Core"),
        .package(path: "../../packages/Store"),
        .package(path: "../RunPlan"),
        .package(path: "../RunRecorder"),
    ],
    targets: [
        .target(
            name: "AppLogic",
            dependencies: [
                "Core", "Store", "RunPlan", .product(name: "RunFollowing", package: "RunRecorder"),
            ]),
        .target(name: "Invented", dependencies: ["AppLogic", .product(name: "Vectors", package: "Core")]),
        .testTarget(name: "AppLogicTests", dependencies: ["AppLogic", "Invented"]),
    ]
)
