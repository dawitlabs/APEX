import ApexCore
import Foundation

/// What the child process inherits.
///
/// `inheritMinimal` is the default because a benchmark's environment is part of
/// its identity: passing the whole shell through makes the measurement depend
/// on whoever ran it, and carries credentials into a process APEX spawned.
public enum BenchmarkEnvironmentPolicy: String, Codable, Sendable, CaseIterable {
    /// `PATH`, `HOME`, `LANG`, `LC_ALL` and `TMPDIR` only.
    case inheritMinimal = "inherit_minimal"
    /// Every variable of the `apex` process. Recorded as a limitation, because
    /// the measurement is then not reproducible from the definition alone.
    case inheritAll = "inherit_all"
    /// Only the variables the definition states, plus `PATH`.
    case explicit

    public static let minimalKeys = ["PATH", "HOME", "LANG", "LC_ALL", "TMPDIR"]
}

/// Debug and release are not comparable, so the configuration a workload was
/// built in is part of its identity rather than a note beside it.
public enum BuildConfigurationIdentity: String, Codable, Sendable, CaseIterable {
    case debug
    case release
    /// The workload is not a build product of this project, or the owner did
    /// not state which configuration it came from.
    case unspecified
}

public enum BenchmarkCleanupPolicy: String, Codable, Sendable {
    /// Remove the per-iteration scratch directory after each iteration.
    case removeScratch = "remove_scratch"
    /// Keep it, and record it as an artifact.
    case keepScratch = "keep_scratch"
}

/// Hard ceilings on what a definition may ask for.
///
/// A benchmark definition is executable intent that lives in a file in the
/// repository, so a pull request could otherwise ask APEX to run a workload ten
/// million times. These bounds are in the suite file so that raising one is a
/// visible change.
public struct BenchmarkLimits: Codable, Sendable, Equatable {
    public var maximumWarmupIterations: Int
    public var maximumMeasuredIterations: Int
    public var maximumTimeoutSeconds: Int
    public var maximumCapturedBytesPerIteration: Int
    /// Ceiling on the whole invocation, measured across every iteration of
    /// every selected benchmark.
    public var maximumTotalSeconds: Int

    public init(
        maximumWarmupIterations: Int = 50,
        maximumMeasuredIterations: Int = 500,
        maximumTimeoutSeconds: Int = 900,
        maximumCapturedBytesPerIteration: Int = 1 << 20,
        maximumTotalSeconds: Int = 3600
    ) {
        self.maximumWarmupIterations = maximumWarmupIterations
        self.maximumMeasuredIterations = maximumMeasuredIterations
        self.maximumTimeoutSeconds = maximumTimeoutSeconds
        self.maximumCapturedBytesPerIteration = maximumCapturedBytesPerIteration
        self.maximumTotalSeconds = maximumTotalSeconds
    }

    public static let `default` = BenchmarkLimits()
}

/// One workload, stated in full.
///
/// There is no shell and no scripting language here: the executable and its
/// arguments go to `posix_spawn` as an array, so nothing in a definition can
/// chain a second command. Setup a workload needs is *described* in
/// `setupRequirements` and performed by whoever runs the benchmark; APEX does
/// not run setup commands, because that would be a second executable surface
/// with none of this one's validation.
public struct BenchmarkDefinition: Codable, Sendable, Equatable {
    public var id: String
    public var description: String
    /// The component this workload exercises, as `apex inspect` names it.
    /// Recorded for the reader; APEX does not derive the command from it.
    public var component: String?
    /// A path relative to the project root, or a bare name resolved on `PATH`.
    /// An absolute path is refused: a definition that can name any file on the
    /// machine is not reviewable in a pull request.
    public var executable: String
    public var arguments: [String]
    /// Relative to the project root. Defaults to the root itself.
    public var workingDirectory: String
    public var environmentPolicy: BenchmarkEnvironmentPolicy
    public var environment: [String: String]?
    /// Prerequisites a reader must satisfy by hand, such as "swift build -c
    /// release has been run". Never executed.
    public var setupRequirements: [String]
    public var warmupIterations: Int
    public var measuredIterations: Int
    public var timeoutSeconds: Int
    public var expectedExitStatus: Int32
    /// Metrics without which this benchmark establishes nothing. A missing
    /// required metric makes the result `partially_measured` at best, and
    /// fails any budget that names it.
    public var requiredMetrics: [String]
    /// Collected when available; absence is recorded, not treated as zero.
    public var optionalMetrics: [String]
    public var buildConfiguration: BuildConfigurationIdentity
    /// Raised by the owner whenever the workload's meaning changes. Two runs
    /// with different workload versions are not compared.
    public var workloadVersion: Int
    /// An owner-stated identity for the input, such as a fixture name and
    /// size. Part of the workload identity.
    public var inputIdentity: String?
    public var cleanup: BenchmarkCleanupPolicy

