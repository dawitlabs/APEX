import ApexCore
import ApexPerformance
import ApexSentinel
import Foundation

/// What is wrong with a declared model, named rather than described.
///
/// Each code is a distinct defect with a distinct remedy, and three of them —
/// `artifactAbsent`, `artifactIsDirectory` and `digestNotRecomputed` — are
/// there so that a model APEX could not check does not read as a model APEX
/// checked.
public enum ModelProblemCode: String, Codable, Sendable, CaseIterable {
    case versionMissing = "version_missing"
    case runtimeIdentityMissing = "runtime_identity_missing"
    /// The declared artifact is not at the path the document names, so nothing
    /// about the bytes could be checked.
    case artifactAbsent = "artifact_absent"
    /// The path resolves to a directory, which a compiled Core ML model is. A
    /// directory has no single byte count to compare.
    case artifactIsDirectory = "artifact_is_directory"
    /// The declared byte count and the file's actual size differ.
    case artifactSizeMismatch = "artifact_size_mismatch"
    /// The declared digest is not a 64-character hexadecimal SHA-256.
    case digestMalformed = "digest_malformed"
    /// APEX recomputed the artifact's SHA-256 and it is not the declared one.
    /// These are not the bytes the document describes.
    case digestMismatch = "digest_mismatch"
    /// A digest is declared and APEX could not recompute it: no hashing
    /// backend, or no authorization to run one. The declaration establishes
    /// nothing about the bytes, which is not the same as being wrong.
    case digestNotComputed = "digest_not_computed"
    /// The artifact's extension belongs to a different format than the one
    /// declared.
    case formatExtensionMismatch = "format_extension_mismatch"
    case inputSchemaMissing = "input_schema_missing"
    case outputSchemaMissing = "output_schema_missing"
    /// A workload requires a metric that is not in the intelligence catalogue.
    case unknownMetric = "unknown_metric"
    /// A workload names a measurement record that is not there.
    case measurementRecordAbsent = "measurement_record_absent"
    /// The owner requires consent or account scoping but declared no processing
    /// boundary, so no boundary can be evaluated.
    case processingBoundaryUndeclared = "processing_boundary_undeclared"
    /// Private input, a prohibited boundary, and no fallback stated.
    case fallbackUndeclared = "fallback_undeclared"
    /// A model declaring no workload yields no measurement at all.
    case noWorkloadDeclared = "no_workload_declared"

    /// How much it matters. A mismatch between a declared size and the real
    /// file is the one that is certainly wrong rather than merely incomplete.
    public var severity: FindingSeverity {
        switch self {
        case .artifactSizeMismatch, .digestMalformed, .digestMismatch, .formatExtensionMismatch:
            return .high
        case .versionMissing, .runtimeIdentityMissing, .unknownMetric,
             .measurementRecordAbsent, .fallbackUndeclared:
            return .medium
        case .artifactAbsent, .processingBoundaryUndeclared, .digestNotComputed:
            return .low
        case .artifactIsDirectory, .inputSchemaMissing, .outputSchemaMissing, .noWorkloadDeclared:
            return .informational
        }
    }

    /// True where the code means APEX could not check something, as distinct
    /// from checking it and finding it wrong. These never fail the gate.
    public var isIncompleteness: Bool {
        switch self {
        case .artifactAbsent, .artifactIsDirectory, .inputSchemaMissing,
             .outputSchemaMissing, .noWorkloadDeclared, .processingBoundaryUndeclared,
             .digestNotComputed:
            return true
        default:
            return false
        }
    }
}

public struct ModelProblem: Codable, Sendable, Equatable {
    public var modelID: String
    public var code: ModelProblemCode
    public var severity: FindingSeverity
    public var message: String
    /// Project-relative, where the problem is about a file.
    public var path: String?

    public init(modelID: String, code: ModelProblemCode, message: String, path: String? = nil) {
        self.modelID = modelID
        self.code = code
        self.severity = code.severity
        self.message = message
        self.path = path
    }

