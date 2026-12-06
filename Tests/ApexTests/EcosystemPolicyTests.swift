import ApexCore
import ApexEcosystem
import Foundation
import Testing

@Suite("Capability policy")
struct EcosystemPolicyTests {
    private func policy(_ declarations: [CapabilityDeclaration]) throws -> CapabilityPolicy {
        try CapabilityPolicy(declarations: declarations).validated()
    }

    private func evaluate(
        _ declarations: [CapabilityDeclaration],
        detection: CapabilityDetection
    ) throws -> [CapabilityRequirementEvaluation] {
        CapabilityPolicyEvaluator.evaluate(
            policy: try policy(declarations),
            detection: detection,
            catalogue: CapabilityCatalogue.all
        )
    }

    @Test("A required capability with no evidence fails: it never reads as satisfied")
    func requiredWithoutEvidence() throws {
        let project = try CapabilityProject(swift: ["Sources/App/App.swift": "import Foundation\n"])
        let evaluations = try evaluate([
            CapabilityDeclaration(
                capability: "apple.healthkit",
                requirement: .required,
                rationale: "the product writes workouts"
            ),
        ], detection: project.detect())
        #expect(evaluations.count == 1)
        #expect(evaluations[0].outcome == .evidenceMissing)
        #expect(evaluations[0].outcome.failsGate)
        #expect(!evaluations[0].outcome.establishesCompliance)
    }

    @Test("A required capability with only an import fails when configuration evidence is demanded")
    func sourceEvidenceIsNotConfiguration() throws {
        let project = try CapabilityProject(swift: ["Sources/App/App.swift": "import HealthKit\n"])
        let detection = project.detect()
        #expect(detection.levels(for: "apple.healthkit") == [.sourceDeclaration])

        let lenient = try evaluate([
            CapabilityDeclaration(capability: "apple.healthkit", requirement: .required, rationale: "r"),
        ], detection: detection)
        #expect(lenient[0].outcome == .satisfied)

        let strict = try evaluate([
            CapabilityDeclaration(
                capability: "apple.healthkit",
                requirement: .required,
                rationale: "r",
                requireConfigurationEvidence: true
            ),
        ], detection: detection)
        #expect(strict[0].outcome == .configurationEvidenceMissing)
        #expect(strict[0].outcome.failsGate)
    }

    @Test("An unknown capability id stays unknown and fails, rather than reading as absent")
    func unknownStaysUnknown() throws {
        let project = try CapabilityProject()
        let evaluations = try evaluate([
            CapabilityDeclaration(
                capability: "apple.future-framework",
                requirement: .required,
                rationale: "a capability this build does not know"
            ),
        ], detection: project.detect())
        #expect(evaluations[0].outcome == .unknownCapability)
        #expect(evaluations[0].outcome.isIndeterminate)
        #expect(evaluations[0].outcome.failsGate)
        #expect(!evaluations[0].outcome.establishesCompliance)

        let declared = try policy([
            CapabilityDeclaration(capability: "apple.future-framework", requirement: .required, rationale: "r"),
        ])
        #expect(declared.unknownCapabilities() == ["apple.future-framework"])
    }

    @Test("A required capability is inconclusive, not absent, when a document could not be read")
    func unreadableScopeIsInconclusive() throws {
        let project = try CapabilityProject(infoPlists: ["App/Info.plist": "bplist00 binary"])
        let detection = project.detect()
        #expect(detection.isIncomplete)
        let evaluations = try evaluate([
            CapabilityDeclaration(capability: "apple.healthkit", requirement: .required, rationale: "r"),
        ], detection: detection)
        #expect(evaluations[0].outcome == .inconclusive)
        #expect(evaluations[0].outcome.isIndeterminate)
        #expect(evaluations[0].outcome.failsGate)
    }

    @Test("A prohibited capability that is declared fails; one that is absent passes")
    func prohibited() throws {
        let present = try CapabilityProject(swift: ["Sources/App/Where.swift": "import CoreLocation\n"])
        let evaluations = try evaluate([
            CapabilityDeclaration(capability: "apple.core-location", requirement: .prohibited, rationale: "no location"),
        ], detection: present.detect())
        #expect(evaluations[0].outcome == .prohibitedPresent)
        #expect(evaluations[0].outcome.failsGate)

        let absent = try CapabilityProject(swift: ["Sources/App/App.swift": "import Foundation\n"])
        let clean = try evaluate([
            CapabilityDeclaration(capability: "apple.core-location", requirement: .prohibited, rationale: "no location"),
        ], detection: absent.detect())
        #expect(clean[0].outcome == .prohibitedAbsent)
        #expect(!clean[0].outcome.failsGate)
    }

