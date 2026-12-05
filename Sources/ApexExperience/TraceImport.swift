import ApexCore
import Foundation

/// Reads an interaction trace APEX did not produce.
///
/// What import does **not** do:
///
/// - It never executes anything. A trace is data: an event's `note`, a
///   producer's name and a failure reason are text that gets printed, never a
///   command, a path APEX opens or a template APEX expands.
/// - It never makes a network call, so a producer's artifact reference is
///   recorded as text and not resolved.
/// - It never repairs the document. An out-of-order event, a duplicate id and
///   an unterminated interval are reported; none of them is sorted, dropped or
///   closed, because a repaired trace reads as a clean recording.
/// - It never upgrades the producer's claim. A document declaring `recorded`
///   is recorded as declaring it; the effective provenance is `imported`,
///   because APEX read a file rather than instrumenting an application.
public enum TraceImport {
    public struct Result: Sendable {
        public var trace: InteractionTrace
        /// The provenance APEX will reason with, as distinct from the claim.
        public var effectiveProvenance: TraceProvenance
        public var notes: [String]
    }

    public static func load(
        fileURL: URL,
        limits: TraceLimits = .default,
        portableArtifactPath: String,
        producerOverride: String? = nil
    ) throws -> Result {
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let byteCount = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        guard byteCount <= limits.maximumFileBytes else {
            throw ApexError.invalidArgument(
                "\(portableArtifactPath) is \(byteCount) bytes, above the \(limits.maximumFileBytes)-byte trace import limit"
            )
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw ApexError.unreadable(path: fileURL.path, reason: error.localizedDescription)
        }
        return try decode(
            data: data,
            limits: limits,
            portableArtifactPath: portableArtifactPath,
            producerOverride: producerOverride
        )
    }

    public static func decode(
        data: Data,
        limits: TraceLimits = .default,
        portableArtifactPath: String,
        producerOverride: String? = nil
    ) throws -> Result {
        guard data.count <= limits.maximumFileBytes else {
            throw ApexError.invalidArgument(
                "the document is \(data.count) bytes, above the \(limits.maximumFileBytes)-byte trace import limit"
            )
        }
        var trace = try InteractionTrace.decode(from: data)

        guard trace.scenarios.count <= limits.maximumScenarios else {
            throw ApexError.invalidArgument(
                "the trace declares \(trace.scenarios.count) scenarios, above the limit of \(limits.maximumScenarios)"
            )
        }
        var total = 0
        for scenario in trace.scenarios {
            guard scenario.events.count <= limits.maximumEventsPerScenario else {
                throw ApexError.invalidArgument(
                    "scenario '\(scenario.scenarioID)' declares \(scenario.events.count) events, above the per-scenario limit of \(limits.maximumEventsPerScenario)"
                )
            }
            guard scenario.clocks.count <= limits.maximumClocksPerScenario else {
                throw ApexError.invalidArgument(
                    "scenario '\(scenario.scenarioID)' declares \(scenario.clocks.count) clocks, above the limit of \(limits.maximumClocksPerScenario)"
                )
            }
            total += scenario.events.count
            guard total <= limits.maximumTotalEvents else {
                throw ApexError.invalidArgument(
                    "the trace declares more than \(limits.maximumTotalEvents) events in total"
                )
            }
        }
        guard !trace.scenarios.isEmpty else {
            throw ApexError.invalidArgument("the trace declares no scenario, so there is nothing to verify")
        }

        var notes: [String] = []
        let digest = FindingFingerprint.hash(String(decoding: data, as: UTF8.self))
        var producer = trace.producer
        if let producerOverride, !producerOverride.isEmpty {
            if producer.name != producerOverride {
                notes.append("the document names producer '\(producer.name)'; --producer overrode it with '\(producerOverride)'")
            }
            producer.name = producerOverride
        }
        guard !producer.name.isEmpty else {
            throw ApexError.invalidArgument(
                "an imported trace must name the tool that produced it; pass --producer, or set producer.name in the document"
            )
        }
        producer.artifactPath = portableArtifactPath
        producer.artifactByteCount = data.count
        producer.artifactDigestFNV1a = digest
        producer.notes.append(
            "The digest is FNV-1a 64-bit over the document's bytes. It detects an accidental change, not a deliberate one."
        )
        trace.producer = producer

        let effective = TraceProvenance.imported
        if trace.declaredProvenance != effective {
            notes.append(
                "the document declares provenance '\(trace.declaredProvenance.rawValue)'. APEX read it from a file, so it reasons with 'imported' and keeps the claim as declaredProvenance"
            )
        }
        // The verification states both the import boundary and the provenance
        // substitution in its own limitations, so repeating them in the trace's
        // would print each of them twice.
        return Result(trace: trace, effectiveProvenance: effective, notes: notes)
    }
}
