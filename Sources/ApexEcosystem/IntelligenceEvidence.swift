import ApexCore
import ApexPerformance
import ApexSentinel
import Foundation

/// A model artifact's declared format.
///
/// Closed, because a verifier cannot evaluate anything about a format it does
/// not know. `other` exists for a runtime APEX has no conventions for, and it
/// disables the one format check there is rather than guessing.
///
/// **No format here is parsed.** APEX implements no model reader for any of
/// them: the declared metadata is validated, and the artifact's contents are
/// reported as unverified. A guessed binary parser produces confident numbers
/// that are wrong.
public enum ModelFormat: String, Codable, Sendable, CaseIterable {
    case coreML = "core_ml"
    /// A compiled Core ML model, which is a directory rather than a file.
    case coreMLCompiled = "core_ml_compiled"
    case onnx
    case liteRT = "lite_rt"
    case other

    /// Extensions the vendor's own tooling produces. Used for one cheap check:
    /// an artifact whose extension belongs to another format is very likely
    /// mislabelled, and that is worth saying before anybody measures it.
    public var conventionalExtensions: [String] {
        switch self {
        case .coreML: return ["mlmodel", "mlpackage"]
        case .coreMLCompiled: return ["mlmodelc"]
        case .onnx: return ["onnx", "ort"]
        case .liteRT: return ["tflite", "litertmodel"]
        case .other: return []
        }
    }

