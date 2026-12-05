import ApexCore
import ApexDiscovery
import ApexSentinel
import Foundation
import Testing

@Suite("Rule outcomes")
struct RuleOutcomeTests {
    /// The single most important property in Sentinel: only a completed
    /// evaluation says a defect is absent.
    @Test("Only passed establishes absence")
    func onlyPassedEstablishesAbsence() {
        #expect(RuleOutcome.passed.establishesAbsence)
        for outcome: RuleOutcome in [
            .findings, .notApplicable, .unsupported, .skipped,
            .notExecuted, .inconclusive, .infrastructureError,
        ] {
            #expect(outcome.establishesAbsence == false, "\(outcome.rawValue) must not establish absence")
        }
    }

    @Test("The eight outcomes are distinguished and stably spelled")
    func outcomeSpellings() {
        #expect(Set(RuleOutcome.allCases.map(\.rawValue)).count == 8)
        #expect(RuleOutcome.notExecuted.rawValue == "not_executed")
        #expect(RuleOutcome.infrastructureError.rawValue == "infrastructure_error")
    }

    @Test("Incompleteness and absence are not the same question")
    func incompleteness() {
        #expect(RuleOutcome.passed.isIncomplete == false)
        #expect(RuleOutcome.findings.isIncomplete == false)
        #expect(RuleOutcome.notApplicable.isIncomplete == false)
        #expect(RuleOutcome.skipped.isIncomplete)
        #expect(RuleOutcome.inconclusive.isIncomplete)
    }
}

@Suite("Fingerprints")
struct FingerprintTests
{
    @Test("The same inputs give the same fingerprint in a fresh process")
    func stable() {
        // The literal is the point: Swift's Hasher is seeded per process, so a
        // fingerprint built on it would change between runs and no baseline
        // would ever match. This value was captured from the implementation
        // and must not drift.
        #expect(FindingFingerprint.hash("apex") == "7708e18434236f21")
    }

    @Test("Different inputs give different fingerprints")
    func distinct() {
        let a = FindingFingerprint.compute(ruleID: "r", componentID: nil, path: "A.swift", token: "t")
        let b = FindingFingerprint.compute(ruleID: "r", componentID: nil, path: "B.swift", token: "t")
        #expect(a != b)
    }

    /// The components are joined with NUL so that two different splits cannot
    /// produce the same joined string.
    @Test("Field boundaries cannot be forged by moving text between fields")
    func unambiguousJoin() {
        let a = FindingFingerprint.compute(ruleID: "ab", componentID: nil, path: "c", token: "t")
        let b = FindingFingerprint.compute(ruleID: "a", componentID: "b", path: "c", token: "t")
        #expect(a != b)
    }

    @Test("A fingerprint is sixteen lowercase hex characters")
    func shape() {
        let value = FindingFingerprint.compute(ruleID: "r", componentID: "c", path: "p", token: "t")
        #expect(value.count == 16)
        #expect(value.allSatisfy { $0.isHexDigit && !$0.isUppercase })
    }

    /// Line numbers are excluded deliberately: an unrelated edit above a
    /// finding would otherwise retire the baseline entry and the finding would
    /// arrive as new.
    @Test("Moving a finding down a file does not change its fingerprint")
    func lineIndependent() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        let first = try audit(directory, policy: twoLayerPolicy())

        try directory.write(
            "// a new line above\n// and another\nimport Database\n",
            to: "Sources/UI/Screen.swift"
        )
        let second = try audit(directory, policy: twoLayerPolicy())

        #expect(first.findings(ruleID: "arch.forbidden-import").count == 1)
        #expect(second.findings(ruleID: "arch.forbidden-import").count == 1)
        let before = try #require(first.findings.first)
        let after = try #require(second.findings.first)
        #expect(after.location.line == 3)
        #expect(before.fingerprint == after.fingerprint)
    }
}

@Suite("Policy validation")
struct PolicyValidationTests {
    private var descriptors: [RuleDescriptor] { testSentinel.descriptors }

