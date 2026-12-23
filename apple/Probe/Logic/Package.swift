// swift-tools-version: 6.4
import PackageDescription

// The test app's counting, kept apart from Apple's frameworks so it can be tested.
// Goes away with the test app.
let package = Package(
    name: "ProbeLogic",
    platforms: [.iOS(.v27), .watchOS(.v27), .macOS(.v27)],
    products: [.library(name: "ProbeLogic", targets: ["ProbeLogic"])],
    targets: [
        .target(name: "ProbeLogic"),
        .testTarget(name: "ProbeLogicTests", dependencies: ["ProbeLogic"]),
    ]
)
