// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "MixedCore",
    targets: [
        .target(name: "MixedCore"),
        .testTarget(name: "MixedCoreTests", dependencies: ["MixedCore"]),
    ]
)
