// swift-tools-version: 6.4
import PackageDescription

// Reads a video of a lift and hands its frames to the Rust core, which measures the bar. tools/apple/rust-core.sh
// writes the framework and Sources/BarVideo/RustCore.swift. Its part for the Mac is only for `swift test`.
let package = Package(
    name: "BarVideo",
    platforms: [.iOS(.v27), .macOS(.v27)],
    products: [.library(name: "BarVideo", targets: ["BarVideo"])],
    targets: [
        .binaryTarget(name: "RustCore", path: "RustCore.xcframework"),
        .target(name: "BarVideo", dependencies: ["RustCore"]),
        .testTarget(name: "BarVideoTests", dependencies: ["BarVideo"]),
    ]
)