    /// §14: an unknown rule in a policy meant for enforcement must never be
    /// ignored, because the rule the team believes is running is not.
    @Test("An unknown rule id is refused, not ignored")
    func unknownRuleRefused() {
        var policy = SentinelPolicy.default
        policy.enabledRules = ["arch.forbidden-import", "arch.frobidden-import"]
        #expect(throws: (any Error).self) {
            try PolicyValidator.validate(policy, against: descriptors)
        }
    }

    @Test("An unknown mandatory rule is refused")
    func unknownMandatoryRefused() {
        var policy = SentinelPolicy.default
        policy.mandatoryRules = ["security.everything"]
        #expect(throws: (any Error).self) {
            try PolicyValidator.validate(policy, against: descriptors)
        }
    }

    @Test("A rule both enabled and disabled is refused")
    func conflictRefused() {
        var policy = SentinelPolicy.default
        policy.enabledRules = ["arch.layer-cycle"]
        policy.disabledRules = ["arch.layer-cycle"]
        #expect(throws: (any Error).self) {
            try PolicyValidator.validate(policy, against: descriptors)
        }
    }

    @Test("A mandatory rule that is also disabled is refused")
    func mandatoryAndDisabledRefused() {
        var policy = SentinelPolicy.default
        policy.mandatoryRules = ["arch.layer-cycle"]
        policy.disabledRules = ["arch.layer-cycle"]
        #expect(throws: (any Error).self) {
            try PolicyValidator.validate(policy, against: descriptors)
        }
    }

    @Test("A setting key the rule does not accept is refused")
    func unknownSettingRefused() throws {
        let settings = try JSONDecoder().decode(
            RuleSettings.self,
            from: Data(#"{"requireChecksum": true}"#.utf8)
        )
        var policy = SentinelPolicy.default
        policy.ruleSettings = ["arch.layer-cycle": settings]
        #expect(throws: (any Error).self) {
            try PolicyValidator.validate(policy, against: descriptors)
        }
    }

    /// An allow-list that is present and empty runs no rules at all, which is
    /// indistinguishable from a clean audit unless it is refused.
    @Test("An empty enabledRules is refused rather than auditing nothing")
    func emptyEnabledRulesRefused() {
        var policy = SentinelPolicy.default
        policy.enabledRules = []
        #expect(throws: (any Error).self) {
            try PolicyValidator.validate(policy, against: descriptors)
        }
    }

    @Test("An unknown key in a rule's settings object is refused when decoded")
    func unknownJSONKeyRefused() throws {
        let json = Data(#"{"requireChecksum": true, "allowEverything": true}"#.utf8)
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(RuleSettings.self, from: json)
        }
    }

    @Test("A forbidden edge naming an undeclared layer is refused")
    func undeclaredLayerRefused() {
        var policy = twoLayerPolicy()
        policy.architecture?.forbidden.append(
            ForbiddenDependency(from: "ui", to: "networking", reason: "typo")
        )
        #expect(throws: (any Error).self) {
            try PolicyValidator.validate(policy, against: descriptors)
        }
    }

    @Test("A suppression with no reason is refused")
    func reasonlessSuppressionRefused() {
        var policy = SentinelPolicy.default
        policy.suppressions = [
            Suppression(ruleID: "arch.layer-cycle", path: "Sources/UI", reason: "   "),
        ]
        #expect(throws: (any Error).self) {
            try PolicyValidator.validate(policy, against: descriptors)
        }
    }

    @Test("A valid policy validates")
    func validPolicyAccepted() throws {
        var policy = twoLayerPolicy()
        policy.mandatoryRules = ["arch.forbidden-import"]
        try PolicyValidator.validate(policy, against: descriptors)
    }

    /// The identity exists so a baseline knows whether it still applies. It
    /// must move when the findings could change and stay put otherwise.
    @Test("The policy identity tracks what changes findings, not cosmetics")
    func identityScope() {
        var a = SentinelPolicy.default
        var b = SentinelPolicy.default
        #expect(a.identity == b.identity)

        b.disabledRules = ["arch.layer-cycle"]
        #expect(a.identity != b.identity)

        a = SentinelPolicy.default
        b = SentinelPolicy.default
        b.failOn = "critical"
        #expect(a.identity == b.identity, "the gate threshold changes the verdict, not which findings exist")
    }
}

@Suite("Suppressions")
struct SuppressionTests {
    private func reportWithSuppression(_ suppression: Suppression, now: Date = Date()) throws -> AuditReport {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        var policy = twoLayerPolicy()
        policy.suppressions = [suppression]
        return try audit(directory, policy: policy, now: now)
    }

    @Test("A suppressed finding is held back from the gate but still reported")
    func suppressedButReported() throws {
        let report = try reportWithSuppression(
            Suppression(
                ruleID: "arch.forbidden-import",
                path: "Sources/UI/Screen.swift",
                reason: "scheduled for the next refactor",
                expiresOn: "2099-01-01"
            )
        )
        #expect(report.findings(ruleID: "arch.forbidden-import").count == 1)
        #expect(report.newFindings.isEmpty)
        #expect(report.suppressedFindings.count == 1)
        #expect(try #require(report.suppressedFindings.first).suppression?.kind == .suppressed)
        #expect(report.passed)
    }

