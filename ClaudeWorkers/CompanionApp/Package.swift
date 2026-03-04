// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CompanionApp",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(path: "../ClaudeWorkersShared")
    ],
    targets: [
        .executableTarget(
            name: "CompanionApp",
            dependencies: [
                .product(name: "ClaudeWorkersShared", package: "ClaudeWorkersShared")
            ],
            path: "Sources"
        )
    ]
)
