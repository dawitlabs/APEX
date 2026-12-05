import ApexCore
import Foundation

/// The unit a metric is stored in. There is no implicit conversion anywhere:
/// two observations are comparable only when their units are identical, so a
/// value in kilobytes is converted to bytes at the point of capture and the
/// conversion is recorded in the metric's method rather than inferred later.
public enum MeasurementUnit: String, Codable, Sendable, CaseIterable {
    case seconds
    case bytes
    case count
    /// 512-byte blocks, which is the unit `getrusage` reports I/O in.
    case blocks512 = "blocks_512"
    case fraction

    /// Values below zero are impossible in these units, so a negative sample
    /// is a defect in the measurement rather than a small number.
    public var allowsNegativeValues: Bool { self == .fraction }
}

/// How a value was obtained. Recorded per observation, because a comparison
/// between two numbers measured different ways is not a comparison.
public enum MeasurementMethod: String, Codable, Sendable, CaseIterable {
    /// `clock_gettime(CLOCK_MONOTONIC)` around the spawn and the reap.
    case monotonicClock = "monotonic_clock"
    /// The `rusage` the kernel filled in when `wait4` reaped the child.
    case wait4Rusage = "wait4_rusage"
    /// The size of the captured stream on disk.
    case streamCapture = "stream_capture"
    /// Reported by a tool APEX did not run, and imported.
    case externalTool = "external_tool"
    /// Computed from two events in an interaction trace. APEX took no
    /// measurement: it read somebody else's clock and subtracted.
    case traceDerived = "trace_derived"
}

/// Whose resources a value describes. These are different measurements and are
/// never interchangeable: a host CLI process's startup is not an application
/// launch, and a JVM heap figure is not a process's resident set.
public enum MeasurementScope: String, Codable, Sendable, CaseIterable {
    /// The `apex` process itself.
    case apexProcess = "apex_process"
    /// The single process APEX spawned, excluding anything it spawned.
    case targetProcess = "target_process"
    /// The spawned process together with the descendants it waited for.
    case targetProcessTree = "target_process_tree"
    /// The peak over the process tree rather than a sum across it.
    case targetProcessTreePeak = "target_process_tree_peak"
    case container
    case hostSystem = "host_system"
    /// An application on an Apple or Android device. APEX measures none of these.
    case mobileApplication = "mobile_application"
    case deviceWide = "device_wide"
    /// An interval inside one recorded interaction scenario. Whose resources it
    /// describes is whatever the trace's producer instrumented, which is not a
    /// process, a device or a frame.
    case interactionTrace = "interaction_trace"
}

/// Where a number came from, and whether there is a number at all.
///
/// An unavailable metric is never stored as zero: the value is `nil` and this
/// field says why. Rounding any of the lower six up to a measurement is the
/// failure this enum exists to prevent.
public enum MeasurementProvenance: String, Codable, Sendable, CaseIterable {
    /// Read directly from the operating system or the clock.
    case observed
    /// Computed from observed values, such as a sum of two rusage fields.
    case derived
    /// Reported by an external tool and imported; APEX did not run it.
    case imported
    /// Modelled rather than measured.
    case estimated
    /// This environment cannot produce the metric at all.
    case unsupported
    /// Supported in principle, but not obtainable for this iteration.
    case unavailable
    /// A value arrived and was rejected: non-finite, or negative in a unit
    /// where that is impossible.
    case invalid
    /// The iteration did not run, so nothing was measured.
    case notExecuted = "not_executed"

    /// True only where a number is present and means what the metric says.
    public var carriesValue: Bool {
        switch self {
        case .observed, .derived, .imported, .estimated: return true
        case .unsupported, .unavailable, .invalid, .notExecuted: return false
        }
    }

    /// Samples admitted to a statistical summary. `estimated` is excluded:
    /// mixing modelled and measured numbers into one median hides which is which.
    public var isStatisticalSample: Bool {
        switch self {
        case .observed, .derived, .imported: return true
        case .estimated, .unsupported, .unavailable, .invalid, .notExecuted: return false
        }
    }
}