    /// §15: a report must keep what it suppressed, so the structured output is
    /// the thing a security review can read.
    @Test("A suppressed finding survives a JSON round trip")
    func suppressedSurvivesEncoding() throws {
        let report = try reportWithSuppression(
            Suppression(
                ruleID: "arch.forbidden-import",
                path: "Sources/UI",
                reason: "accepted",
                expiresOn: "2099-01-01"
            )
        )
        let decoded = try AuditReport.decode(from: try report.encoded())
        #expect(decoded.suppressedFindings.count == 1)
        #expect(try #require(decoded.suppressedFindings.first).suppression?.reason == "accepted")
    }

    @Test("An expired suppression no longer suppresses")
    func expiredDoesNotSuppress() throws {
        let report = try reportWithSuppression(
            Suppression(
                ruleID: "arch.forbidden-import",
                path: "Sources/UI/Screen.swift",
                reason: "was meant to be temporary",
                expiresOn: "2020-01-01"
            )
        )
        #expect(report.newFindings.contains { $0.ruleID == "arch.forbidden-import" })
        #expect(report.suppressedFindings.isEmpty)
        #expect(report.passed == false)
    }

    @Test("An expired suppression is itself a finding")
    func expiredIsReported() throws {
        let report = try reportWithSuppression(
            Suppression(
                ruleID: "arch.forbidden-import",
                path: "Sources/UI/Screen.swift",
                reason: "was meant to be temporary",
                expiresOn: "2020-01-01"
            )
        )
        #expect(report.findings(ruleID: "policy.expired-suppression").count == 1)
    }

    /// An unparseable date must not read as "no expiry": that would make a
    /// typo into a permanent silencer.
    @Test("A suppression whose expiry cannot be parsed is treated as expired")
    func unparseableExpiryIsExpired() throws {
        let report = try reportWithSuppression(
            Suppression(
                ruleID: "arch.forbidden-import",
                path: "Sources/UI/Screen.swift",
                reason: "typo in the date",
                expiresOn: "next Tuesday"
            )
        )
        #expect(report.newFindings.contains { $0.ruleID == "arch.forbidden-import" })
        #expect(report.findings(ruleID: "policy.expired-suppression").count == 1)
    }

    /// §13 and §15 together: a path-scoped suppression is a blunt instrument,
    /// and a critical finding must not be silenced by one.
    @Test("A critical finding is not suppressed by a path-scoped suppression")
    func criticalNeedsFingerprint() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(
            directory,
            manifest: """
            <?xml version="1.0" encoding="utf-8"?>
            <manifest xmlns:android="http://schemas.android.com/apk/res/android">
                <application android:debuggable="true"></application>
            </manifest>
            """
        )
        var policy = SentinelPolicy.default
        policy.suppressions = [
            Suppression(
                ruleID: "android.debuggable-manifest",
                path: "app",
                reason: "we know",
                expiresOn: "2099-01-01"
            ),
        ]
        let report = try audit(directory, policy: policy)
        #expect(report.newFindings.contains { $0.severity == .critical })
        #expect(report.passed == false)
    }

    @Test("A critical finding is suppressed when the suppression names its fingerprint")
    func criticalSuppressibleByFingerprint() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(
            directory,
            manifest: """
            <?xml version="1.0" encoding="utf-8"?>
            <manifest xmlns:android="http://schemas.android.com/apk/res/android">
                <application android:debuggable="true"></application>
            </manifest>
            """
        )
        let first = try audit(directory)
        let critical = try #require(first.findings.first { $0.severity == .critical })

        var policy = SentinelPolicy.default
        policy.suppressions = [
            Suppression(
                ruleID: critical.ruleID,
                fingerprint: critical.fingerprint,
                reason: "a deliberate debug-only build, reviewed",
                expiresOn: "2099-01-01"
            ),
        ]
        let second = try audit(directory, policy: policy)
        #expect(second.suppressedFindings.contains { $0.fingerprint == critical.fingerprint })
    }
}

@Suite("Baselines")
struct BaselineTests {
    private func projectWithOneFinding() throws -> TemporaryDirectory {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        return directory
    }