    public init(
        id: String,
        description: String,
        component: String? = nil,
        executable: String,
        arguments: [String] = [],
        workingDirectory: String = ".",
        environmentPolicy: BenchmarkEnvironmentPolicy = .inheritMinimal,
        environment: [String: String]? = nil,
        setupRequirements: [String] = [],
        warmupIterations: Int = 2,
        measuredIterations: Int = 10,
        timeoutSeconds: Int = 120,
        expectedExitStatus: Int32 = 0,
        requiredMetrics: [String] = [MetricCatalogue.elapsedWallClock.id],
        optionalMetrics: [String] = MetricCatalogue.defaultMetricIDs,
        buildConfiguration: BuildConfigurationIdentity = .unspecified,
        workloadVersion: Int = 1,
        inputIdentity: String? = nil,
        cleanup: BenchmarkCleanupPolicy = .removeScratch
    ) {
        self.id = id
        self.description = description
        self.component = component
        self.executable = executable
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environmentPolicy = environmentPolicy
        self.environment = environment
        self.setupRequirements = setupRequirements
        self.warmupIterations = warmupIterations
        self.measuredIterations = measuredIterations
        self.timeoutSeconds = timeoutSeconds
        self.expectedExitStatus = expectedExitStatus
        self.requiredMetrics = requiredMetrics
        self.optionalMetrics = optionalMetrics
        self.buildConfiguration = buildConfiguration
        self.workloadVersion = workloadVersion
        self.inputIdentity = inputIdentity
        self.cleanup = cleanup
    }

