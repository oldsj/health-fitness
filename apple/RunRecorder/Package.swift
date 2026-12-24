// swift-tools-version: 6.4
import PackageDescription

// Our own run recorder. `RunFollowing` knows the plan and where the runner is in it, and is tested on
// the Mac. `RunRecorder` is the part that needs a watch, and is empty everywhere else.
let package = Package(
    name: "RunRecorder",
    platforms: [.iOS(.v27), .watchOS(.v27), .macOS(.v27)],
    products: [
        .library(name: "RunFollowing", targets: ["RunFollowing"]),
        .library(name: "RunRecorder", targets: ["RunRecorder"]),
    ],
    dependencies: [.package(path: "../../packages/Core")],
    targets: [
        .target(name: "RunFollowing", dependencies: ["Core"]),
        .target(name: "RunRecorder", dependencies: ["RunFollowing"]),
        .testTarget(name: "RunFollowingTests", dependencies: ["RunFollowing", "Core"]),
    ]
)