    public static func parse(_ raw: String) throws -> ModelFormat {
        guard let value = ModelFormat(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown model format '\(raw)'. Available: \(ModelFormat.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return value
    }
}

/// Where the owner says inference happens.
///
/// A declaration, never an observation. A trace reporting local inference is
/// not independent proof that nothing left the device, and this field does not
/// become proof by being written down.
public enum ProcessingBoundary: String, Codable, Sendable, CaseIterable {
    case onDevice = "on_device"
    case onDeviceWithRemoteFallback = "on_device_with_remote_fallback"
    case remote
    /// The owner has not said, so no boundary invariant can be evaluated.
    case undeclared
}

public struct ModelArtifact: Codable, Sendable, Equatable {
    /// Project-relative. An absolute path or one containing `..` is refused.
    public var path: String
    /// What the owner says the artifact weighs. APEX checks this against the
    /// filesystem, which is the one piece of a model artifact it can verify
    /// without a parser.
    public var declaredByteCount: Int?
    /// The owner's digest claim. APEX validates its shape and does not
    /// recompute it: the same decision `apex design compare` makes about a
    /// screenshot's digest, for the same reason.
    public var declaredSHA256: String?

    public init(path: String, declaredByteCount: Int? = nil, declaredSHA256: String? = nil) {
        self.path = path
        self.declaredByteCount = declaredByteCount
        self.declaredSHA256 = declaredSHA256
    }
}

public struct ModelSchemaField: Codable, Sendable, Equatable {
    public var name: String
    /// As the owner writes it: `float32`, `int8`, `string`. APEX makes no claim
    /// about it.
    public var dataType: String
    /// As the owner writes it: `[1, 128]`. Free text, because APEX parses no
    /// model and cannot check it.
    public var shape: String?

    public init(name: String, dataType: String, shape: String? = nil) {
        self.name = name
        self.dataType = dataType
        self.shape = shape
    }
}

public struct ModelRuntime: Codable, Sendable, Equatable {
    /// `Core ML`, `LiteRT 1.2`, `onnxruntime-mobile`. The owner's words.
    public var identity: String
    /// What the owner asked for: `cpu`, `gpu`, `neural_engine`, `nnapi`. A
    /// request, never a record of what executed.
    public var requestedBackend: String?
    /// What the owner says the model needs of a device.
    public var deviceCapability: String?
    /// `int8`, `float16`, `dynamic_range`. Declared, never derived: APEX reads
    /// no weights.
    public var quantization: String?

    public init(
        identity: String,
        requestedBackend: String? = nil,
        deviceCapability: String? = nil,
        quantization: String? = nil
    ) {
        self.identity = identity
        self.requestedBackend = requestedBackend
        self.deviceCapability = deviceCapability
        self.quantization = quantization
    }
}

public struct ModelPrivacyPolicy: Codable, Sendable, Equatable {
    public var processingBoundary: ProcessingBoundary
    /// The model's inputs belong to one account, so an inference started under
    /// one account must not produce a result applied under another.
    public var accountScopedInputs: Bool
    /// The user must have consented before an inference runs.
    public var consentRequired: Bool
    /// Boundaries a private input must not cross, named by the owner. An
    /// `authorization.*` invariant in an interaction trace is how one of these
    /// is actually evaluated.
    public var prohibitedBoundaries: [String]

    public init(
        processingBoundary: ProcessingBoundary = .undeclared,
        accountScopedInputs: Bool = false,
        consentRequired: Bool = false,
        prohibitedBoundaries: [String] = []
    ) {
        self.processingBoundary = processingBoundary
        self.accountScopedInputs = accountScopedInputs
        self.consentRequired = consentRequired
        self.prohibitedBoundaries = prohibitedBoundaries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        processingBoundary = try container.decodeIfPresent(
            ProcessingBoundary.self, forKey: .processingBoundary
        ) ?? .undeclared
        accountScopedInputs = try container.decodeIfPresent(Bool.self, forKey: .accountScopedInputs) ?? false
        consentRequired = try container.decodeIfPresent(Bool.self, forKey: .consentRequired) ?? false
        prohibitedBoundaries = try container.decodeIfPresent([String].self, forKey: .prohibitedBoundaries) ?? []
    }
}

/// One inference workload the owner measures, and the metrics it must yield.
public struct InferenceWorkload: Codable, Sendable, Equatable {
    public var id: String
    public var description: String
    /// Metric ids from `IntelligenceMetricCatalogue`. A workload declaring one
    /// it does not produce is reported as partially measured; a missing
    /// required metric never reads as zero.
    public var requiredMetrics: [String]
    /// Project-relative path to the measurement record imported for this
    /// workload, where the owner names one.
    public var measurementRecord: String?

    public init(
        id: String,
        description: String,
        requiredMetrics: [String] = [],
        measurementRecord: String? = nil
    ) {
        self.id = id
        self.description = description
        self.requiredMetrics = requiredMetrics
        self.measurementRecord = measurementRecord
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        description = try container.decode(String.self, forKey: .description)
        requiredMetrics = try container.decodeIfPresent([String].self, forKey: .requiredMetrics) ?? []
        measurementRecord = try container.decodeIfPresent(String.self, forKey: .measurementRecord)
    }
}

public struct DeclaredModel: Codable, Sendable, Equatable {
    public var id: String
    public var version: String
    public var format: ModelFormat
    public var artifact: ModelArtifact
    public var runtime: ModelRuntime
    public var inputs: [ModelSchemaField]
    public var outputs: [ModelSchemaField]
    public var privacy: ModelPrivacyPolicy
    public var workloads: [InferenceWorkload]
    /// What happens when the model is unavailable or inference fails. A
    /// declaration the owner must write: APEX cannot infer a fallback.
    public var fallbackBehaviour: String?

    public init(
        id: String,
        version: String,
        format: ModelFormat,
        artifact: ModelArtifact,
        runtime: ModelRuntime,
        inputs: [ModelSchemaField] = [],
        outputs: [ModelSchemaField] = [],
        privacy: ModelPrivacyPolicy = ModelPrivacyPolicy(),
        workloads: [InferenceWorkload] = [],
        fallbackBehaviour: String? = nil
    ) {
        self.id = id
        self.version = version
        self.format = format
        self.artifact = artifact
        self.runtime = runtime
        self.inputs = inputs
        self.outputs = outputs
        self.privacy = privacy
        self.workloads = workloads
        self.fallbackBehaviour = fallbackBehaviour
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        version = try container.decode(String.self, forKey: .version)
        format = try container.decode(ModelFormat.self, forKey: .format)
        artifact = try container.decode(ModelArtifact.self, forKey: .artifact)
        runtime = try container.decode(ModelRuntime.self, forKey: .runtime)
        inputs = try container.decodeIfPresent([ModelSchemaField].self, forKey: .inputs) ?? []
        outputs = try container.decodeIfPresent([ModelSchemaField].self, forKey: .outputs) ?? []
        privacy = try container.decodeIfPresent(
            ModelPrivacyPolicy.self, forKey: .privacy
        ) ?? ModelPrivacyPolicy()
        workloads = try container.decodeIfPresent([InferenceWorkload].self, forKey: .workloads) ?? []
        fallbackBehaviour = try container.decodeIfPresent(String.self, forKey: .fallbackBehaviour)
    }

    /// Metric ids across every workload, deduplicated.
    public var declaredMetrics: [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for workload in workloads {
            for metric in workload.requiredMetrics where seen.insert(metric).inserted {
                result.append(metric)
            }
        }
        return result.sorted()
    }
}

/// `.apex/intelligence.json`: the models a product runs on a device, what they
/// are, and what the owner requires of them.
public struct IntelligenceSuite: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]
    public static let defaultRelativePath = ".apex/intelligence.json"

