// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClaudeWorkersVision",
    platforms: [
        .macOS(.v14),
        .visionOS(.v2)
    ],
    products: [
        .library(
            name: "ClaudeWorkersVision",
            targets: ["ClaudeWorkersVision"]
        )
    ],
    dependencies: [
        .package(path: "../ClaudeWorkersShared")
    ],
    targets: [
        .target(
            name: "ClaudeWorkersVision",
            dependencies: ["ClaudeWorkersShared"],
            path: "Sources"
        )
    ]
)
