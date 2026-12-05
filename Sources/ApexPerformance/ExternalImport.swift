import ApexCore
import Foundation

/// Bounds on an imported document.
///
/// An imported report is untrusted input: it arrives from a CI artifact, a
/// device run or somebody's laptop. These are the limits that stop a malformed
/// or hostile file from exhausting memory, and they are stated rather than
/// hidden in a parser.
public struct ImportLimits: Sendable, Equatable {
    public var maximumFileBytes: Int
    public var maximumResults: Int
    public var maximumIterationsPerResult: Int
    public var maximumObservations: Int

    public init(
        maximumFileBytes: Int = 8 << 20,
        maximumResults: Int = 500,
        maximumIterationsPerResult: Int = 5_000,
        maximumObservations: Int = 200_000
    ) {
        self.maximumFileBytes = maximumFileBytes
        self.maximumResults = maximumResults
        self.maximumIterationsPerResult = maximumIterationsPerResult
        self.maximumObservations = maximumObservations
    }

    public static let `default` = ImportLimits()
}

/// Reads measurements APEX did not take.
///
/// The exchange format is the APEX benchmark-run schema itself: one format to
/// document, one decoder to keep correct, and an imported document is readable
/// by `apex benchmark inspect` without a second renderer.
///
/// What import does *not* do:
///
/// - It never executes anything. A document may contain a `command`; that
///   field is evidence of what somebody else ran, not an instruction.
/// - It never makes a network call, so an artifact reference is recorded as
///   text and not resolved.
/// - It never changes a measured value. Provenance is the one field it
///   rewrites: every observation becomes `imported`, and the original
///   provenance is recorded in the result's limitations, because a number APEX
///   did not take is not an observation APEX made.
public enum ExternalMeasurementImport {
    public struct Result: Sendable {
        public var run: BenchmarkRun
        public var notes: [String]
    }

    public static func load(
        fileURL: URL,
        tool: String?,
        projectName: String,
        portableArtifactPath: String,
        limits: ImportLimits = .default,
        now: Date = Date()
    ) throws -> Result {
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let byteCount = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        guard byteCount <= limits.maximumFileBytes else {
            throw ApexError.invalidArgument(
                "\(portableArtifactPath) is \(byteCount) bytes, above the \(limits.maximumFileBytes)-byte import limit"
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
            tool: tool,
            projectName: projectName,
            portableArtifactPath: portableArtifactPath,
            limits: limits,
            now: now
        )
    }

    public static func decode(
        data: Data,
        tool: String?,
        projectName: String,
        portableArtifactPath: String,
        limits: ImportLimits = .default,
        now: Date = Date()
    ) throws -> Result {
        guard data.count <= limits.maximumFileBytes else {
            throw ApexError.invalidArgument("the document is above the \(limits.maximumFileBytes)-byte import limit")
        }
        var incoming: BenchmarkRun
        do {
            incoming = try BenchmarkRun.decode(from: data)
        } catch let error as ApexError {
            throw error
        } catch {
            throw ApexError.configurationInvalid(reason: "the document is not a valid APEX performance exchange record: \(error)")
        }

        guard incoming.results.count <= limits.maximumResults else {
            throw ApexError.invalidArgument(
                "the document declares \(incoming.results.count) results, above the limit of \(limits.maximumResults)"
            )
        }
        var observationCount = 0
        for result in incoming.results {
            guard result.iterations.count <= limits.maximumIterationsPerResult else {
                throw ApexError.invalidArgument(
                    "benchmark '\(result.benchmarkID)' declares \(result.iterations.count) iterations, above the limit of \(limits.maximumIterationsPerResult)"
                )
            }
            for iteration in result.iterations {
                observationCount += iteration.observations.count
                guard observationCount <= limits.maximumObservations else {
                    throw ApexError.invalidArgument(
                        "the document declares more than \(limits.maximumObservations) observations"
                    )
                }
                for observation in iteration.observations {
                    if let value = observation.value, !value.isFinite {
                        throw ApexError.invalidArgument(
                            "benchmark '\(result.benchmarkID)' iteration \(iteration.index) carries a non-finite value for '\(observation.metricID)'"
                        )
                    }
                }
            }
        }

        var notes: [String] = []
        let toolName = tool ?? incoming.externalTool?.name
        guard let toolName, !toolName.isEmpty else {
            throw ApexError.invalidArgument(
                "an imported document must name the tool that produced it; pass --tool, or set externalTool.name in the document"
            )
        }
        if incoming.source == .executedByApex {
            notes.append(
                "The document claimed source 'executed_by_apex'. It was imported, so the stored source is 'imported_external': APEX did not run these measurements."
            )
        }

        var rewrittenResults: [BenchmarkResult] = []
        var rewrittenProvenanceCounts: [String: Int] = [:]
        for var result in incoming.results {
            result.iterations = result.iterations.map { iteration in
                var copy = iteration
                copy.observations = iteration.observations.map { observation in
                    guard observation.provenance != .imported, observation.provenance.carriesValue else { return observation }
                    rewrittenProvenanceCounts[observation.provenance.rawValue, default: 0] += 1
                    var rewritten = observation
                    rewritten.provenance = .imported
                    return rewritten
                }
                return copy
            }
            // Recomputed from the document's own iterations, so a summary
            // somebody edited by hand does not survive the import.
            result.statistics = result.recomputedStatistics()
            result.limitations.append(
                "These measurements were imported from \(toolName) and were not executed or independently authenticated by APEX."
            )
            rewrittenResults.append(result)
        }
        for (provenance, count) in rewrittenProvenanceCounts.sorted(by: { $0.key < $1.key }) {
            notes.append("\(count) observation(s) declared provenance '\(provenance)' and are recorded as 'imported'; the values themselves were not altered.")
        }

        let digest = FindingFingerprint.hash(String(decoding: data, as: UTF8.self))
        var identity = incoming.externalTool ?? ExternalToolIdentity(name: toolName)
        identity.name = toolName
        identity.artifactPath = portableArtifactPath
        identity.artifactByteCount = data.count
        identity.artifactDigestFNV1a = digest
        identity.notes += [
            "The digest is FNV-1a 64-bit over the document's bytes. It detects an accidental change, not a deliberate one.",
        ]

        incoming.source = .importedExternal
        incoming.externalTool = identity
        incoming.results = rewrittenResults
        incoming.projectName = projectName
        incoming.generatedAt = now
        incoming.limitations += [
            "Imported evidence. APEX executed none of these measurements and cannot vouch for the environment they were taken in.",
        ] + notes

        return Result(run: incoming, notes: notes)
    }
}
