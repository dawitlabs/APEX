import ApexCore
import ApexEcosystem
import ApexPerformance
import ApexSentinel
import Foundation
import Testing

@Suite("On-device intelligence evidence")
struct IntelligenceEvidenceTests {
    /// A valid declaration whose artifact is written to disk at the declared
    /// size, so the one check APEX genuinely performs has something true to
    /// find.
    private func project(
        document: (inout IntelligenceSuite) -> Void = { _ in },
        artifactBytes: Int? = 64,
        artifactPath: String = "Models/Tagger.mlmodel"
    ) throws -> (TemporaryDirectory, IntelligenceValidation) {
        let directory = try TemporaryDirectory()
        if let artifactBytes {
            try directory.write(String(repeating: "x", count: artifactBytes), to: artifactPath)
        }
        var suite = IntelligenceSuite(models: [
            DeclaredModel(
                id: "tagger",
                version: "1.0.0",
                format: .coreML,
                artifact: ModelArtifact(path: artifactPath, declaredByteCount: artifactBytes),
                runtime: ModelRuntime(identity: "Core ML", requestedBackend: "neural_engine"),
                inputs: [ModelSchemaField(name: "notes", dataType: "string", shape: "[1]")],
                outputs: [ModelSchemaField(name: "label", dataType: "string", shape: "[1]")],
                privacy: ModelPrivacyPolicy(
                    processingBoundary: .onDevice,
                    accountScopedInputs: true,
                    consentRequired: true,
                    prohibitedBoundaries: ["network"]
                ),
                workloads: [
                    InferenceWorkload(
                        id: "warm",
                        description: "repeated inference on a warmed model",
                        requiredMetrics: ["intelligence.inference.warm.latency"]
                    ),
                ],
                fallbackBehaviour: "The item is saved untagged and nothing leaves the device."
            ),
        ])
        document(&suite)
        let validation = IntelligenceValidator.validate(
            suite: suite,
            projectName: "T",
            files: ProjectFileReader(root: directory.url)
        )
        return (directory, validation)
    }

    @Test("A complete declaration whose artifact is on disk has no defect")
    func clean() throws {
        let (_, validation) = try project()
        #expect(validation.defectCount == 0)
        #expect(validation.incompletenessCount == 0)
        #expect(validation.exitCode == ApexExitCode.success)
        #expect(validation.models.first?.observedByteCount == 64)
    }

    @Test("A declared byte count that does not match the file on disk is a defect")
    func sizeMismatch() throws {
        let (_, validation) = try project(document: { suite in
            suite.models[0].artifact.declaredByteCount = 4096
        })
        let codes = validation.models.flatMap { $0.defects.map(\.code) }
        #expect(codes.contains(.artifactSizeMismatch))
        #expect(validation.exitCode == ApexExitCode.verificationFailed)
    }

    @Test("A digest is validated for shape only, and the limitation says so")
    func digestShape() throws {
        let (_, malformed) = try project(document: { suite in
            suite.models[0].artifact.declaredSHA256 = "not-a-digest"
        })
        #expect(malformed.models.flatMap { $0.defects.map(\.code) }.contains(.digestMalformed))

        // Well formed and certainly wrong: APEX does not recompute it, so this
        // is indistinguishable here from a correct digest. The limitation is
        // the only thing standing between that and a false claim.
        let (_, wellFormed) = try project(document: { suite in
            suite.models[0].artifact.declaredSHA256 = String(repeating: "0", count: 64)
        })
        #expect(wellFormed.defectCount == 0)
        #expect(wellFormed.limitations.contains { $0.contains("does not recompute") })
    }

    @Test("An extension belonging to another format is a defect, not a reinterpretation")
    func formatMismatch() throws {
        let (_, validation) = try project(artifactPath: "Models/Tagger.onnx")
        #expect(validation.models.flatMap { $0.defects.map(\.code) }.contains(.formatExtensionMismatch))
    }

    @Test("A workload requiring a metric APEX does not define is a defect")
    func unknownMetric() throws {
        let (_, validation) = try project(document: { suite in
            suite.models[0].workloads[0].requiredMetrics = ["intelligence.inference.accuracy"]
        })
        #expect(validation.models.flatMap { $0.defects.map(\.code) }.contains(.unknownMetric))
    }

    @Test("A measurement record that is not there is a declared and unmeasured workload")
    func measurementRecordAbsent() throws {
        let (_, validation) = try project(document: { suite in
            suite.models[0].workloads[0].measurementRecord = "evidence/warm.json"
        })
        #expect(validation.models.flatMap { $0.defects.map(\.code) }.contains(.measurementRecordAbsent))
    }

    @Test("An artifact that is not there is a defect naming the path")
    func artifactAbsent() throws {
        let (_, validation) = try project(artifactBytes: nil)
        let problems = validation.models.flatMap({ $0.problems })
        #expect(problems.contains { $0.code == .artifactAbsent })
        #expect(validation.models.first?.observedByteCount == nil)
    }

    @Test("A missing schema or boundary is incompleteness, never a defect")
    func incompletenessIsNotDefect() throws {
        let (_, validation) = try project(document: { suite in
            suite.models[0].inputs = []
            suite.models[0].outputs = []
            suite.models[0].privacy.processingBoundary = .undeclared
        })
        #expect(validation.defectCount == 0)
        #expect(validation.incompletenessCount == 3)
        #expect(validation.exitCode == ApexExitCode.success)
        for problem in validation.models.flatMap({ $0.incompleteness }) {
            #expect(problem.code.isIncompleteness, Comment(rawValue: problem.code.rawValue))
        }
    }

    @Test("Prohibited boundaries with no fallback is a defect: nothing states what happens instead")
    func fallbackRequired() throws {
        let (_, validation) = try project(document: { suite in
            suite.models[0].fallbackBehaviour = nil
        })
        #expect(validation.models.flatMap { $0.defects.map(\.code) }.contains(.fallbackUndeclared))
    }

    @Test("An artifact path outside the project is refused at validation")
    func artifactOutsideProject() throws {
        var suite = IntelligenceSuite(models: [
            DeclaredModel(
                id: "escape",
                version: "1.0.0",
                format: .coreML,
                artifact: ModelArtifact(path: "../../etc/passwd"),
                runtime: ModelRuntime(identity: "Core ML")
            ),
        ])
        #expect(throws: (any Error).self) { try suite.validated() }
        suite.models[0].artifact.path = "/etc/passwd"
        #expect(throws: (any Error).self) { try suite.validated() }
    }

    @Test("Every intelligence metric is imported, and none of them is a quality figure")
    func metricDiscipline() {
        #expect(IntelligenceMetricCatalogue.all.count == 8)
        for descriptor in IntelligenceMetricCatalogue.all {
            #expect(descriptor.method == .externalTool, Comment(rawValue: descriptor.id))
            #expect(descriptor.scope == .mobileApplication, Comment(rawValue: descriptor.id))
            #expect(!descriptor.limitations.isEmpty, Comment(rawValue: descriptor.id))
        }
        let names = IntelligenceMetricCatalogue.all.map(\.id).joined(separator: " ")
        for forbidden in ["accuracy", "precision", "recall", "f1"] {
            #expect(!names.contains(forbidden))
        }
    }

    @Test("No model format is parsed, and the limitations say which claims are the owner's")
    func noParserClaimed() throws {
        let (_, validation) = try project()
        #expect(validation.limitations.contains { $0.contains("parses no model artifact") })
        #expect(validation.limitations.contains { $0.contains("no accuracy") })
        for format in ModelFormat.allCases {
            #expect(!format.conventionalExtensions.isEmpty || format == .other)
        }
    }
}
