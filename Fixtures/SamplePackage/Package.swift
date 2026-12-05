// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "SamplePackage",
    targets: [
        .target(name: "SamplePackage"),
        .testTarget(name: "SamplePackageTests", dependencies: ["SamplePackage"]),
    ]
)
