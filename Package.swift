// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacOptimizer",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "MacOptimizer",
            path: "Sources/MacOptimizer",
            linkerSettings: [.linkedFramework("IOKit")]
        )
    ]
)
