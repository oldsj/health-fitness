// swift-tools-version: 6.4
import PackageDescription

// How the week looks, for both apps: colors, icons, cells, the week and the stack. It is a
// package so that `swift test` can check it on a Mac without Xcode, and it knows nothing of
// Core: the apps turn a plan into the small values in WeekPiece.swift.
let package = Package(
    name: "Design",
    platforms: [.iOS(.v27), .watchOS(.v27), .macOS(.v27)],
    products: [.library(name: "Design", targets: ["Design"])],
    targets: [
        .target(name: "Design"),
        .testTarget(name: "DesignTests", dependencies: ["Design"]),
    ]
)