    public static func ordered(_ problems: [ModelProblem]) -> [ModelProblem] {
        problems.sorted { lhs, rhs in
            if lhs.severity.rank != rhs.severity.rank { return lhs.severity.rank < rhs.severity.rank }
            if lhs.modelID != rhs.modelID { return lhs.modelID < rhs.modelID }
            return lhs.code.rawValue < rhs.code.rawValue
        }
    }
}

/// What APEX established about one declared model.
public struct ModelValidation: Codable, Sendable, Equatable {
    public var modelID: String
    public var version: String
    public var format: ModelFormat
    public var artifactPath: String
    /// The artifact's size on disk, where APEX could read it. Nil where the
    /// artifact is absent or is a directory.
    public var observedByteCount: Int?
    public var declaredByteCount: Int?
    /// What APEX established about the artifact's bytes. `nil` in a record
    /// written before Round 07, where no digest was ever recomputed.
    public var digest: ArtifactDigest?
    public var problems: [ModelProblem]
    public var declaredMetrics: [String]
    public var limitations: [String]

    public init(
        modelID: String,
        version: String,
        format: ModelFormat,
        artifactPath: String,
        observedByteCount: Int? = nil,
        declaredByteCount: Int? = nil,
        digest: ArtifactDigest? = nil,
        problems: [ModelProblem] = [],
        declaredMetrics: [String] = [],
        limitations: [String] = []
    ) {
        self.modelID = modelID
        self.version = version
        self.format = format
        self.artifactPath = artifactPath
        self.observedByteCount = observedByteCount
        self.declaredByteCount = declaredByteCount
        self.digest = digest
        self.problems = problems
        self.declaredMetrics = declaredMetrics
        self.limitations = limitations
    }

    /// Defects, as distinct from the things APEX could not check.
    public var defects: [ModelProblem] {
        problems.filter { !$0.code.isIncompleteness }
    }

    public var incompleteness: [ModelProblem] {
        problems.filter(\.code.isIncompleteness)
    }
}

public struct IntelligenceValidation: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var projectName: String
    public var suitePath: String
    public var models: [ModelValidation]
    public var limitations: [String]

    public init(
        schemaVersion: Int = IntelligenceValidation.currentSchemaVersion,
        projectName: String,
        suitePath: String,
        models: [ModelValidation],
        limitations: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.projectName = projectName
        self.suitePath = suitePath
        self.models = models
        self.limitations = limitations
    }

    public var defectCount: Int { models.reduce(0) { $0 + $1.defects.count } }
    public var incompletenessCount: Int { models.reduce(0) { $0 + $1.incompleteness.count } }

    public var exitCode: ApexExitCode {
        defectCount > 0 ? .verificationFailed : .success
    }
}

/// Validates declared model metadata, and verifies the one thing about an
/// artifact that can be verified without a parser: its size.
///
/// It loads no model, runs no inference, decodes nothing and reads no weights.
///
/// Since Round 07 the artifact's SHA-256 **is** recomputed, by the caller: this
/// module cannot spawn a process, so a `ProcessRunning`-backed
/// `ArtifactHasher` runs in the CLI and hands the results in as
/// ``ArtifactDigest`` values keyed by artifact path. A declared digest with no
/// computed counterpart is reported as `digest_not_computed`, which is an
/// incompleteness, and a computed digest that differs is `digest_mismatch`,
/// which is a defect. Neither establishes publisher authenticity
/// ([ADR 0020](../../Documentation/decisions/0020-intelligence-evidence-boundary.md)).
public enum IntelligenceValidator {
    public static let contentsUnverifiedLimitation =
        "APEX parses no model artifact in any format. The declared inputs, outputs, shapes, data types and quantization are the owner's claims, and nothing here checks them against the bytes."

    public static let digestLimitation =
        "A declared SHA-256 is validated for shape, and recomputed from the artifact's bytes where a hashing backend is available. A match establishes content identity against the declared digest; it does not establish that any particular publisher produced those bytes."

    public static let digestUncomputedLimitation =
        "No artifact digest was recomputed in this run, so every declared SHA-256 here was checked for shape only."

