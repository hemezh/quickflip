// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "QuickFlip",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FlipCore"),
        .executableTarget(name: "QuickFlip", dependencies: ["FlipCore"]),
        .testTarget(name: "FlipCoreTests", dependencies: ["FlipCore"])
    ]
)
