// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "ZeroTestsPackage",
    targets: [
        .target(name: "ZeroTestsPackage"),
        .testTarget(name: "ZeroTestsPackageTests", dependencies: ["ZeroTestsPackage"]),
    ]
)