    /// Defaults are supplied for every field but the three that cannot be
    /// guessed, so a hand-written definition is four lines rather than twenty.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = BenchmarkDefinition(id: "", description: "", executable: "")
        id = try container.decode(String.self, forKey: .id)
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        component = try container.decodeIfPresent(String.self, forKey: .component)
        executable = try container.decode(String.self, forKey: .executable)
        arguments = try container.decodeIfPresent([String].self, forKey: .arguments) ?? []
        workingDirectory = try container.decodeIfPresent(String.self, forKey: .workingDirectory) ?? "."
        environmentPolicy = try container.decodeIfPresent(BenchmarkEnvironmentPolicy.self, forKey: .environmentPolicy) ?? .inheritMinimal
        environment = try container.decodeIfPresent([String: String].self, forKey: .environment)
        setupRequirements = try container.decodeIfPresent([String].self, forKey: .setupRequirements) ?? []
        warmupIterations = try container.decodeIfPresent(Int.self, forKey: .warmupIterations) ?? defaults.warmupIterations
        measuredIterations = try container.decodeIfPresent(Int.self, forKey: .measuredIterations) ?? defaults.measuredIterations
        timeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? defaults.timeoutSeconds
        expectedExitStatus = try container.decodeIfPresent(Int32.self, forKey: .expectedExitStatus) ?? 0
        requiredMetrics = try container.decodeIfPresent([String].self, forKey: .requiredMetrics) ?? defaults.requiredMetrics
        optionalMetrics = try container.decodeIfPresent([String].self, forKey: .optionalMetrics) ?? defaults.optionalMetrics
        buildConfiguration = try container.decodeIfPresent(BuildConfigurationIdentity.self, forKey: .buildConfiguration) ?? .unspecified
        workloadVersion = try container.decodeIfPresent(Int.self, forKey: .workloadVersion) ?? 1
        inputIdentity = try container.decodeIfPresent(String.self, forKey: .inputIdentity)
        cleanup = try container.decodeIfPresent(BenchmarkCleanupPolicy.self, forKey: .cleanup) ?? .removeScratch
    }

    /// Every metric this definition asks for, required first, de-duplicated.
    public var metricIDs: [String] {
        var seen: Set<String> = []
        return (requiredMetrics + optionalMetrics).filter { seen.insert($0).inserted }
    }

    public var workloadIdentity: WorkloadIdentity {
        WorkloadIdentity(definition: self)
    }

    public func validated(against limits: BenchmarkLimits) throws -> BenchmarkDefinition {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            throw ApexError.configurationInvalid(reason: "a benchmark definition has an empty id")
        }
        guard trimmedID == id, id.allSatisfy({ $0.isLetter || $0.isNumber || "._-:".contains($0) }) else {
            throw ApexError.configurationInvalid(reason: "benchmark id '\(id)' may contain only letters, digits, '.', '_', '-' and ':'")
        }
        guard !executable.isEmpty else {
            throw ApexError.configurationInvalid(reason: "benchmark '\(id)': executable must not be empty")
        }
        guard !executable.hasPrefix("/") else {
            throw ApexError.configurationInvalid(
                reason: "benchmark '\(id)': executable must be a path inside the project or a bare name on PATH, not the absolute path '\(executable)'"
            )
        }
        if executable.contains("/") {
            try ApexConfiguration.requireInsideRoot(executable, field: "benchmark '\(id)': executable")
        }
        try ApexConfiguration.requireInsideRoot(workingDirectory, field: "benchmark '\(id)': workingDirectory")
        guard warmupIterations >= 0, warmupIterations <= limits.maximumWarmupIterations else {
            throw ApexError.configurationInvalid(
                reason: "benchmark '\(id)': warmupIterations must be between 0 and \(limits.maximumWarmupIterations), got \(warmupIterations)"
            )
        }
        guard measuredIterations >= 1, measuredIterations <= limits.maximumMeasuredIterations else {
            throw ApexError.configurationInvalid(
                reason: "benchmark '\(id)': measuredIterations must be between 1 and \(limits.maximumMeasuredIterations), got \(measuredIterations)"
            )
        }
        guard timeoutSeconds >= 1, timeoutSeconds <= limits.maximumTimeoutSeconds else {
            throw ApexError.configurationInvalid(
                reason: "benchmark '\(id)': timeoutSeconds must be between 1 and \(limits.maximumTimeoutSeconds), got \(timeoutSeconds)"
            )
        }
        guard !requiredMetrics.isEmpty else {
            throw ApexError.configurationInvalid(
                reason: "benchmark '\(id)': requiredMetrics must name at least one metric, or the benchmark can pass having measured nothing"
            )
        }
        for metric in metricIDs where MetricCatalogue.descriptor(metric) == nil {
            throw ApexError.configurationInvalid(
                reason: "benchmark '\(id)': unknown metric '\(metric)'. Run 'apex benchmark list --metrics' for the catalogue"
            )
        }
        if environmentPolicy == .explicit, environment == nil || environment?.isEmpty == true {
            throw ApexError.configurationInvalid(
                reason: "benchmark '\(id)': environmentPolicy 'explicit' needs an environment map"
            )
        }
        for key in (environment ?? [:]).keys where Redactor.isSensitiveEnvironmentKey(key) {
            throw ApexError.configurationInvalid(
                reason: "benchmark '\(id)': environment variable '\(key)' is credential-shaped; APEX will not pass a secret into a benchmarked process"
            )
        }
        return self
    }
}

/// What makes two measurements of "the same thing" the same thing.
///
/// A digest over the fields that change what is executed. The command and the
/// version are kept beside it in plain text, so a mismatch is readable rather
/// than only detectable.
public struct WorkloadIdentity: Codable, Sendable, Equatable {
    public var benchmarkID: String
    public var workloadVersion: Int
    public var executable: String
    public var arguments: [String]
    public var workingDirectory: String
    public var inputIdentity: String?
    public var buildConfiguration: BuildConfigurationIdentity
    /// FNV-1a 64-bit over the fields above. Deterministic across machines and
    /// Swift releases; not a cryptographic digest and not an integrity check.
    public var digest: String

    public init(definition: BenchmarkDefinition) {
        benchmarkID = definition.id
        workloadVersion = definition.workloadVersion
        executable = definition.executable
        arguments = definition.arguments
        workingDirectory = definition.workingDirectory
        inputIdentity = definition.inputIdentity
        buildConfiguration = definition.buildConfiguration
        digest = FindingFingerprint.hash(
            ([
                definition.id,
                String(definition.workloadVersion),
                definition.executable,
                definition.workingDirectory,
                definition.inputIdentity ?? "",
                definition.buildConfiguration.rawValue,
            ] + definition.arguments).joined(separator: "\0")
        )
    }