    public static let executionLimitation =
        "No model was loaded and no inference was run, on any device. Every performance figure for a model reaches APEX through 'apex benchmark import' and is labelled external_tool / mobile_application."

    public static let qualityLimitation =
        "APEX reports no accuracy, precision, recall or F1 figure, and quantization is never described as having preserved accuracy. Model quality needs a labelled dataset and a task-specific evaluation method, and APEX has neither."

    /// `digests` is keyed by the artifact path as the document declares it.
    /// An empty map means no hashing ran, which is reported rather than
    /// treated as nothing to check.
    public static func validate(
        suite: IntelligenceSuite,
        projectName: String,
        suitePath: String = IntelligenceSuite.defaultRelativePath,
        files: ProjectFileReader,
        digests: [String: ArtifactDigest] = [:]
    ) -> IntelligenceValidation {
        let models = suite.models
            .sorted { $0.id < $1.id }
            .map { validate(model: $0, files: files, digest: digests[$0.artifact.path]) }

        var limitations = [
            contentsUnverifiedLimitation,
            digestLimitation,
            executionLimitation,
            qualityLimitation,
        ]
        if digests.isEmpty { limitations.append(digestUncomputedLimitation) }

        return IntelligenceValidation(
            projectName: projectName,
            suitePath: suitePath,
            models: models,
            limitations: limitations
        )
    }