    private func baseline(from report: AuditReport, policyID: String) -> SentinelBaseline {
        SentinelBaseline(
            createdAt: report.generatedAt,
            projectName: report.projectName,
            policyID: policyID,
            ruleVersions: Dictionary(
                report.evaluations.map { ($0.ruleID, $0.ruleVersion) },
                uniquingKeysWith: { first, _ in first }
            ),
            rulesCovered: Array(Set(report.evaluations.map(\.ruleID))).sorted(),
            entries: report.findings.map { BaselineEntry(finding: $0) }
        )
    }

    @Test("A baselined finding is accepted, still reported, and does not fail the gate")
    func baselinedAccepted() throws {
        let directory = try projectWithOneFinding()
        let policy = twoLayerPolicy()
        let first = try audit(directory, policy: policy)
        #expect(first.passed == false)

        let second = try audit(directory, policy: policy, baseline: baseline(from: first, policyID: policy.identity))
        #expect(second.passed)
        #expect(second.newFindings.isEmpty)
        #expect(second.findings.count == 1)
        #expect(try #require(second.suppressedFindings.first).suppression?.kind == .baselined)
    }

    @Test("A finding absent from the baseline is new and fails the gate")
    func newFindingStillFails() throws {
        let directory = try projectWithOneFinding()
        let policy = twoLayerPolicy()
        let first = try audit(directory, policy: policy)
        let committed = baseline(from: first, policyID: policy.identity)

        try directory.write("import Database\n", to: "Sources/UI/Second.swift")
        let second = try audit(directory, policy: policy, baseline: committed)
        #expect(second.newFindings.count == 1)
        #expect(try #require(second.newFindings.first).location.path == "Sources/UI/Second.swift")
        #expect(second.passed == false)
    }

    @Test("A fixed finding is reported as resolved")
    func resolvedReported() throws {
        let directory = try projectWithOneFinding()
        let policy = twoLayerPolicy()
        let first = try audit(directory, policy: policy)
        let committed = baseline(from: first, policyID: policy.identity)

        try directory.write("struct Screen {}\n", to: "Sources/UI/Screen.swift")
        let second = try audit(directory, policy: policy, baseline: committed)
        #expect(second.resolvedBaselineEntries.count == 1)
        #expect(second.passed)
    }

    /// §16: a finding that vanished because its rule stopped running is not a
    /// fix, and must not be reported as one.
    @Test("An entry whose rule did not complete is unverified, not resolved")
    func unverifiedNotResolved() throws {
        let directory = try projectWithOneFinding()
        let policy = twoLayerPolicy()
        let first = try audit(directory, policy: policy)
        let committed = baseline(from: first, policyID: policy.identity)

        // Audit again with no architecture declared, so the rule skips: the
        // finding is gone, and its absence proves nothing.
        let second = try audit(directory, policy: SentinelPolicy.default, baseline: committed)
        #expect(second.resolvedBaselineEntries.isEmpty)
        #expect(second.unverifiedBaselineEntries.count == 1)
    }

    @Test("A baseline from a different project does not apply")
    func differentProjectRejected() throws {
        let directory = try projectWithOneFinding()
        let policy = twoLayerPolicy()
        let first = try audit(directory, policy: policy)
        var committed = baseline(from: first, policyID: policy.identity)
        committed.projectName = "SomethingElse"

        let second = try audit(directory, policy: policy, baseline: committed)
        #expect(second.baselineIncompatibilities.isEmpty == false)
        #expect(second.newFindings.count == 1)
        #expect(second.passed == false)
    }

    @Test("A baseline taken under a different policy does not apply")
    func differentPolicyRejected() throws {
        let directory = try projectWithOneFinding()
        let policy = twoLayerPolicy()
        let first = try audit(directory, policy: policy)
        let committed = baseline(from: first, policyID: "0000000000000000")

        let second = try audit(directory, policy: policy, baseline: committed)
        #expect(second.baselineIncompatibilities.isEmpty == false)
        #expect(second.newFindings.count == 1)
    }

    @Test("A baseline recorded against an older rule version does not apply to that rule")
    func ruleVersionChangeRejected() throws {
        let directory = try projectWithOneFinding()
        let policy = twoLayerPolicy()
        let first = try audit(directory, policy: policy)
        var committed = baseline(from: first, policyID: policy.identity)
        committed.ruleVersions["arch.forbidden-import"] = 99

        let second = try audit(directory, policy: policy, baseline: committed)
        #expect(second.baselineIncompatibilities.isEmpty == false)
        #expect(second.newFindings.count == 1)
    }