/// Which direction is better. `neither` is the honest answer for a counter such
/// as context switches, where a change is a signal rather than a verdict.
public enum MetricPreference: String, Codable, Sendable {
    case lowerIsBetter = "lower_is_better"
    case higherIsBetter = "higher_is_better"
    case neither
}

/// A metric's contract: its unit, how it is measured, whose resources it
/// describes, and what a reader must not conclude from it.
public struct MetricDescriptor: Codable, Sendable, Equatable, Hashable {
    public var id: String
    public var title: String
    public var unit: MeasurementUnit
    public var method: MeasurementMethod
    public var scope: MeasurementScope
    public var preference: MetricPreference
    /// Operating systems where this metric can be produced, as `uname` spells
    /// them. Empty means every environment APEX runs in.
    public var supportedOperatingSystems: [String]
    public var limitations: [String]

    public init(
        id: String,
        title: String,
        unit: MeasurementUnit,
        method: MeasurementMethod,
        scope: MeasurementScope,
        preference: MetricPreference,
        supportedOperatingSystems: [String] = [],
        limitations: [String] = []
    ) {
        self.id = id
        self.title = title
        self.unit = unit
        self.method = method
        self.scope = scope
        self.preference = preference
        self.supportedOperatingSystems = supportedOperatingSystems
        self.limitations = limitations
    }

    public func isSupported(onOperatingSystem os: String) -> Bool {
        supportedOperatingSystems.isEmpty || supportedOperatingSystems.contains(os)
    }
}

/// Every metric APEX can produce from a host process, and nothing else.
///
/// There is no aggregate "memory" or "cpu" metric. Resident set size, Apple's
/// physical footprint and a JVM heap figure measure different things, and a
/// descriptor that let them share an id would make two incomparable numbers
/// look like one series.
public enum MetricCatalogue {
    public static let elapsedWallClock = MetricDescriptor(
        id: "time.elapsed.wall",
        title: "Elapsed wall-clock time",
        unit: .seconds,
        method: .monotonicClock,
        scope: .targetProcess,
        preference: .lowerIsBetter,
        limitations: [
            "Wall-clock time is not CPU time: it includes every wait for I/O, for the scheduler and for other work on this machine.",
            "It is measured from immediately before the spawn to immediately after the reap, so it includes process creation and exit.",
        ]
    )

    public static let userCPUTime = MetricDescriptor(
        id: "cpu.user.target",
        title: "User CPU time",
        unit: .seconds,
        method: .wait4Rusage,
        scope: .targetProcessTree,
        preference: .lowerIsBetter,
        supportedOperatingSystems: ["Linux"],
        limitations: [
            "This is ru_utime from the rusage wait4 filled in, which covers the spawned process and the descendants it itself waited for.",
            "A descendant the spawned process did not reap is not counted here.",
        ]
    )

    public static let systemCPUTime = MetricDescriptor(
        id: "cpu.system.target",
        title: "System CPU time",
        unit: .seconds,
        method: .wait4Rusage,
        scope: .targetProcessTree,
        preference: .lowerIsBetter,
        supportedOperatingSystems: ["Linux"],
        limitations: [
            "This is ru_stime from the rusage wait4 filled in, with the same tree boundary as cpu.user.target.",
        ]
    )

    public static let totalCPUTime = MetricDescriptor(
        id: "cpu.total.target",
        title: "Total CPU time",
        unit: .seconds,
        method: .wait4Rusage,
        scope: .targetProcessTree,
        preference: .lowerIsBetter,
        supportedOperatingSystems: ["Linux"],
        limitations: [
            "Derived as ru_utime + ru_stime. It is not wall-clock time, and on more than one core it can exceed it.",
        ]
    )

