// swift-tools-version:6.1
import PackageDescription

// The corrected candidate. TrailmarkCore no longer depends on TrailmarkData:
// the unit preference is passed in by whoever already has it, which is the
// layer that owns the cache.
let package = Package(
    name: "Trailmark",
    products: [
        .library(name: "TrailmarkFeature", targets: ["TrailmarkFeature"])
    ],
    targets: [
        .target(name: "TrailmarkCore", dependencies: []),
        .target(name: "TrailmarkData", dependencies: []),
        .target(name: "TrailmarkFeature", dependencies: ["TrailmarkCore", "TrailmarkData"]),
        .testTarget(name: "TrailmarkCoreTests", dependencies: ["TrailmarkCore"]),
    ]
)