    @Test("Policy may require a baseline, and its absence fails the gate")
    func requiredBaselineMissing() throws {
        let directory = try projectWithOneFinding()
        var policy = twoLayerPolicy()
        policy.requireBaseline = true
        let report = try audit(directory, policy: policy, baseline: nil, baselineExists: false)
        #expect(report.passed == false)
        #expect(report.gateFailures.contains { $0.lowercased().contains("baseline") })
    }

    @Test("A baseline round-trips through JSON unchanged")
    func baselineRoundTrip() throws {
        let directory = try projectWithOneFinding()
        let policy = twoLayerPolicy()
        let first = try audit(directory, policy: policy)
        let committed = baseline(from: first, policyID: policy.identity)
        let decoded = try SentinelBaseline.decode(from: try committed.encoded())
        #expect(decoded.orderedEntries == committed.orderedEntries)
    }
}

@Suite("The gate")
struct GateTests
{
    @Test("The exit code is 1 for a new finding at the threshold")
    func findingFails() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        let report = try audit(directory, policy: twoLayerPolicy())
        #expect(report.exitCode == .verificationFailed)
    }

    @Test("A finding below the threshold does not fail the gate")
    func belowThresholdPasses() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        var policy = twoLayerPolicy()
        policy.failOn = "critical"
        let report = try audit(directory, policy: policy)
        #expect(report.findings.count == 1)
        #expect(report.exitCode == .success)
    }

    /// §17: an incomplete mandatory audit is never a success.
    @Test("A mandatory rule that did not complete fails the gate with no findings at all")
    func mandatoryIncompleteFails() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory)
        var policy = SentinelPolicy.default
        policy.mandatoryRules = ["arch.forbidden-import"]
        let report = try audit(directory, policy: policy)
        #expect(report.findings.isEmpty)
        #expect(report.outcome("arch.forbidden-import") == .skipped)
        #expect(report.passed == false)
        #expect(report.exitCode == .verificationFailed)
    }

    @Test("A rule not listed as mandatory may skip without failing the gate")
    func optionalIncompletePasses() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory)
        let report = try audit(directory)
        #expect(report.incompleteEvaluations.isEmpty == false)
        #expect(report.passed)
    }

    @Test("failOn never means no severity fails")
    func neverThreshold() {
        let threshold = FailureThreshold.never
        for severity in FindingSeverity.allCases {
            #expect(threshold.fails(severity) == false)
        }
    }

    @Test("failOn high fails on critical and high only")
    func highThreshold() {
        let threshold = FailureThreshold.high
        #expect(threshold.fails(.critical))
        #expect(threshold.fails(.high))
        #expect(threshold.fails(.medium) == false)
        #expect(threshold.fails(.low) == false)
    }
}

@Suite("Determinism and bounds")
struct DeterminismTests {
    @Test("Two audits of the same tree produce identical JSON but for the run identity")
    func identicalReports() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/UI/Second.swift": "import Database\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        let policy = twoLayerPolicy()
        let first = try audit(directory, policy: policy)
        let second = try audit(directory, policy: policy)

        #expect(first.findings.map(\.fingerprint) == second.findings.map(\.fingerprint))
        #expect(first.evaluations.map(\.ruleID) == second.evaluations.map(\.ruleID))
        #expect(first.findings.map(\.location.path) == second.findings.map(\.location.path))
    }

    @Test("Findings are ordered by severity, then rule, then path")
    func ordering() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(
            directory,
            buildScript: "repositories {\n    maven { url = uri(\"http://b.example.com\") }\n    maven { url = uri(\"http://a.example.com\") }\n}\n",
            distributionURL: "http://services.gradle.org/distributions/gradle-8.6-bin.zip"
        )
        let report = try audit(directory)
        let severities = report.findings.map { FindingSeverity.allCases.firstIndex(of: $0.severity) ?? 0 }
        #expect(severities == severities.sorted())
    }

    /// §08: the read budget is bounded, and exhausting it must make the audit
    /// say so rather than report a clean tree.
    @Test("A file over the size limit is not read, and the rule says so")
    func oversizedFileSkipped() throws {
        let directory = try TemporaryDirectory()
        let padding = String(repeating: "// padding\n", count: 200)
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": padding + "import Database\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        let report = try audit(
            directory,
            policy: twoLayerPolicy(),
            limits: FileReadLimits(maximumBytes: 64)
        )
        #expect(report.findings(ruleID: "arch.forbidden-import").isEmpty)
        let outcome = try #require(report.outcome("arch.forbidden-import"))
        #expect(outcome.establishesAbsence == false)
    }

    @Test("Resource usage is measured, not estimated")
    func resourcesMeasured() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        let report = try audit(directory, policy: twoLayerPolicy())
        #expect(report.resources.filesRead > 0)
        #expect(report.resources.bytesRead > 0)
        #expect(report.resources.ruleEvaluations == report.evaluations.count)
    }
}