    public static let maximumResidentSetSize = MetricDescriptor(
        id: "memory.maxrss.target",
        title: "Maximum resident set size",
        unit: .bytes,
        method: .wait4Rusage,
        scope: .targetProcessTreePeak,
        preference: .lowerIsBetter,
        supportedOperatingSystems: ["Linux"],
        limitations: [
            "ru_maxrss is a high-water mark, not an average, and on Linux it is reported in kilobytes; APEX multiplies by 1024 and records that conversion here.",
            "Across a process tree it is the largest single process's peak, not the sum of the tree's peaks, so it is not a total memory figure.",
            "Resident set size counts pages in physical memory. It is not Apple's physical footprint, not a JVM heap size and not an Android application's memory.",
        ]
    )

    public static let minorPageFaults = MetricDescriptor(
        id: "faults.minor.target",
        title: "Minor page faults",
        unit: .count,
        method: .wait4Rusage,
        scope: .targetProcessTree,
        preference: .neither,
        supportedOperatingSystems: ["Linux"],
        limitations: ["ru_minflt counts faults served without disk I/O; a change is a signal to investigate, not a defect."]
    )

    public static let majorPageFaults = MetricDescriptor(
        id: "faults.major.target",
        title: "Major page faults",
        unit: .count,
        method: .wait4Rusage,
        scope: .targetProcessTree,
        preference: .lowerIsBetter,
        supportedOperatingSystems: ["Linux"],
        limitations: ["ru_majflt counts faults that required I/O. It depends heavily on what the page cache already held."]
    )

    public static let voluntaryContextSwitches = MetricDescriptor(
        id: "ctxsw.voluntary.target",
        title: "Voluntary context switches",
        unit: .count,
        method: .wait4Rusage,
        scope: .targetProcessTree,
        preference: .neither,
        supportedOperatingSystems: ["Linux"],
        limitations: ["ru_nvcsw counts yields, usually waiting for I/O or a lock. Interpreting it needs the workload's own structure."]
    )

    public static let involuntaryContextSwitches = MetricDescriptor(
        id: "ctxsw.involuntary.target",
        title: "Involuntary context switches",
        unit: .count,
        method: .wait4Rusage,
        scope: .targetProcessTree,
        preference: .neither,
        supportedOperatingSystems: ["Linux"],
        limitations: ["ru_nivcsw rises with competition for the CPU, so it reflects the state of the machine as much as the workload."]
    )

    public static let blockInputOperations = MetricDescriptor(
        id: "io.block.read.target",
        title: "Block input operations",
        unit: .blocks512,
        method: .wait4Rusage,
        scope: .targetProcessTree,
        preference: .neither,
        supportedOperatingSystems: ["Linux"],
        limitations: [
            "ru_inblock counts 512-byte block-device reads. A read served from the page cache is not counted, so zero does not mean no file was read.",
        ]
    )

    public static let blockOutputOperations = MetricDescriptor(
        id: "io.block.write.target",
        title: "Block output operations",
        unit: .blocks512,
        method: .wait4Rusage,
        scope: .targetProcessTree,
        preference: .neither,
        supportedOperatingSystems: ["Linux"],
        limitations: [
            "ru_oublock counts 512-byte block-device writes, which the kernel may account long after the write call returned.",
        ]
    )

    public static let standardOutputBytes = MetricDescriptor(
        id: "output.stdout.bytes",
        title: "Bytes written to standard output",
        unit: .bytes,
        method: .streamCapture,
        scope: .targetProcess,
        preference: .neither,
        limitations: ["Measured from the capture file's size, which is bounded by the suite's output limit."]
    )

    public static let all: [MetricDescriptor] = [
        elapsedWallClock,
        userCPUTime, systemCPUTime, totalCPUTime,
        maximumResidentSetSize,
        minorPageFaults, majorPageFaults,
        voluntaryContextSwitches, involuntaryContextSwitches,
        blockInputOperations, blockOutputOperations,
        standardOutputBytes,
    ]

    public static let identifiers: Set<String> = Set(all.map(\.id))

