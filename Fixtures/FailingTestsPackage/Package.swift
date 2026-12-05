// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "FailingTestsPackage",
    targets: [
        .target(name: "FailingTestsPackage"),
        .testTarget(name: "FailingTestsPackageTests", dependencies: ["FailingTestsPackage"]),
    ]
)
