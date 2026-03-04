// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ClaudeWorkersVision",
    platforms: [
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
        ),
        .testTarget(
            name: "ClaudeWorkersVisionTests",
            dependencies: ["ClaudeWorkersVision"]
        )
    ]
)