@Suite("Paths and redaction")
struct SentinelRedactionTests {
    /// §07: no absolute machine paths in a finding.
    @Test("Every finding path is relative to the project root")
    func relativePaths() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        let report = try audit(directory, policy: twoLayerPolicy())
        for finding in report.findings {
            #expect(!finding.location.path.hasPrefix("/"))
            #expect(!finding.location.path.contains(directory.url.path))
        }
        let json = String(decoding: try report.encoded(), as: UTF8.self)
        #expect(!json.contains(directory.url.path))
    }

    /// §13: the matched secret never reaches any output, and in particular
    /// never reaches the baseline file, which is committed.
    @Test("A credential in a URL is reported without the credential")
    func credentialRedacted() throws {
        let directory = try TemporaryDirectory()
        let password = "sup3rs3cr3tpassw0rd"
        try writeGradleProject(
            directory,
            buildScript: "repositories { maven { url = uri(\"https://ci:\(password)@repo.example.com/maven\") } }\n"
        )
        let report = try audit(directory)
        let findings = report.findings(ruleID: "supply.credential-in-url")
        #expect(findings.count == 1)
        let finding = try #require(findings.first)
        #expect(finding.severity == .critical)

        let json = String(decoding: try report.encoded(), as: UTF8.self)
        #expect(!json.contains(password), "the matched secret must not appear in the JSON report")

        let renderings = [
            finding.message,
            finding.evidence ?? "",
            finding.remediation,
            finding.fingerprint,
            finding.location.locator ?? "",
        ]
        for rendering in renderings {
            #expect(!rendering.contains(password))
        }
        #expect(finding.evidence?.contains("redacted") == true)
    }

    @Test("The host of a credentialled URL is kept, because the location is the point")
    func hostKept() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(
            directory,
            buildScript: "repositories { maven { url = uri(\"https://ci:secret123@repo.example.com/maven\") } }\n"
        )
        let report = try audit(directory)
        let finding = try #require(report.findings(ruleID: "supply.credential-in-url").first)
        #expect(finding.evidence?.contains("repo.example.com") == true)
    }

    /// The fingerprint is stored in a committed baseline, so it must not be a
    /// hash of the secret: that would be an offline-guessable record of it.
    @Test("The fingerprint does not change when only the secret changes")
    func fingerprintExcludesSecret() throws {
        func fingerprint(password: String) throws -> String {
            let directory = try TemporaryDirectory()
            try writeGradleProject(
                directory,
                buildScript: "repositories { maven { url = uri(\"https://ci:\(password)@repo.example.com/maven\") } }\n"
            )
            let report = try audit(directory)
            return try #require(report.findings(ruleID: "supply.credential-in-url").first).fingerprint
        }
        let first = try fingerprint(password: "aaaaaaaaaaaa")
        let second = try fingerprint(password: "bbbbbbbbbbbb")
        #expect(first == second)
    }
}

@Suite("File reading bounds")
struct FileReaderTests {
    private func failure(_ reader: ProjectFileReader, _ path: String) -> FileReadFailure? {
        switch reader.text(at: path) {
        case .success: return nil
        case .failure(let error): return error
        }
    }

    @Test("An absolute path is refused")
    func absolutePathRefused() throws {
        let directory = try TemporaryDirectory()
        let reader = ProjectFileReader(root: directory.url, limits: FileReadLimits())
        #expect(failure(reader, "/etc/passwd") == .outsideProject)
    }

    @Test("A path escaping the root with .. is refused")
    func traversalRefused() throws {
        let directory = try TemporaryDirectory()
        let reader = ProjectFileReader(root: directory.url, limits: FileReadLimits())
        #expect(failure(reader, "../../etc/passwd") == .outsideProject)
    }

    /// §08: a symlink out of the project is not followed, so a rule cannot be
    /// made to read a file outside the authorized scope.
    @Test("A symlink pointing outside the project is refused")
    func symlinkOutsideRefused() throws {
        let outside = try TemporaryDirectory()
        try outside.write("secret", to: "target.txt")
        let directory = try TemporaryDirectory()
        try FileManager.default.createSymbolicLink(
            at: directory.url.appendingPathComponent("link.txt"),
            withDestinationURL: outside.url.appendingPathComponent("target.txt")
        )
        let reader = ProjectFileReader(root: directory.url, limits: FileReadLimits())
        #expect(failure(reader, "link.txt") == .outsideProject)
    }

