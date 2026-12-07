// swift-tools-version:6.1
import PackageDescription

// Trailmark is an invented activity-tracking application, written for APEX's
// own demonstrations. It is not derived from any product.
//
// The dependency from TrailmarkCore to TrailmarkData is the architecture
// defect this fixture carries. It is declared here deliberately: the package
// compiles, so the violation is a policy breach rather than a build error,
// which is the case a lexical architecture rule exists to catch.
let package = Package(
    name: "Trailmark",
    products: [
        .library(name: "TrailmarkFeature", targets: ["TrailmarkFeature"])
    ],
    targets: [
        .target(name: "TrailmarkCore", dependencies: ["TrailmarkData"]),
        .target(name: "TrailmarkData", dependencies: []),
        .target(name: "TrailmarkFeature", dependencies: ["TrailmarkCore", "TrailmarkData"]),
        .testTarget(name: "TrailmarkCoreTests", dependencies: ["TrailmarkCore"]),
    ]
)
