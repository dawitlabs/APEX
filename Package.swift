// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "APEX",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "apex", targets: ["ApexCLI"]),
        .library(
            name: "ApexKit",
            targets: [
                "ApexCore", "ApexDiscovery", "ApexVerification", "ApexSentinel",
                "ApexSwift", "ApexKotlin", "ApexPerformance", "ApexBenchmark",
                "ApexExperience", "ApexReporting",
            ]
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
        // Rule evaluation, policy, baselines and suppressions. Deliberately
        // does not depend on ApexVerification: the engine that evaluates rules
        // cannot reach the one that runs processes
        // (ADR 0012). A rule's context carries no process runner at all.
        .target(name: "ApexSentinel", dependencies: ["ApexCore", "ApexDiscovery"]),
        // Ecosystem adapters, and their ecosystem's Sentinel rules. Nothing
        // depends on them but the CLI, so neither reporting nor either engine
        // can acquire a Swift or Kotlin assumption.
        .target(name: "ApexSwift", dependencies: ["ApexCore", "ApexDiscovery", "ApexVerification", "ApexSentinel"]),
        .target(name: "ApexKotlin", dependencies: ["ApexCore", "ApexDiscovery", "ApexVerification", "ApexSentinel"]),
        // The performance domain: metrics, benchmark definitions, statistics,
        // environment identity, baselines, budgets, comparison and the
        // measurement exchange format. Like ApexSentinel it cannot execute
        // anything, which is what lets ApexReporting render it
        // ([ADR 0014](Documentation/decisions/0014-performance-module-split.md)).
        .target(name: "ApexPerformance", dependencies: ["ApexCore", "ApexDiscovery"]),
        // The benchmark executor. The only module that spawns and reaps a
        // process itself, because per-child CPU time and peak resident set
        // size exist only in the rusage wait4 fills in.
        .target(name: "ApexBenchmark", dependencies: ["ApexCore", "ApexDiscovery", "ApexPerformance"]),
        // Interaction and media evidence: the trace format, the lifecycle
        // verifier, the derived interaction metrics, the accessibility policy
        // evaluator and its own Sentinel rules. Like ApexSentinel it depends on
        // neither ApexVerification nor ApexBenchmark, so a trace can be
        // imported, validated, measured and judged by code that cannot spawn a
        // process or reach a network
        // ([ADR 0016](Documentation/decisions/0016-interaction-evidence-module.md)).
        .target(
            name: "ApexExperience",
            dependencies: ["ApexCore", "ApexDiscovery", "ApexSentinel", "ApexPerformance"]
        ),
        // Renders and compares evidence. Deliberately cannot execute anything:
        // it does not link either engine, either adapter or the benchmark
        // executor.
        .target(
            name: "ApexReporting",
            dependencies: ["ApexCore", "ApexDiscovery", "ApexSentinel", "ApexPerformance", "ApexExperience"]
        ),
        .executableTarget(
            name: "ApexCLI",
            dependencies: [
                "ApexCore", "ApexDiscovery", "ApexVerification", "ApexSentinel",
                "ApexSwift", "ApexKotlin", "ApexPerformance", "ApexBenchmark",
                "ApexExperience", "ApexReporting",
            ]
        ),
        .testTarget(
            name: "ApexTests",
            dependencies: [
                "ApexCore", "ApexDiscovery", "ApexVerification", "ApexSentinel",
                "ApexSwift", "ApexKotlin", "ApexPerformance", "ApexBenchmark",
                "ApexExperience", "ApexReporting",
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
