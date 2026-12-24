// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Core",
    platforms: [.iOS(.v27), .watchOS(.v27), .macOS(.v27)],
    products: [
        .library(name: "Core", targets: ["Core"]),
        // Reads the invented stories in vectors/. For tests and the app's invented mode only.
        .library(name: "Vectors", targets: ["Vectors"]),
    ],
    targets: [
        .target(name: "Core"),
        .target(name: "Vectors", dependencies: ["Core"]),
        // `swift run pick ../../vectors/days.json`
        .executableTarget(name: "pick", dependencies: ["Core", "Vectors"]),
        .testTarget(name: "CoreTests", dependencies: ["Core", "Vectors"]),
    ]
)
