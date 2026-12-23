// swift-tools-version: 6.4
import PackageDescription

// Turns our own description of a run into a plan for Apple's Workout app. It is a package
// so that `swift test` can check it on a Mac without Xcode: WorkoutKit is in the macOS SDK.
let package = Package(
    name: "RunPlan",
    platforms: [.iOS(.v27), .watchOS(.v27), .macOS(.v27)],
    products: [.library(name: "RunPlan", targets: ["RunPlan"])],
    targets: [
        .target(name: "RunPlan"),
        .testTarget(name: "RunPlanTests", dependencies: ["RunPlan"]),
    ]
)
