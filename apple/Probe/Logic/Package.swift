// swift-tools-version: 6.4
import PackageDescription

// Kept apart from Apple's frameworks so that it can be tested. `ProbeLogic` is the test app's counting and goes away with
// it. `LiftFilm` is the level and the recordings of a filmed lift, and the real app has it too.
let package = Package(
    name: "ProbeLogic",
    platforms: [.iOS(.v27), .watchOS(.v27), .macOS(.v27)],
    products: [
        .library(name: "ProbeLogic", targets: ["ProbeLogic"]),
        .library(name: "LiftFilm", targets: ["LiftFilm"]),
    ],
    targets: [
        .target(name: "ProbeLogic"),
        .testTarget(name: "ProbeLogicTests", dependencies: ["ProbeLogic"]),
        .target(name: "LiftFilm"),
        .testTarget(name: "LiftFilmTests", dependencies: ["LiftFilm"]),
    ]
)
