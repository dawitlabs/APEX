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
                "ApexEcosystem", "ApexSwift", "ApexKotlin", "ApexPerformance",
                "ApexBenchmark", "ApexExperience", "ApexDesign", "ApexCertification",
                "ApexReporting", "ApexAgent",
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
        .target(
            name: "ApexSwift",
            dependencies: ["ApexCore", "ApexDiscovery", "ApexVerification", "ApexSentinel", "ApexEcosystem"]
        ),
        .target(
            name: "ApexKotlin",
            dependencies: ["ApexCore", "ApexDiscovery", "ApexVerification", "ApexSentinel", "ApexEcosystem"]
        ),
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
        // The design domain: the DTCG token subset, the resolution engine, the
        // design-system document, the design policy evaluator, the native token
        // exports, the screenshot evidence model and its own Sentinel rules.
        // Depends on ApexExperience for the contrast calculator and the touch
        // target model rather than carrying a second copy, and like
        // ApexExperience it depends on neither ApexVerification nor
        // ApexBenchmark, so a design system can be parsed, resolved, judged and
        // exported by code that cannot spawn a process
        // ([ADR 0017](Documentation/decisions/0017-design-module-architecture.md)).
        .target(
            name: "ApexDesign",
            dependencies: ["ApexCore", "ApexDiscovery", "ApexSentinel", "ApexExperience"]
        ),
        // Native platform capability and on-device intelligence evidence: the
        // capability vocabulary, both platform catalogues, the bounded property
        // list and Android manifest readers, the capability policy and the
        // model metadata document. Like ApexSentinel it depends on neither
        // ApexVerification nor ApexBenchmark, so a capability can be detected
        // and a model document validated by code that cannot spawn a process or
        // reach a network
        // ([ADR 0019](Documentation/decisions/0019-ecosystem-module-architecture.md)).
        // It holds no check and no toolchain knowledge: a capability descriptor
        // is data about a platform, not a compiler invocation.
        .target(
            name: "ApexEcosystem",
            dependencies: ["ApexCore", "ApexDiscovery", "ApexSentinel", "ApexPerformance"]
        ),
        // Release readiness: the release-candidate evidence document, the
        // bounded archive and artifact readers, the Mach-O header reader, the
        // runtime-composition detector, the signature vocabulary, the release
        // policy and the certification gate. Like ApexSentinel it depends on
        // neither ApexVerification nor ApexBenchmark, so an artifact can be
        // inspected and a release gated by code that cannot spawn a process or
        // reach a network; the digests it judges are computed by the CLI and
        // handed in as values, and the plan it prints is a document rather than
        // an attempt
        // ([ADR 0021](Documentation/decisions/0021-certification-module-architecture.md)).
        .target(
            name: "ApexCertification",
            dependencies: ["ApexCore", "ApexDiscovery", "ApexSentinel", "ApexEcosystem"]
        ),
        // Renders and compares evidence. Deliberately cannot execute anything:
        // it does not link either engine, either adapter or the benchmark
        // executor.
        .target(
            name: "ApexReporting",
            dependencies: [
                "ApexCore", "ApexDiscovery", "ApexSentinel", "ApexPerformance", "ApexExperience",
                "ApexDesign", "ApexEcosystem", "ApexCertification",
            ]
        ),
        // The agent layer: the engineering context document, the checkpoint,
        // the MCP protocol subset and the installer. Like ApexReporting it
        // depends on neither ApexVerification nor ApexBenchmark, so nothing an
        // MCP client can reach is able to build, test or benchmark anything
        // ([ADR 0022](Documentation/decisions/0022-mcp-protocol-subset.md)).
        // It links neither ecosystem adapter either: the rule registry and the
        // host capability arrive as values the CLI composes, for the same
        // reason the certification gate's digests do.
        .target(
            name: "ApexAgent",
            dependencies: [
                "ApexCore", "ApexDiscovery", "ApexSentinel", "ApexPerformance",
                "ApexExperience", "ApexDesign", "ApexEcosystem", "ApexCertification",
                "ApexReporting",
            ]
        ),
        .executableTarget(
            name: "ApexCLI",
            dependencies: [
                "ApexCore", "ApexDiscovery", "ApexVerification", "ApexSentinel",
                "ApexEcosystem", "ApexSwift", "ApexKotlin", "ApexPerformance",
                "ApexBenchmark", "ApexExperience", "ApexDesign", "ApexCertification",
                "ApexReporting", "ApexAgent",
            ]
        ),
        .testTarget(
            name: "ApexTests",
            dependencies: [
                "ApexCore", "ApexDiscovery", "ApexVerification", "ApexSentinel",
                "ApexEcosystem", "ApexSwift", "ApexKotlin", "ApexPerformance",
                "ApexBenchmark", "ApexExperience", "ApexDesign", "ApexCertification",
                "ApexReporting", "ApexAgent",
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