    /// Fields whose difference makes two measurements incomparable, named one
    /// by one rather than reduced to a digest mismatch.
    public func mismatches(against other: WorkloadIdentity) -> [String] {
        var differences: [String] = []
        if benchmarkID != other.benchmarkID { differences.append("benchmark id (\(other.benchmarkID) → \(benchmarkID))") }
        if workloadVersion != other.workloadVersion { differences.append("workload version (\(other.workloadVersion) → \(workloadVersion))") }
        if executable != other.executable { differences.append("executable (\(other.executable) → \(executable))") }
        if arguments != other.arguments { differences.append("arguments (\(other.arguments.joined(separator: " ")) → \(arguments.joined(separator: " ")))") }
        if workingDirectory != other.workingDirectory { differences.append("working directory (\(other.workingDirectory) → \(workingDirectory))") }
        if inputIdentity != other.inputIdentity { differences.append("input identity (\(other.inputIdentity ?? "none") → \(inputIdentity ?? "none"))") }
        if buildConfiguration != other.buildConfiguration {
            differences.append("build configuration (\(other.buildConfiguration.rawValue) → \(buildConfiguration.rawValue))")
        }
        return differences
    }
}

/// The benchmark suite file, `.apex/benchmarks.json`.
///
/// It is deliberately not part of `.apex/config.json`: `apex init` writes a
/// configuration for every project, and a file that can name an executable
/// should not appear in a project by default.
public struct BenchmarkSuite: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]
    public static let defaultRelativePath = ".apex/benchmarks.json"

    public var schemaVersion: Int
    public var limits: BenchmarkLimits
    public var benchmarks: [BenchmarkDefinition]
    public var budgets: [PerformanceBudget]

    public init(
        schemaVersion: Int = BenchmarkSuite.currentSchemaVersion,
        limits: BenchmarkLimits = .default,
        benchmarks: [BenchmarkDefinition] = [],
        budgets: [PerformanceBudget] = []
    ) {
        self.schemaVersion = schemaVersion
        self.limits = limits
        self.benchmarks = benchmarks
        self.budgets = budgets
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        limits = try container.decodeIfPresent(BenchmarkLimits.self, forKey: .limits) ?? .default
        benchmarks = try container.decodeIfPresent([BenchmarkDefinition].self, forKey: .benchmarks) ?? []
        budgets = try container.decodeIfPresent([PerformanceBudget].self, forKey: .budgets) ?? []
    }

    public func benchmark(id: String) -> BenchmarkDefinition? {
        benchmarks.first { $0.id == id }
    }

    public func validated() throws -> BenchmarkSuite {
        guard Self.supportedSchemaVersions.contains(schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: schemaVersion, supported: Self.currentSchemaVersion)
        }
        guard limits.maximumMeasuredIterations >= 1, limits.maximumTimeoutSeconds >= 1,
              limits.maximumCapturedBytesPerIteration >= 1024, limits.maximumTotalSeconds >= 1 else {
            throw ApexError.configurationInvalid(reason: "benchmark limits must all be positive, with maximumCapturedBytesPerIteration at least 1024")
        }
        var seen: Set<String> = []
        for definition in benchmarks {
            _ = try definition.validated(against: limits)
            guard seen.insert(definition.id).inserted else {
                throw ApexError.configurationInvalid(reason: "benchmark id '\(definition.id)' is declared more than once")
            }
        }
        var budgetIDs: Set<String> = []
        for budget in budgets {
            _ = try budget.validated()
            guard budgetIDs.insert(budget.id).inserted else {
                throw ApexError.configurationInvalid(reason: "performance budget id '\(budget.id)' is declared more than once")
            }
            guard seen.contains(budget.benchmark) || budget.traceDerivedBenchmark else {
                throw ApexError.configurationInvalid(
                    reason: "performance budget '\(budget.id)' names benchmark '\(budget.benchmark)', which this suite does not declare. A budget on a scenario measured by 'apex experience measure' declares traceDerivedBenchmark: true, because a trace-derived scenario has no executable to declare"
                )
            }
        }
        return self
    }

    public static func decode(from data: Data) throws -> BenchmarkSuite {
        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(SchemaProbe.self, from: data) else {
            throw ApexError.configurationInvalid(reason: "benchmark suite is not valid APEX JSON (expected an object with schemaVersion)")
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        do {
            return try ApexJSON.decoder().decode(BenchmarkSuite.self, from: data).validated()
        } catch let error as ApexError {
            throw error
        } catch {
            throw ApexError.configurationInvalid(reason: String(describing: error))
        }
    }

    public func encoded() throws -> Data {
        try ApexJSON.encoder().encode(self)
    }

    /// Reads the suite, or returns `nil` when the project declares none.
    public static func load(projectRoot: URL, relativePath: String = BenchmarkSuite.defaultRelativePath) throws -> BenchmarkSuite? {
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