    @Test("An optional capability never fails the gate, present or absent")
    func optionalNeverFails() throws {
        let project = try CapabilityProject(swift: ["Sources/App/W.swift": "import WidgetKit\n"])
        let evaluations = try evaluate([
            CapabilityDeclaration(capability: "apple.widgetkit", requirement: .optional, rationale: nil),
            CapabilityDeclaration(capability: "apple.mapkit", requirement: .optional, rationale: nil),
        ], detection: project.detect())
        #expect(evaluations.map(\.outcome).sorted { $0.rawValue < $1.rawValue }
            == [CapabilityRequirementOutcome.optionalAbsent, .optionalPresent])
        #expect(evaluations.allSatisfy { !$0.outcome.failsGate })
        #expect(evaluations.allSatisfy { !$0.outcome.establishesCompliance })
    }

    @Test("A policy that cannot be acted on is rejected at load, not silently accepted")
    func invalidPolicies() throws {
        func rejects(_ declarations: [CapabilityDeclaration]) {
            #expect(throws: (any Error).self) { try self.policy(declarations) }
        }
        rejects([CapabilityDeclaration(capability: "", requirement: .required, rationale: "r")])
        rejects([
            CapabilityDeclaration(capability: "apple.healthkit", requirement: .required, rationale: "r"),
            CapabilityDeclaration(capability: "apple.healthkit", requirement: .optional, rationale: nil),
        ])
        rejects([CapabilityDeclaration(capability: "apple.healthkit", requirement: .required, rationale: nil)])
        rejects([CapabilityDeclaration(capability: "apple.healthkit", requirement: .prohibited, rationale: nil)])
        rejects([CapabilityDeclaration(
            capability: "apple.healthkit",
            requirement: .prohibited,
            rationale: "r",
            requireConfigurationEvidence: true
        )])
    }

    @Test("A report with any gate failure exits 1, and one without exits 0")
    func reportExitCode() throws {
        let project = try CapabilityProject(swift: ["Sources/App/W.swift": "import WidgetKit\n"])
        let detection = project.detect()
        let failing = CapabilityPolicyEvaluator.report(
            projectName: "T",
            componentID: nil,
            policy: try policy([
                CapabilityDeclaration(capability: "apple.healthkit", requirement: .required, rationale: "r"),
            ]),
            policyPath: CapabilityPolicy.defaultRelativePath,
            detection: detection,
            catalogue: CapabilityCatalogue.all
        )
        #expect(failing.exitCode == .verificationFailed)
        #expect(failing.gateFailures.count == 1)

        let passing = CapabilityPolicyEvaluator.report(
            projectName: "T",
            componentID: nil,
            policy: try policy([
                CapabilityDeclaration(capability: "apple.widgetkit", requirement: .required, rationale: "r"),
            ]),
            policyPath: CapabilityPolicy.defaultRelativePath,
            detection: detection,
            catalogue: CapabilityCatalogue.all
        )
        #expect(passing.exitCode == .success)
        #expect(passing.satisfiedCount == 1)
    }

    @Test("A detection with no policy is an inventory, and says so rather than passing")
    func noPolicyIsNotAPass() throws {
        let project = try CapabilityProject(swift: ["Sources/App/W.swift": "import WidgetKit\n"])
        let report = CapabilityPolicyEvaluator.report(
            projectName: "T",
            componentID: nil,
            policy: nil,
            policyPath: nil,
            detection: project.detect(),
            catalogue: CapabilityCatalogue.all
        )
        #expect(report.evaluations.isEmpty)
        #expect(report.exitCode == .success)
        #expect(report.limitations.contains { $0.contains("never a pass") })
    }

    @Test("The policy document round-trips through its own encoder")
    func roundTrip() throws {
        let original = try policy([
            CapabilityDeclaration(
                capability: "android.workmanager",
                requirement: .required,
                rationale: "work survives process death",
                requireConfigurationEvidence: false
            ),
            CapabilityDeclaration(capability: "android.location", requirement: .prohibited, rationale: "no location"),
        ])
        let decoded = try CapabilityPolicy.decode(from: try original.encoded())
        #expect(decoded == original)
        #expect(decoded.requiredCapabilities == ["android.workmanager"])
        #expect(decoded.prohibitedCapabilities == ["android.location"])
    }
}
