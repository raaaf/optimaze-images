// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OptimizerCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "OptimizerCore", targets: ["OptimizerCore"]),
    ],
    targets: [
        .target(name: "OptimizerCore"),
        .testTarget(
            name: "OptimizerCoreTests",
            dependencies: ["OptimizerCore"]
        ),
    ]
)
