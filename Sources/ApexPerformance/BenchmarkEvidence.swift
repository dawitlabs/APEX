import ApexCore
import Foundation

public enum IterationRole: String, Codable, Sendable {
    /// Run to let caches, the page cache and any runtime warm up. Excluded
    /// from every statistic by default, and never silently folded in.
    case warmup
    case measured
}

/// What happened to one iteration. A failed iteration stays in the evidence:
/// dropping it would make a workload that breaks half the time look fast.
public enum IterationOutcome: String, Codable, Sendable, CaseIterable {
    /// The process ran to completion with the expected exit status.
    case completed
    /// It ran to completion with a different exit status.
    case unexpectedExitStatus = "unexpected_exit_status"
    case terminatedBySignal = "terminated_by_signal"
    case timedOut = "timed_out"
    /// `posix_spawn` or the reap failed, so there is no measurement at all.
    case startFailed = "start_failed"
    case notExecuted = "not_executed"

    public var isSuccess: Bool { self == .completed }
}

public struct BenchmarkIteration: Codable, Sendable, Equatable {
    /// 1-based within its role.
    public var index: Int
    public var role: IterationRole
    public var outcome: IterationOutcome
    public var exitStatus: Int32?
    public var signal: Int32?
    public var startedAt: Date
    public var observations: [MetricObservation]
    public var note: String?

    public init(
        index: Int,
        role: IterationRole,
        outcome: IterationOutcome,
        exitStatus: Int32? = nil,
        signal: Int32? = nil,
        startedAt: Date,
        observations: [MetricObservation] = [],
        note: String? = nil
    ) {
        self.index = index
        self.role = role
        self.outcome = outcome
        self.exitStatus = exitStatus
        self.signal = signal
        self.startedAt = startedAt
        self.observations = observations
        self.note = note
    }

    public func observation(_ metricID: String) -> MetricObservation? {
        observations.first { $0.metricID == metricID }
    }
}

/// What a benchmark established. There is no "passed": a benchmark measures,
/// and whether the measurement is acceptable is a budget's question.
public enum BenchmarkOutcome: String, Codable, Sendable, CaseIterable {
    /// Every requested measured iteration completed, and every required metric
    /// has at least one usable sample.
    case measured
    /// Some measured iterations completed, or a required metric is missing.
    case partiallyMeasured = "partially_measured"
    /// No measured iteration completed.
    case failed
    /// Not authorized, so nothing ran.
    case notExecuted = "not_executed"
    /// Cannot run here at all, such as an executable this host does not have.
    case unsupported
    /// APEX itself could not do the work.
    case infrastructureError = "infrastructure_error"

    /// True for every outcome that is an absence of measurement.
    public var withholdsMeasurement: Bool { self != .measured }
}

/// The machine, the toolchain and the build a measurement belongs to.
///
/// No hostname and no user name: a benchmark record is meant to be attachable
/// to a public issue. Paths are made portable by the caller's redactor before
/// they reach this type.
public struct EnvironmentIdentity: Codable, Sendable, Equatable {
    public var operatingSystem: String
    public var operatingSystemVersion: String?
    public var kernelRelease: String?
    public var architecture: String
    public var cpuModel: String?
    public var logicalCPUCount: Int?
    public var memoryTotalBytes: Int?
    /// True when a container marker was observed. False means none was found,
    /// which is not proof of running on bare metal.
    public var containerized: Bool?
    /// From the cgroup the process is in. `nil` means unlimited or unreadable,
    /// and `containerLimitsObserved` says which.
    public var containerMemoryLimitBytes: Int?
    /// Effective CPU quota in cores, from `cpu.max`.
    public var containerCPUQuotaCores: Double?
    public var containerLimitsObserved: Bool
    public var toolchain: ToolchainIdentity?
    public var buildConfiguration: BuildConfigurationIdentity
    public var sourceRevision: String?
    /// Load average over the last minute, as a measure of interference.
    public var loadAverage1m: Double?
    public var measurementTool: String
    public var capturedAt: Date
    public var notes: [String]

    public init(
        operatingSystem: String,
        operatingSystemVersion: String? = nil,
        kernelRelease: String? = nil,
        architecture: String,
        cpuModel: String? = nil,
        logicalCPUCount: Int? = nil,
        memoryTotalBytes: Int? = nil,
        containerized: Bool? = nil,
        containerMemoryLimitBytes: Int? = nil,
        containerCPUQuotaCores: Double? = nil,
        containerLimitsObserved: Bool = false,
        toolchain: ToolchainIdentity? = nil,
        buildConfiguration: BuildConfigurationIdentity = .unspecified,
        sourceRevision: String? = nil,
        loadAverage1m: Double? = nil,
        measurementTool: String,
        capturedAt: Date,
        notes: [String] = []
    ) {
        self.operatingSystem = operatingSystem
        self.operatingSystemVersion = operatingSystemVersion
        self.kernelRelease = kernelRelease
        self.architecture = architecture
        self.cpuModel = cpuModel
        self.logicalCPUCount = logicalCPUCount
        self.memoryTotalBytes = memoryTotalBytes
        self.containerized = containerized
        self.containerMemoryLimitBytes = containerMemoryLimitBytes
        self.containerCPUQuotaCores = containerCPUQuotaCores
        self.containerLimitsObserved = containerLimitsObserved
        self.toolchain = toolchain
        self.buildConfiguration = buildConfiguration
        self.sourceRevision = sourceRevision
        self.loadAverage1m = loadAverage1m
        self.measurementTool = measurementTool
        self.capturedAt = capturedAt
        self.notes = notes
    }