    static func validate(
        model: DeclaredModel,
        files: ProjectFileReader,
        digest: ArtifactDigest? = nil
    ) -> ModelValidation {
        var problems: [ModelProblem] = []
        var observedByteCount: Int?

        if model.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            problems.append(ModelProblem(
                modelID: model.id,
                code: .versionMissing,
                message: "the model declares no version, so no result can be attributed to a particular model"
            ))
        }
        if model.runtime.identity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            problems.append(ModelProblem(
                modelID: model.id,
                code: .runtimeIdentityMissing,
                message: "the model declares no runtime identity, so a measurement cannot say what executed it"
            ))
        }

        // MARK: the artifact

        let extensionName = (model.artifact.path as NSString).pathExtension.lowercased()
        let conventional = model.format.conventionalExtensions
        if !conventional.isEmpty, !extensionName.isEmpty, !conventional.contains(extensionName) {
            let otherFormat = ModelFormat.allCases.first {
                $0 != model.format && $0.conventionalExtensions.contains(extensionName)
            }
            let detail = otherFormat.map { " '.\(extensionName)' is the convention for \($0.rawValue)." } ?? ""
            problems.append(ModelProblem(
                modelID: model.id,
                code: .formatExtensionMismatch,
                message: "the artifact is declared \(model.format.rawValue) but its extension is '.\(extensionName)', which is not one of \(conventional.map { ".\($0)" }.joined(separator: ", ")).\(detail)",
                path: model.artifact.path
            ))
        }

        if let declared = model.artifact.declaredSHA256, !isHexadecimalDigest(declared) {
            problems.append(ModelProblem(
                modelID: model.id,
                code: .digestMalformed,
                message: "declaredSHA256 is not a 64-character hexadecimal digest, so it identifies nothing",
                path: model.artifact.path
            ))
        } else if let declared = model.artifact.declaredSHA256 {
            switch digest?.state {
            case .mismatched:
                problems.append(ModelProblem(
                    modelID: model.id,
                    code: .digestMismatch,
                    message: "declaredSHA256 is \(declared) but the artifact's bytes hash to \(digest?.computed ?? "a different digest"), so this is not the file the document describes",
                    path: model.artifact.path
                ))
            case .matched:
                break
            default:
                problems.append(ModelProblem(
                    modelID: model.id,
                    code: .digestNotComputed,
                    message: "declaredSHA256 was checked for shape only: \(digest?.detail ?? "no digest was recomputed in this run"), so the declaration establishes nothing about the bytes",
                    path: model.artifact.path
                ))
            }
        }

        if let url = files.resolve(model.artifact.path) {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
                if isDirectory.boolValue {
                    problems.append(ModelProblem(
                        modelID: model.id,
                        code: .artifactIsDirectory,
                        message: "the artifact is a directory, so it has no single byte count and the declared one was not checked",
                        path: model.artifact.path
                    ))
                } else if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                          let size = attributes[.size] as? Int {
                    observedByteCount = size
                    if let declared = model.artifact.declaredByteCount, declared != size {
                        problems.append(ModelProblem(
                            modelID: model.id,
                            code: .artifactSizeMismatch,
                            message: "declaredByteCount is \(declared) but the artifact is \(size) bytes, so the document does not describe this file",
                            path: model.artifact.path
                        ))
                    }
                }
            } else {
                problems.append(ModelProblem(
                    modelID: model.id,
                    code: .artifactAbsent,
                    message: "the artifact is not at this path, so nothing about its bytes was checked",
                    path: model.artifact.path
                ))
            }
        } else {
            problems.append(ModelProblem(
                modelID: model.id,
                code: .artifactAbsent,
                message: "the artifact path resolves outside the project root and was not read",
                path: model.artifact.path
            ))
        }

        // MARK: schema

        if model.inputs.isEmpty {
            problems.append(ModelProblem(
                modelID: model.id,
                code: .inputSchemaMissing,
                message: "no input schema is declared, so nothing states what this model takes"
            ))
        }
        if model.outputs.isEmpty {
            problems.append(ModelProblem(
                modelID: model.id,
                code: .outputSchemaMissing,
                message: "no output schema is declared, so nothing states what this model produces"
            ))
        }

        // MARK: workloads and metrics

        if model.workloads.isEmpty {
            problems.append(ModelProblem(
                modelID: model.id,
                code: .noWorkloadDeclared,
                message: "no workload is declared, so this model yields no measurement and no budget can apply to it"
            ))
        }
        for workload in model.workloads {
            for metric in workload.requiredMetrics
            where IntelligenceMetricCatalogue.descriptor(metric) == nil {
                problems.append(ModelProblem(
                    modelID: model.id,
                    code: .unknownMetric,
                    message: "workload '\(workload.id)' requires '\(metric)', which is not an intelligence metric. Run 'apex intelligence inspect --metrics' for the catalogue"
                ))
            }
            if let record = workload.measurementRecord, !files.exists(record) {
                problems.append(ModelProblem(
                    modelID: model.id,
                    code: .measurementRecordAbsent,
                    message: "workload '\(workload.id)' names the measurement record '\(record)', which is not there, so the workload is declared and unmeasured",
                    path: record
                ))
            }
        }

        // MARK: privacy

        if model.privacy.processingBoundary == .undeclared,
           model.privacy.consentRequired || model.privacy.accountScopedInputs
            || !model.privacy.prohibitedBoundaries.isEmpty {
            problems.append(ModelProblem(
                modelID: model.id,
                code: .processingBoundaryUndeclared,
                message: "the model declares privacy requirements but no processingBoundary, so no boundary can be evaluated against a trace"
            ))
        }
        let fallback = model.fallbackBehaviour?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if fallback.isEmpty, !model.privacy.prohibitedBoundaries.isEmpty {
            problems.append(ModelProblem(
                modelID: model.id,
                code: .fallbackUndeclared,
                message: "the model prohibits \(model.privacy.prohibitedBoundaries.count) processing boundary(ies) but declares no fallback, so nothing states what happens when the permitted path is unavailable"
            ))
        }

        return ModelValidation(
            modelID: model.id,
            version: model.version,
            format: model.format,
            artifactPath: model.artifact.path,
            observedByteCount: observedByteCount,
            declaredByteCount: model.artifact.declaredByteCount,
            digest: digest,
            problems: ModelProblem.ordered(problems),
            declaredMetrics: model.declaredMetrics,
            limitations: [contentsUnverifiedLimitation, digestLimitation]
        )
    }

    static func isHexadecimalDigest(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit && ($0.isNumber || $0.isLowercase || $0.isUppercase) }
    }
}
