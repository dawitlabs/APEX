// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "APEX",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "apex", targets: ["ApexCLI"]),
        .library(
            name: "ApexKit",
            targets: ["ApexCore", "ApexDiscovery", "ApexVerification", "ApexSwift", "ApexKotlin", "ApexReporting"]
        ),
    ],
    targets: [
        // Shared domain vocabulary, configuration, evidence schema, process
        // execution and redaction. Knows nothing about any language.
        .target(name: "ApexCore"),
        // One read-only, language-aware walk producing a component inventory.
        .target(name: "ApexDiscovery", dependencies: ["ApexCore"]),
        // The adapter contract, the engine, the host probe and the shared
        // output parsers. Holds no ecosystem-specific verification logic.
        .target(name: "ApexVerification", dependencies: ["ApexCore", "ApexDiscovery"]),
        // Ecosystem adapters. Nothing depends on them but the CLI, so neither
        // reporting nor the engine can acquire a Swift or Kotlin assumption.
        .target(name: "ApexSwift", dependencies: ["ApexCore", "ApexDiscovery", "ApexVerification"]),
        .target(name: "ApexKotlin", dependencies: ["ApexCore", "ApexDiscovery", "ApexVerification"]),
        // Renders and compares evidence. Deliberately cannot execute anything:
        // it does not link the engine or either adapter.
        .target(name: "ApexReporting", dependencies: ["ApexCore", "ApexDiscovery"]),
        .executableTarget(
            name: "ApexCLI",
            dependencies: ["ApexCore", "ApexDiscovery", "ApexVerification", "ApexSwift", "ApexKotlin", "ApexReporting"]
        ),
        .testTarget(
            name: "ApexTests",
            dependencies: ["ApexCore", "ApexDiscovery", "ApexVerification", "ApexSwift", "ApexKotlin", "ApexReporting"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