    /// Differences that make two environments incomparable.
    ///
    /// The source revision is deliberately absent: a before-and-after
    /// comparison is *expected* to change it, and rejecting on that would
    /// refuse the comparison the tool exists for.
    public func blockingDifferences(from baseline: EnvironmentIdentity) -> [String] {
        var differences: [String] = []
        if operatingSystem != baseline.operatingSystem {
            differences.append("operating system (\(baseline.operatingSystem) → \(operatingSystem))")
        }
        if architecture != baseline.architecture {
            differences.append("architecture (\(baseline.architecture) → \(architecture))")
        }
        return differences
    }

    /// Differences that do not block a comparison but change how much it is
    /// worth. Two Linux hosts are not equivalent because both say "Linux".
    public func notableDifferences(from baseline: EnvironmentIdentity) -> [String] {
        var differences: [String] = []
        if cpuModel != baseline.cpuModel {
            differences.append("CPU model (\(baseline.cpuModel ?? "unknown") → \(cpuModel ?? "unknown"))")
        }
        if logicalCPUCount != baseline.logicalCPUCount {
            differences.append("logical CPU count (\(baseline.logicalCPUCount.map(String.init) ?? "unknown") → \(logicalCPUCount.map(String.init) ?? "unknown"))")
        }
        if kernelRelease != baseline.kernelRelease {
            differences.append("kernel (\(baseline.kernelRelease ?? "unknown") → \(kernelRelease ?? "unknown"))")
        }
        if containerMemoryLimitBytes != baseline.containerMemoryLimitBytes || containerCPUQuotaCores != baseline.containerCPUQuotaCores {
            differences.append("container limits differ, or were observable in only one of the two runs")
        }
        if toolchain?.versionDescription != baseline.toolchain?.versionDescription {
            differences.append("toolchain (\(baseline.toolchain?.versionDescription ?? "unknown") → \(toolchain?.versionDescription ?? "unknown"))")
        }
        if let current = loadAverage1m, let previous = baseline.loadAverage1m, abs(current - previous) > 1 {
            differences.append(String(format: "one-minute load average (%.2f → %.2f)", previous, current))
        }
        return differences
    }
}

/// Where a run's numbers came from: this binary, or somebody else's tool.
public enum BenchmarkEvidenceSource: String, Codable, Sendable {
    case executedByApex = "executed_by_apex"
    case importedExternal = "imported_external"
}

/// The tool that produced imported measurements. Present only on an imported
/// run, and never treated as authenticated.
public struct ExternalToolIdentity: Codable, Sendable, Equatable {
    public var name: String
    public var version: String?
    /// The artifact the numbers were read out of, as given by the importer.
    public var artifactPath: String?
    public var artifactByteCount: Int?
    /// FNV-1a 64-bit over the artifact's bytes. Deterministic and reproducible;
    /// not a cryptographic digest, so it detects accident, not tampering.
    public var artifactDigestFNV1a: String?
    public var notes: [String]

    public init(
        name: String,
        version: String? = nil,
        artifactPath: String? = nil,
        artifactByteCount: Int? = nil,
        artifactDigestFNV1a: String? = nil,
        notes: [String] = []
    ) {
        self.name = name
        self.version = version
        self.artifactPath = artifactPath
        self.artifactByteCount = artifactByteCount
        self.artifactDigestFNV1a = artifactDigestFNV1a
        self.notes = notes
    }
}

public struct BenchmarkResult: Codable, Sendable, Equatable {
    public var benchmarkID: String
    public var description: String
    public var component: String?
    public var workload: WorkloadIdentity
    public var outcome: BenchmarkOutcome
    public var summary: String
    /// The command as executed, redacted and with portable paths.
    public var command: CommandRecord?
    public var environmentPolicy: BenchmarkEnvironmentPolicy
    public var requestedWarmupIterations: Int
    public var requestedMeasuredIterations: Int
    public var completedWarmupIterations: Int
    public var completedMeasuredIterations: Int
    public var failedMeasuredIterations: Int
    /// Every iteration, warmups included, in the order they ran.
    public var iterations: [BenchmarkIteration]
    /// Computed from measured iterations only.
    public var statistics: [MetricStatistics]
    public var requiredMetrics: [String]
    public var missingRequiredMetrics: [String]
    public var limitations: [String]
    public var artifacts: [ArtifactReference]