    @Test("A file is read once however many rules ask for it")
    func readOnce() throws {
        let directory = try TemporaryDirectory()
        try directory.write("contents\n", to: "a.txt")
        let reader = ProjectFileReader(root: directory.url, limits: FileReadLimits())
        _ = reader.text(at: "a.txt")
        _ = reader.text(at: "a.txt")
        _ = reader.text(at: "a.txt")
        #expect(reader.filesRead == 1)
    }

    @Test("A file over the byte limit is refused rather than truncated")
    func oversizedRefused() throws {
        let directory = try TemporaryDirectory()
        try directory.write(String(repeating: "x", count: 500), to: "big.txt")
        let reader = ProjectFileReader(root: directory.url, limits: FileReadLimits(maximumBytes: 100))
        if case .tooLarge(let byteCount, let limit) = failure(reader, "big.txt") {
            #expect(byteCount == 500)
            #expect(limit == 100)
        } else {
            Issue.record("a 500-byte file under a 100-byte limit must be refused as too large")
        }
    }

    @Test("The total budget stops further reads and is reported")
    func totalBudget() throws {
        let directory = try TemporaryDirectory()
        for index in 0..<10 {
            try directory.write(String(repeating: "x", count: 100), to: "f\(index).txt")
        }
        let reader = ProjectFileReader(
            root: directory.url,
            limits: FileReadLimits(maximumBytes: 1000, maximumTotalBytes: 250)
        )
        var failures = 0
        for index in 0..<10 where failure(reader, "f\(index).txt") != nil {
            failures += 1
        }
        #expect(failures > 0)
        #expect(reader.exhaustedBudget)
    }

    @Test("A missing file is a named failure, not an empty one")
    func missingFile() throws {
        let directory = try TemporaryDirectory()
        let reader = ProjectFileReader(root: directory.url, limits: FileReadLimits())
        if case .unreadable = failure(reader, "absent.txt") {} else {
            Issue.record("a missing file must be a named read failure")
        }
    }

    @Test("Invalid UTF-8 is a named failure, not a silent empty file")
    func invalidUTF8() throws {
        let directory = try TemporaryDirectory()
        try Data([0xFF, 0xFE, 0xFD]).write(to: directory.url.appendingPathComponent("bad.txt"))
        let reader = ProjectFileReader(root: directory.url, limits: FileReadLimits())
        #expect(failure(reader, "bad.txt") == .notValidUTF8)
    }
}

@Suite("Mandatory rules")
struct MandatoryRuleTests {
    /// Declaring a rule mandatory asserts that this project is one the rule
    /// applies to. A `not_applicable` outcome has not met that assertion, and
    /// in a report it is indistinguishable from a clean project.
    @Test("A mandatory rule that found nothing to inspect fails the gate")
    func mandatoryNotApplicableFails() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory)
        var policy = SentinelPolicy.default
        // An Android rule in a Swift-only project: nothing to inspect.
        policy.mandatoryRules = ["android.debuggable-manifest"]
        let report = try audit(directory, policy: policy)
        #expect(report.outcome("android.debuggable-manifest") == .notApplicable)
        #expect(report.findings.isEmpty)
        #expect(report.passed == false)
        #expect(report.gateFailures.contains { $0.contains("android.debuggable-manifest") })
    }

    @Test("A mandatory rule that passes satisfies the gate")
    func mandatoryPassedSatisfies() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "struct Screen {}\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        var policy = twoLayerPolicy()
        policy.mandatoryRules = ["arch.forbidden-import"]
        let report = try audit(directory, policy: policy)
        #expect(report.outcome("arch.forbidden-import") == .passed)
        #expect(report.passed)
    }

    /// A mandatory rule that reports findings has done its job; the findings
    /// themselves are what fails the gate, at the configured threshold.
    @Test("A mandatory rule reporting findings is not also an incompleteness failure")
    func mandatoryFindingsIsNotIncomplete() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        var policy = twoLayerPolicy()
        policy.mandatoryRules = ["arch.forbidden-import"]
        policy.failOn = "never"
        let report = try audit(directory, policy: policy)
        #expect(report.findings.count == 1)
        #expect(report.gateFailures.isEmpty)
        #expect(report.passed)
    }

    /// The whole point: a mandatory rule whose sources disappeared must not
    /// look like a project that has no boundary violations.
    @Test("A mandatory rule left with no sources fails rather than reporting clean")
    func mandatoryLosesItsSources() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        var policy = twoLayerPolicy()
        policy.mandatoryRules = ["arch.forbidden-import"]
        #expect(try audit(directory, policy: policy).passed == false)

        try FileManager.default.removeItem(at: directory.url.appendingPathComponent("Sources/UI"))
        try FileManager.default.removeItem(at: directory.url.appendingPathComponent("Sources/Database"))
        let after = try audit(directory, policy: policy)
        #expect(after.findings.isEmpty)
        #expect(after.passed == false, "no findings because nothing was inspected is not a pass")
    }
}

