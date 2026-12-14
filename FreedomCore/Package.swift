// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FreedomCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "FreedomCore", targets: ["FreedomCore"]),
    ],
    targets: [
        .target(name: "FreedomCore"),
        .testTarget(name: "FreedomCoreTests", dependencies: ["FreedomCore"]),
    ]
)