    public var schemaVersion: Int
    public var models: [DeclaredModel]

    public init(
        schemaVersion: Int = IntelligenceSuite.currentSchemaVersion,
        models: [DeclaredModel] = []
    ) {
        self.schemaVersion = schemaVersion
        self.models = models
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        models = try container.decodeIfPresent([DeclaredModel].self, forKey: .models) ?? []
    }

    public func model(id: String) -> DeclaredModel? {
        models.first { $0.id == id }
    }

    public func validated() throws -> IntelligenceSuite {
        guard Self.supportedSchemaVersions.contains(schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: schemaVersion, supported: Self.currentSchemaVersion)
        }
        var seen: Set<String> = []
        for model in models {
            guard !model.id.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw ApexError.configurationInvalid(
                    reason: "\(Self.defaultRelativePath): a model needs an id"
                )
            }
            guard seen.insert(model.id).inserted else {
                throw ApexError.configurationInvalid(
                    reason: "\(Self.defaultRelativePath): two models share the id '\(model.id)'"
                )
            }
            try ApexConfiguration.requireInsideRoot(
                model.artifact.path,
                field: "\(Self.defaultRelativePath): model '\(model.id)' artifact.path"
            )
            if let record = model.workloads.compactMap(\.measurementRecord).first {
                try ApexConfiguration.requireInsideRoot(
                    record,
                    field: "\(Self.defaultRelativePath): model '\(model.id)' measurementRecord"
                )
            }
            var workloadIDs: Set<String> = []
            for workload in model.workloads {
                guard workloadIDs.insert(workload.id).inserted else {
                    throw ApexError.configurationInvalid(
                        reason: "\(Self.defaultRelativePath): model '\(model.id)' declares the workload '\(workload.id)' twice"
                    )
                }
            }
        }
        return self
    }

    public static func decode(from data: Data) throws -> IntelligenceSuite {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(SchemaProbe.self, from: data) else {
            throw ApexError.configurationInvalid(
                reason: "\(defaultRelativePath) is not valid APEX JSON (expected an object with schemaVersion)"
            )
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        let suite: IntelligenceSuite
        do {
            suite = try ApexJSON.decoder().decode(IntelligenceSuite.self, from: data)
        } catch let error as DecodingError {
            throw ApexError.configurationInvalid(
                reason: "\(defaultRelativePath) is malformed: \(DecodingDiagnostic.describe(error))"
            )
        }
        return try suite.validated()
    }

    public func encoded() throws -> Data {
        try ApexJSON.encoder().encode(self)
    }

    public static func load(
        projectRoot: URL,
        relativePath: String = IntelligenceSuite.defaultRelativePath
    ) throws -> IntelligenceSuite? {
        let url = projectRoot.appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ApexError.unreadable(path: url.path, reason: error.localizedDescription)
        }
        return try decode(from: data)
    }
}