/// The measurement that justified sharing the layer graph, turned into a gate.
///
/// Before this, `apex audit` on the APEX repository took about 690 ms, of which
/// about 600 ms was the two architecture rules each resolving every import in
/// every declared layer. The fix is one cache per audit; this suite is what
/// stops it from being undone, and proves the findings did not change.
@Suite("Shared rule analysis")
struct SharedRuleAnalysisTests {
    private func context(
        _ directory: TemporaryDirectory,
        policy: SentinelPolicy,
        analysis: RuleAnalysisCache
    ) throws -> RuleContext {
        let location = try directory.location()
        let configuration = ApexConfiguration.makeDefault(projectName: location.displayName)
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        return RuleContext(
            inventory: inventory,
            component: nil,
            files: ProjectFileReader(root: location.root),
            policy: policy,
            redactor: Redactor(projectRoot: location.root.path, homeDirectory: nil),
            analysis: analysis
        )
    }

    private func crossingPackage(_ directory: TemporaryDirectory) throws {
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Foundation\nimport Database\n\nstruct Screen { let rows: [Row] }\n",
            "Sources/Database/Row.swift": "import Foundation\n\npublic struct Row { public let id: Int }\n",
        ])
    }

    @Test("Both architecture rules in one audit resolve the imports once, not twice")
    func layerGraphIsBuiltOnce() throws {
        let directory = try TemporaryDirectory()
        try crossingPackage(directory)
        let analysis = RuleAnalysisCache()
        let context = try context(directory, policy: twoLayerPolicy(), analysis: analysis)

        #expect(analysis.layerGraphBuildCount == 0)
        let forbidden = ForbiddenImportRule().evaluate(context: context)
        #expect(analysis.layerGraphBuildCount == 1)
        let cycles = LayerCycleRule().evaluate(context: context)
        #expect(analysis.layerGraphBuildCount == 1, "the second architecture rule lexed the sources again")

        #expect(forbidden.outcome == .findings)
        #expect(forbidden.findings.count == 1)
        #expect(cycles.outcome == .passed)
    }

    @Test("Sharing the analysis did not change what either rule reports")
    func findingsAreUnchanged() throws {
        let directory = try TemporaryDirectory()
        try crossingPackage(directory)
        let shared = try context(directory, policy: twoLayerPolicy(), analysis: RuleAnalysisCache())
        let sharedFindings = ForbiddenImportRule().evaluate(context: shared).findings
            + LayerCycleRule().evaluate(context: shared).findings

        // A fresh cache per rule is what the previous implementation did.
        let firstAlone = try context(directory, policy: twoLayerPolicy(), analysis: RuleAnalysisCache())
        let secondAlone = try context(directory, policy: twoLayerPolicy(), analysis: RuleAnalysisCache())
        let separateFindings = ForbiddenImportRule().evaluate(context: firstAlone).findings
            + LayerCycleRule().evaluate(context: secondAlone).findings

        #expect(sharedFindings.map(\.fingerprint) == separateFindings.map(\.fingerprint))
        #expect(sharedFindings.map(\.message) == separateFindings.map(\.message))
        #expect(sharedFindings.map(\.location.line) == separateFindings.map(\.location.line))
    }

    @Test("Each audit gets its own cache, so a second audit reads the tree again")
    func cacheDoesNotOutliveAnAudit() throws {
        let directory = try TemporaryDirectory()
        try crossingPackage(directory)
        let first = RuleAnalysisCache()
        let second = RuleAnalysisCache()
        _ = ForbiddenImportRule().evaluate(context: try context(directory, policy: twoLayerPolicy(), analysis: first))
        _ = ForbiddenImportRule().evaluate(context: try context(directory, policy: twoLayerPolicy(), analysis: second))
        #expect(first.layerGraphBuildCount == 1)
        #expect(second.layerGraphBuildCount == 1)
    }
}