    public init(
        benchmarkID: String,
        description: String,
        component: String? = nil,
        workload: WorkloadIdentity,
        outcome: BenchmarkOutcome,
        summary: String,
        command: CommandRecord? = nil,
        environmentPolicy: BenchmarkEnvironmentPolicy = .inheritMinimal,
        requestedWarmupIterations: Int,
        requestedMeasuredIterations: Int,
        completedWarmupIterations: Int = 0,
        completedMeasuredIterations: Int = 0,
        failedMeasuredIterations: Int = 0,
        iterations: [BenchmarkIteration] = [],
        statistics: [MetricStatistics] = [],
        requiredMetrics: [String] = [],
        missingRequiredMetrics: [String] = [],
        limitations: [String] = [],
        artifacts: [ArtifactReference] = []
    ) {
        self.benchmarkID = benchmarkID
        self.description = description
        self.component = component
        self.workload = workload
        self.outcome = outcome
        self.summary = summary
        self.command = command
        self.environmentPolicy = environmentPolicy
        self.requestedWarmupIterations = requestedWarmupIterations
        self.requestedMeasuredIterations = requestedMeasuredIterations
        self.completedWarmupIterations = completedWarmupIterations
        self.completedMeasuredIterations = completedMeasuredIterations
        self.failedMeasuredIterations = failedMeasuredIterations
        self.iterations = iterations
        self.statistics = statistics
        self.requiredMetrics = requiredMetrics
        self.missingRequiredMetrics = missingRequiredMetrics
        self.limitations = limitations
        self.artifacts = artifacts
    }

    public func statistics(for metricID: String) -> MetricStatistics? {
        statistics.first { $0.metricID == metricID }
    }

    public var measuredIterations: [BenchmarkIteration] {
        iterations.filter { $0.role == .measured }
    }

    /// Recomputes the statistics from the measured iterations.
    ///
    /// A stored summary is never trusted on its own: `apex benchmark inspect`
    /// and every comparison call this, so a record whose summaries were edited
    /// by hand does not survive being read.
    public func recomputedStatistics() -> [MetricStatistics] {
        let measured = measuredIterations
        var ordered: [String] = []
        var seen: Set<String> = []
        for iteration in measured {
            for observation in iteration.observations where seen.insert(observation.metricID).inserted {
                ordered.append(observation.metricID)
            }
        }
        return ordered.compactMap { metricID in
            DescriptiveStatistics.summarize(
                metricID: metricID,
                observations: measured.compactMap { $0.observation(metricID) }
            )
        }
    }
}

/// One `apex benchmark run`, or one imported document, as persisted.
public struct BenchmarkRun: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]

    public var schemaVersion: Int
    public var apexVersion: String
    public var runID: String
    public var generatedAt: Date
    public var projectName: String
    public var projectRoot: String
    public var source: BenchmarkEvidenceSource
    public var externalTool: ExternalToolIdentity?
    public var environment: EnvironmentIdentity
    public var results: [BenchmarkResult]
    public var limitations: [String]

    public init(
        schemaVersion: Int = BenchmarkRun.currentSchemaVersion,
        apexVersion: String = Apex.version,
        runID: String,
        generatedAt: Date,
        projectName: String,
        projectRoot: String,
        source: BenchmarkEvidenceSource,
        externalTool: ExternalToolIdentity? = nil,
        environment: EnvironmentIdentity,
        results: [BenchmarkResult],
        limitations: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.apexVersion = apexVersion
        self.runID = runID
        self.generatedAt = generatedAt
        self.projectName = projectName
        self.projectRoot = projectRoot
        self.source = source
        self.externalTool = externalTool
        self.environment = environment
        self.results = results
        self.limitations = limitations
    }

    public func result(_ benchmarkID: String) -> BenchmarkResult? {
        results.first { $0.benchmarkID == benchmarkID }
    }

    /// A run where anything withheld a measurement cannot be reported as a
    /// clean measurement run.
    public var exitCode: ApexExitCode {
        if results.isEmpty { return .usageError }
        if results.contains(where: { $0.outcome == .infrastructureError }) { return .infrastructureError }
        return results.allSatisfy { $0.outcome == .measured } ? .success : .verificationFailed
    }

    public static func decode(from data: Data) throws -> BenchmarkRun {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(SchemaProbe.self, from: data) else {
            throw ApexError.configurationInvalid(reason: "benchmark evidence is not valid APEX JSON")
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        return try ApexJSON.decoder().decode(BenchmarkRun.self, from: data)
    }

    public func encoded() throws -> Data {
        try ApexJSON.encoder().encode(self)
    }
}
