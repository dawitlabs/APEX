// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "APEX",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "apex", targets: ["ApexCLI"]),
        .library(name: "ApexKit", targets: ["ApexCore", "ApexDiscovery", "ApexVerification", "ApexReporting"]),
    ],
    targets: [
        .target(name: "ApexCore"),
        .target(name: "ApexDiscovery", dependencies: ["ApexCore"]),
        .target(name: "ApexVerification", dependencies: ["ApexCore", "ApexDiscovery"]),
        .target(name: "ApexReporting", dependencies: ["ApexCore", "ApexDiscovery", "ApexVerification"]),
        .executableTarget(name: "ApexCLI", dependencies: ["ApexCore", "ApexDiscovery", "ApexVerification", "ApexReporting"]),
        .testTarget(name: "ApexCoreTests", dependencies: ["ApexCore"]),
        .testTarget(name: "ApexDiscoveryTests", dependencies: ["ApexDiscovery", "ApexCore"]),
        .testTarget(name: "ApexVerificationTests", dependencies: ["ApexVerification", "ApexCore", "ApexDiscovery"]),
        .testTarget(name: "ApexReportingTests", dependencies: ["ApexReporting", "ApexCore", "ApexVerification"]),
        .testTarget(name: "ApexCLITests", dependencies: ["ApexCore"]),
    ],
    swiftLanguageModes: [.v6]
)