    /// Descriptors declared elsewhere, registered once at start-up.
    ///
    /// A budget and a benchmark definition both have to resolve a metric id to
    /// its unit before they can be validated, and `ApexPerformance` is below
    /// every module that could declare a new family of metrics. Registration
    /// keeps the lookup in one place without this module learning what an
    /// interaction, a frame or a device is: it holds descriptors, not meanings.
    ///
    /// Registering a descriptor whose id is already known is refused rather
    /// than ignored, because two different units behind one id is the defect
    /// this whole module is built to prevent.
    public static func register(_ descriptors: [MetricDescriptor]) throws {
        try MetricRegistry.shared.register(descriptors)
    }

    /// Every metric this binary can resolve: the host catalogue plus whatever
    /// has been registered.
    public static var every: [MetricDescriptor] {
        all + MetricRegistry.shared.descriptors
    }

    public static func descriptor(_ id: String) -> MetricDescriptor? {
        if let host = all.first(where: { $0.id == id }) { return host }
        return MetricRegistry.shared.descriptor(id)
    }

    /// The metrics every benchmark collects when its definition names none.
    ///
    /// The host catalogue only. A registered metric is never collected by the
    /// benchmark runner, which measures processes and cannot produce one.
    public static let defaultMetricIDs = all.map(\.id)
}

/// Holds descriptors other modules declare. Small, locked, and written once at
/// start-up before any command runs.
final class MetricRegistry: @unchecked Sendable {
    static let shared = MetricRegistry()

    private let lock = NSLock()
    private var storage: [String: MetricDescriptor] = [:]

    var descriptors: [MetricDescriptor] {
        lock.lock()
        defer { lock.unlock() }
        return storage.values.sorted { $0.id < $1.id }
    }

    func descriptor(_ id: String) -> MetricDescriptor? {
        lock.lock()
        defer { lock.unlock() }
        return storage[id]
    }

    func register(_ incoming: [MetricDescriptor]) throws {
        lock.lock()
        defer { lock.unlock() }
        for descriptor in incoming {
            if MetricCatalogue.identifiers.contains(descriptor.id) {
                throw ApexError.configurationInvalid(
                    reason: "metric '\(descriptor.id)' is already in the host catalogue and cannot be redeclared"
                )
            }
            if let existing = storage[descriptor.id], existing != descriptor {
                throw ApexError.configurationInvalid(
                    reason: "metric '\(descriptor.id)' is already registered with a different descriptor"
                )
            }
            storage[descriptor.id] = descriptor
        }
    }
}

/// One number, or the stated reason there is none.
public struct MetricObservation: Codable, Sendable, Equatable {
    public var metricID: String
    public var unit: MeasurementUnit
    public var method: MeasurementMethod
    public var scope: MeasurementScope
    public var provenance: MeasurementProvenance
    /// `nil` whenever `provenance` carries no value. Never zero as a stand-in.
    public var value: Double?
    public var detail: String?

    public init(
        metricID: String,
        unit: MeasurementUnit,
        method: MeasurementMethod,
        scope: MeasurementScope,
        provenance: MeasurementProvenance,
        value: Double? = nil,
        detail: String? = nil
    ) {
        self.metricID = metricID
        self.unit = unit
        self.method = method
        self.scope = scope
        self.provenance = provenance
        self.value = provenance.carriesValue ? value : nil
        self.detail = detail
    }

    /// An observed value, validated against its unit. A non-finite or
    /// impossibly negative number is stored as `invalid` with no value rather
    /// than written down.
    public init(descriptor: MetricDescriptor, value: Double, provenance: MeasurementProvenance = .observed) {
        let acceptable = value.isFinite && (descriptor.unit.allowsNegativeValues || value >= 0)
        self.init(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: acceptable ? provenance : .invalid,
            value: acceptable ? value : nil,
            detail: acceptable ? nil : "rejected: \(value) is not a usable \(descriptor.unit.rawValue) value"
        )
    }

    public static func absent(
        descriptor: MetricDescriptor,
        provenance: MeasurementProvenance,
        detail: String
    ) -> MetricObservation {
        MetricObservation(
            metricID: descriptor.id,
            unit: descriptor.unit,
            method: descriptor.method,
            scope: descriptor.scope,
            provenance: provenance,
            value: nil,
            detail: detail
        )
    }
}
