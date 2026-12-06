import ApexCore
import ApexPerformance
import Foundation

/// The metrics an on-device inference measurement may carry.
///
/// Every one is `external_tool` / `mobile_application`: APEX runs no model and
/// measures nothing on a device, so each of these is a number somebody else
/// took, imported through `apex benchmark import`. `PerformanceComparator`
/// already refuses to compare across methods, which is what stops one of these
/// being set against a host-process figure.
///
/// There is deliberately no accuracy, precision, recall or F1 metric here.
/// Those need a labelled dataset and a task-specific evaluation method, APEX
/// has neither, and a quality number APEX invented would be the worst thing in
/// this module.
public enum IntelligenceMetricCatalogue {
    private static let importedLimitation =
        "Imported. APEX loaded no model, ran no inference and measured nothing: this is what the producer reported, on hardware APEX knows nothing about."
    private static let backendLimitation =
        "Nothing here establishes which compute unit executed the work. A duration is not evidence of GPU or neural-accelerator use, and APEX never infers one from the other."

    public static let modelLoadLatency = MetricDescriptor(
        id: "intelligence.model.load.latency",
        title: "Model load or interpreter creation",
        unit: .seconds,
        method: .externalTool,
        scope: .mobileApplication,
        preference: .lowerIsBetter,
        limitations: [
            importedLimitation,
            "Load is a one-off cost and is not comparable with an inference. Folding it into a first-inference figure hides both.",
        ]
    )

    public static let firstInferenceLatency = MetricDescriptor(
        id: "intelligence.inference.first.latency",
        title: "First inference after load",
        unit: .seconds,
        method: .externalTool,
        scope: .mobileApplication,
        preference: .lowerIsBetter,
        limitations: [
            importedLimitation,
            "The first inference includes lazy compilation and warm-up the later ones do not. It is a different quantity from warm latency, not a slow sample of it.",
            backendLimitation,
        ]
    )

    public static let warmInferenceLatency = MetricDescriptor(
        id: "intelligence.inference.warm.latency",
        title: "Warm inference",
        unit: .seconds,
        method: .externalTool,
        scope: .mobileApplication,
        preference: .lowerIsBetter,
        limitations: [importedLimitation, backendLimitation]
    )

    public static let inferenceThroughput = MetricDescriptor(
        id: "intelligence.inference.throughput",
        title: "Inferences per second",
        unit: .count,
        method: .externalTool,
        scope: .mobileApplication,
        preference: .higherIsBetter,
        limitations: [
            importedLimitation,
            "A rate over whatever batch and input the producer used. Two throughput figures from different inputs are not comparable.",
            backendLimitation,
        ]
    )

    public static let peakMemory = MetricDescriptor(
        id: "intelligence.inference.peak.memory",
        title: "Peak memory during inference",
        unit: .bytes,
        method: .externalTool,
        scope: .mobileApplication,
        preference: .lowerIsBetter,
        limitations: [
            importedLimitation,
            "Whatever the producer's tool counted as memory. It is not a resident set size, not Apple's physical footprint and not a JVM heap figure, and APEX cannot tell which of those it is.",
        ]
    )

    public static let modelStorageSize = MetricDescriptor(
        id: "intelligence.model.storage.size",
        title: "Model artifact size on device",
        unit: .bytes,
        method: .externalTool,
        scope: .mobileApplication,
        preference: .lowerIsBetter,
        limitations: [
            importedLimitation,
            "The size the producer reported on the device. A compiled artifact's on-device size differs from the file in the repository, which is why this is imported rather than read from disk.",
        ]
    )

    public static let initializationFailureCount = MetricDescriptor(
        id: "intelligence.initialization.failure.count",
        title: "Initialization failures",
        unit: .count,
        method: .externalTool,
        scope: .mobileApplication,
        preference: .lowerIsBetter,
        limitations: [
            importedLimitation,
            "A count the producer kept. Zero failures in one run is not evidence that initialization cannot fail.",
        ]
    )

    public static let fallbackActivationCount = MetricDescriptor(
        id: "intelligence.fallback.activation.count",
        title: "Fallback activations",
        unit: .count,
        method: .externalTool,
        scope: .mobileApplication,
        preference: .neither,
        limitations: [
            importedLimitation,
            "A fallback activating is often correct behaviour. A change here is a signal, never a verdict.",
        ]
    )

    public static let all: [MetricDescriptor] = [
        modelLoadLatency,
        firstInferenceLatency,
        warmInferenceLatency,
        inferenceThroughput,
        peakMemory,
        modelStorageSize,
        initializationFailureCount,
        fallbackActivationCount,
    ]

    public static func descriptor(_ id: String) -> MetricDescriptor? {
        all.first { $0.id == id }
    }
}
