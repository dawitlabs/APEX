import ApexCore
import ApexDesign
import ApexDiscovery
import ApexExperience
import ApexKotlin
import ApexSentinel
import ApexSwift
import Foundation
import Testing

/// Every rule set this build ships, in one list.
let shippedRuleSets: [[any SentinelRule]] = [
    UniversalRules.all,
    AppleSentinelRules.all,
    AndroidSentinelRules.all,
    ExperienceSentinelRules.all,
    DesignSentinelRules.all,
]

/// The rule set the tests audit with, matching what `Adapters.swift` composes.
/// Two separate lists would let a rule be tested and not shipped, so
/// `SentinelRuleTests.everyShippedRuleIsAudited` holds this one to the sets
/// above and `ExampleTests` holds the binary's own catalogue to it.
let testSentinel = RuleEngine(rules: shippedRuleSets.flatMap { $0 })

/// Scans a temporary directory and audits it, which is the path `apex audit`
/// takes. Tests state the policy and read the report.
func audit(
    _ directory: TemporaryDirectory,
    policy: SentinelPolicy = .default,
    selection: RuleSelection = .all,
    engine: RuleEngine = testSentinel,
    verification: VerificationEvidenceResolution = .absent,
    baseline: SentinelBaseline? = nil,
    baselineExists: Bool? = nil,
    now: Date = Date(),
    limits: FileReadLimits = FileReadLimits(),
    configuration: ApexConfiguration? = nil
) throws -> AuditReport {
    let location = try directory.location()
    let effective = configuration ?? ApexConfiguration.makeDefault(projectName: location.displayName)
    let inventory = try ProjectScanner(location: location, configuration: effective).scan()
    return engine.audit(
        inventory: inventory,
        root: location.root,
        policy: policy,
        selection: selection,
        redactor: Redactor(projectRoot: location.root.path, homeDirectory: nil),
        verification: verification,
        baseline: baseline,
        baselineExists: baselineExists ?? (baseline != nil),
        runID: "test-run",
        now: now,
        limits: limits
    )
}

extension AuditReport {
    func evaluation(_ ruleID: String) -> RuleEvaluation? {
        evaluations.first { $0.ruleID == ruleID }
    }

    func outcome(_ ruleID: String) -> RuleOutcome? {
        evaluation(ruleID)?.outcome
    }

    func findings(ruleID: String) -> [Finding] {
        findings.filter { $0.ruleID == ruleID }
    }
}

/// A Gradle component with a wrapper, which several rules need before they
/// claim anything. Independent of the repository's own Fixtures, per the
/// brief's requirement that Sentinel fixtures be synthetic.
func writeGradleProject(
    _ directory: TemporaryDirectory,
    at relativePath: String = "app",
    buildScript: String = "plugins { id(\"com.android.application\") }\n",
    distributionURL: String = "https://services.gradle.org/distributions/gradle-8.6-bin.zip",
    distributionChecksum: String? = nil,
    manifest: String? = nil
) throws {
    try directory.write("rootProject.name = \"synthetic\"\n", to: "\(relativePath)/settings.gradle.kts")
    try directory.write(buildScript, to: "\(relativePath)/build.gradle.kts")
    var properties = "distributionUrl=\(distributionURL)\n"
    if let distributionChecksum {
        properties += "distributionSha256Sum=\(distributionChecksum)\n"
    }
    try directory.write(properties, to: "\(relativePath)/gradle/wrapper/gradle-wrapper.properties")
    try directory.write("", to: "\(relativePath)/gradlew")
    try directory.write("package com.example\n\nfun main() {}\n", to: "\(relativePath)/src/main/kotlin/com/example/Main.kt")
    if let manifest {
        try directory.write(manifest, to: "\(relativePath)/src/main/AndroidManifest.xml")
    }
}

/// A Swift package, for the Apple rules and the architecture rules.
func writeSwiftPackage(
    _ directory: TemporaryDirectory,
    at relativePath: String = ".",
    sources: [String: String] = ["Sources/App/App.swift": "import Foundation\n"],
    infoPlist: String? = nil
) throws {
    let prefix = relativePath == "." ? "" : "\(relativePath)/"
    try directory.write(
        """
        // swift-tools-version:6.1
        import PackageDescription

        let package = Package(name: "Synthetic", targets: [.target(name: "App")])
        """,
        to: "\(prefix)Package.swift"
    )
    for (path, contents) in sources {
        try directory.write(contents, to: "\(prefix)\(path)")
    }
    if let infoPlist {
        try directory.write(infoPlist, to: "\(prefix)App/Info.plist")
    }
}

/// An architecture policy over two layers, which is the smallest shape that can
/// hold a forbidden edge.
func twoLayerPolicy(
    forbidden: [(String, String)] = [("ui", "database")],
    detectCycles: Bool = true
) -> SentinelPolicy {
    var policy = SentinelPolicy.default
    policy.architecture = ArchitecturePolicy(
        layers: [
            ArchitectureLayer(name: "ui", paths: ["Sources/UI"], modules: ["UI"]),
            ArchitectureLayer(name: "database", paths: ["Sources/Database"], modules: ["Database"]),
        ],
        forbidden: forbidden.map {
            ForbiddenDependency(from: $0.0, to: $0.1, reason: "a test boundary")
        },
        detectCycles: detectCycles
    )
    return policy
}

/// An Info.plist whose App Transport Security section disables ATS wholesale.
let arbitraryLoadsPlist = """
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Synthetic</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
"""
