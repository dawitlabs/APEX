import ApexCore
import ApexPerformance
import ApexExperience
import Foundation

/// `apex reliability` — the reliability vocabulary, and a reliability-only
/// reading of an interaction trace.
///
/// No new engine. `validate` runs the same ``LifecycleVerifier`` as
/// `apex experience validate` and reports only the reliability invariants and
/// metrics, because during an incident the twenty-six other invariants are
/// noise. `inspect` prints what a contract can declare, which is the thing
/// nobody can guess from a schema.
extension Commands {
    private static let reliabilityInvariantIDs = Set(InvariantCatalogue.reliability.map(\.id))

    private static let reliabilityMetricIDs: Set<String> = [
        ExperienceMetricCatalogue.operationAttemptCount.id,
        ExperienceMetricCatalogue.operationRetryCount.id,
        ExperienceMetricCatalogue.operationTimeoutCount.id,
        ExperienceMetricCatalogue.operationSuccessRatio.id,
        ExperienceMetricCatalogue.operationCancellationRatio.id,
        ExperienceMetricCatalogue.persistenceDurabilityRatio.id,
        ExperienceMetricCatalogue.recoveryLatency.id,
    ]

    func reliabilityInspect(path: String, options: ExperienceOptions) throws -> ApexExitCode {
        if json {
            terminal.writeData(try ApexJSON.string(InvariantCatalogue.reliability))
            return .success
        }

        terminal.write("APEX \(Apex.version) — reliability vocabulary")
        terminal.write("")
        terminal.write("Invariants (\(InvariantCatalogue.reliability.count)), every one opt-in")
        terminal.write("")
        for descriptor in InvariantCatalogue.reliability {
            terminal.write("  \(descriptor.id)  [\(descriptor.defaultSeverity.rawValue)]")
            terminal.write("    \(descriptor.title)")
            terminal.write("    needs: \(descriptor.requires)")
            for limitation in descriptor.limitations {
                terminal.write("    - \(limitation)")
            }
        }

        terminal.write("")
        terminal.write("Metrics (\(Self.reliabilityMetricIDs.count))")
        terminal.write("")
        for descriptor in ExperienceMetricCatalogue.all
            where Self.reliabilityMetricIDs.contains(descriptor.id) {
            terminal.write("  \(descriptor.id)")
            terminal.write("    \(descriptor.title)")
            terminal.write("    unit \(descriptor.unit.rawValue) · method \(descriptor.method.rawValue) · \(descriptor.preference.rawValue)")
        }

        terminal.write("")
        terminal.write("Event kinds")
        terminal.write("")
        for kind in InteractionEventKind.allCases where kind.category == .reliability {
            terminal.write("  \(kind.rawValue)")
        }

        terminal.write("")
        terminal.write("Failure categories")
        terminal.write("")
        for category in FailureCategory.allCases {
            let advisory = category.changesWithoutIntervention
                ? "could answer differently on its own"
                : "needs something else to change first"
            terminal.write("  \(category.rawValue)  — \(advisory)")
        }

        terminal.write("")
        terminal.note("APEX ships no retry count, no backoff curve, no deadline and no availability objective. Every field is unset until the project declares it, and an invariant nothing declares is never evaluated — which is not a pass.")
        terminal.note("A persistence.committed event is the producer saying it believes a write is durable. APEX reads no filesystem journal and runs on no device, so nothing here establishes durability under power loss.")
        return .success
    }

    func reliabilityValidate(path: String, options: ExperienceOptions) throws -> ApexExitCode {
        let loaded = try loadTrace(path: path, options: options)
        let verification = LifecycleVerifier.verify(
            trace: loaded.trace,
            suite: loaded.suite,
            effectiveProvenance: loaded.effectiveProvenance,
            projectName: loaded.projectName
        )

        var evaluated = 0
        var reliabilityViolations: [ExperienceViolation] = []
        var reliabilityInconclusive: [ExperienceInconclusive] = []
        for scenario in verification.scenarios {
            evaluated += scenario.evaluatedInvariants.filter(Self.reliabilityInvariantIDs.contains).count
            reliabilityViolations += scenario.violations.filter {
                Self.reliabilityInvariantIDs.contains($0.invariantID)
            }
            reliabilityInconclusive += scenario.inconclusive.filter {
                Self.reliabilityInvariantIDs.contains($0.invariantID)
            }
        }

        if json {
            terminal.writeData(try ApexJSON.string(ReliabilityReading(
                apexVersion: Apex.version,
                traceID: verification.traceID,
                effectiveProvenance: loaded.effectiveProvenance,
                evaluatedInvariantCount: evaluated,
                violations: reliabilityViolations,
                inconclusive: reliabilityInconclusive,
                measurements: verification.scenarios.flatMap { scenario in
                    scenario.measurements.filter { Self.reliabilityMetricIDs.contains($0.metricID) }
                }
            )))
            return reliabilityViolations.isEmpty ? .success : .verificationFailed
        }

        terminal.write("APEX \(Apex.version) — reliability reading of \(verification.traceID)")
        terminal.write("Provenance: \(loaded.effectiveProvenance.rawValue)")
        terminal.write("Evaluated:  \(evaluated) reliability invariant(s) across \(verification.scenarios.count) scenario(s)")
        terminal.write("")

        if evaluated == 0 {
            terminal.note("No contract in this suite declares a retry policy, a deadline policy or a record contract, so no reliability invariant was evaluated. That is not a pass: nothing was asked.")
        }

        for violation in ExperienceViolation.ordered(reliabilityViolations) {
            terminal.write("  \(violation.severity.rawValue.uppercased())  \(violation.invariantID)")
            terminal.write("    \(violation.subject): \(violation.detail)")
        }
        for entry in reliabilityInconclusive {
            terminal.write("  INCONCLUSIVE  \(entry.invariantID)")
            terminal.write("    \(entry.subject ?? "-"): \(entry.reason)")
        }

        terminal.write("")
        for scenario in verification.scenarios {
            let reliabilityMetrics = scenario.measurements.filter {
                Self.reliabilityMetricIDs.contains($0.metricID)
            }
            guard !reliabilityMetrics.isEmpty else { continue }
            // Named, because two scenarios' metrics printed one after the
            // other with no heading read as one scenario measured twice.
            terminal.write("  \(scenario.scenarioID)")
            for measurement in reliabilityMetrics {
                let value = measurement.value.map { "\($0)" } ?? "unavailable"
                terminal.write("    \(measurement.metricID)  \(value)")
                if let detail = measurement.detail { terminal.write("      \(detail)") }
            }
        }

        terminal.write("")
        terminal.note("Every number here is trace_derived from an interaction trace. None is a host-process, device, frame or durability measurement.")
        return reliabilityViolations.isEmpty ? .success : .verificationFailed
    }
}

/// The JSON shape of a reliability reading.
///
/// Its own type rather than a filtered `TraceVerification`, so that a reader
/// cannot mistake it for the whole verification: the twenty-six non-reliability
/// invariants were evaluated and are not reported here.
struct ReliabilityReading: Codable, Sendable {
    var apexVersion: String
    var traceID: String
    var effectiveProvenance: TraceProvenance
    var evaluatedInvariantCount: Int
    var violations: [ExperienceViolation]
    var inconclusive: [ExperienceInconclusive]
    var measurements: [MetricObservation]
    /// Read by a human or a pipeline, which is why it is in the document
    /// rather than only on the terminal.
    var scope = "Reliability invariants and metrics only. Other invariants in the same suite were evaluated and are not reported in this document; run 'apex experience validate' for all of them."
}
