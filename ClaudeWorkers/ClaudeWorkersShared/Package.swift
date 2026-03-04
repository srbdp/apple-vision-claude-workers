// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClaudeWorkersShared",
    platforms: [
        .macOS(.v14),
        .visionOS(.v2)
    ],
    products: [
        .library(name: "ClaudeWorkersShared", targets: ["ClaudeWorkersShared"])
    ],
    targets: [
        .target(name: "ClaudeWorkersShared"),
        .testTarget(name: "ClaudeWorkersSharedTests", dependencies: ["ClaudeWorkersShared"])
    ]
)
