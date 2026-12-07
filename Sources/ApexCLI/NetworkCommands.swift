import ApexCore
import ApexExperience
import ApexPerformance
import Foundation

/// `apex network` — the networking vocabulary, a network-only reading of an
/// interaction trace, and the deterministic fault simulator.
///
/// No new engine and no new document. `validate` runs the same
/// ``LifecycleVerifier`` as `apex experience validate` and reports only the
/// network invariants and metrics, because while a sync is failing the other
/// thirty-nine invariants are noise — the same reason `apex reliability`
/// exists. `inspect` prints what a contract can declare, which is the thing
/// nobody can guess from a schema. `simulate` produces the events a named
/// defect makes, from a virtual clock and a seed, and judges them against
/// APEX's own contract.
extension Commands {
    private static let networkInvariantIDs = Set(InvariantCatalogue.network.map(\.id))

    private static let networkMetricIDs: Set<String> = [
        ExperienceMetricCatalogue.networkRequestCount.id,
        ExperienceMetricCatalogue.networkRequestLatencyMedian.id,
        ExperienceMetricCatalogue.networkRequestLatencyP95.id,
        ExperienceMetricCatalogue.networkAmplificationRatio.id,
        ExperienceMetricCatalogue.networkCacheHitRatio.id,
        ExperienceMetricCatalogue.networkStaleServeCount.id,
        ExperienceMetricCatalogue.networkReconnectCount.id,
        ExperienceMetricCatalogue.networkQueueDropCount.id,
        ExperienceMetricCatalogue.networkResponseBytes.id,
        ExperienceMetricCatalogue.networkBandwidthEstimate.id,
    ]

    func networkInspect(path: String, options: ExperienceOptions) throws -> ApexExitCode {
        if json {
            terminal.writeData(try ApexJSON.string(InvariantCatalogue.network))
            return .success
        }

        terminal.write("APEX \(Apex.version) — networking vocabulary")
        terminal.write("")
        terminal.write("Invariants (\(InvariantCatalogue.network.count)), every one opt-in")
        terminal.write("")
        for descriptor in InvariantCatalogue.network {
            terminal.write("  \(descriptor.id)  [\(descriptor.defaultSeverity.rawValue)]")
            terminal.write("    \(descriptor.title)")
            terminal.write("    needs: \(descriptor.requires)")
            for limitation in descriptor.limitations {
                terminal.write("    - \(limitation)")
            }
        }

        terminal.write("")
        terminal.write("Metrics (\(Self.networkMetricIDs.count))")
        terminal.write("")
        for descriptor in ExperienceMetricCatalogue.all
            where Self.networkMetricIDs.contains(descriptor.id) {
            terminal.write("  \(descriptor.id)")
            terminal.write("    \(descriptor.title)")
            terminal.write("    unit \(descriptor.unit.rawValue) · method \(descriptor.method.rawValue) · \(descriptor.preference.rawValue)")
        }

        terminal.write("")
        terminal.write("Event kinds")
        terminal.write("")
        for kind in InteractionEventKind.allCases where kind.category == .network {
            terminal.write("  \(kind.rawValue)")
        }

        terminal.write("")
        terminal.write("Method safety")
        terminal.write("")
        for method in HTTPMethod.allCases {
            terminal.write("  \(method.rawValue)  — \(method.safety.rawValue)")
        }

        terminal.write("")
        terminal.write("Simulated faults")
        terminal.write("")
        for fault in NetworkFault.allCases {
            terminal.write("  \(fault.rawValue)  — \(fault.summary)")
        }

        terminal.write("")
        terminal.note("APEX ships no networking number: no timeout, no retry ceiling, no backoff curve, no heartbeat interval, no redirect limit, no queue bound and no freshness lifetime. Every field is unset until the project declares it, and an invariant nothing declares is never evaluated — which is not a pass.")
        terminal.note("APEX opens no socket, resolves no name and sends no request. Every verdict here is about events an application recorded about its own traffic, so none of it establishes what a server received, stored or returned.")
        terminal.note("The static counterpart already ships and is not duplicated here: apple.ats-arbitrary-loads, android.cleartext-traffic, android.network-security-cleartext and supply.credential-in-url read the configuration. These invariants read the requests that went out.")
        return .success
    }

    func networkValidate(path: String, options: ExperienceOptions) throws -> ApexExitCode {
        let loaded = try loadTrace(path: path, options: options)
        let verification = LifecycleVerifier.verify(
            trace: loaded.trace,
            suite: loaded.suite,
            effectiveProvenance: loaded.effectiveProvenance,
            projectName: loaded.projectName
        )
        let reading = Self.networkReading(
            verification: verification,
            provenance: loaded.effectiveProvenance
        )
        return try emit(reading, scenarioCount: verification.scenarios.count)
    }

    func networkSimulate(path: String, options: ExperienceOptions) throws -> ApexExitCode {
        let fault = try NetworkFault.parse(options.fault ?? NetworkFault.clean.rawValue)
        let seed = options.seed ?? 1
        let trace = NetworkSimulator.make(
            fault: fault,
            seed: seed,
            // A fixed instant, so the same fault and seed produce the same
            // bytes. A generated fixture that changes every run cannot be
            // committed and cannot be a reproducibility gate.
            generatedAt: Date(timeIntervalSince1970: 0)
        )

        if let output = options.output {
            let url = URL(fileURLWithPath: output)
            try trace.encoded().write(to: url, options: .atomic)
            if !json { terminal.write("Wrote \(url.path)") }
        }

        let verification = LifecycleVerifier.verify(
            trace: trace,
            suite: NetworkSimulator.suite,
            effectiveProvenance: trace.declaredProvenance,
            projectName: "apex network simulate"
        )
        var reading = Self.networkReading(verification: verification, provenance: trace.declaredProvenance)
        reading.simulatedFault = fault.rawValue
        reading.simulatedSeed = seed
        reading.expectedInvariantID = fault.targetInvariantID
        reading.scope = Self.simulationScope

        if !json {
            terminal.write("Fault:    \(fault.rawValue) — \(fault.summary)")
            terminal.write("Seed:     \(seed)")
            terminal.write("Events:   \(trace.totalEventCount)")
            if let expected = fault.targetInvariantID {
                let fired = reading.violations.contains { $0.invariantID == expected }
                terminal.write("Expected: \(expected)  \(fired ? "fired" : "DID NOT FIRE")")
            } else {
                terminal.write("Expected: no violation (this is the negative control)")
            }
            terminal.write("")
        }
        return try emit(reading, scenarioCount: verification.scenarios.count, isSimulation: true, fault: fault)
    }

    // MARK: rendering

    private static let simulationScope =
        "A simulated reading. These events were generated by APEX from a virtual clock and a seed, judged against APEX's own contract rather than any project's. It establishes that these invariants fire on these events, and nothing about any application, server or network."

    private static func networkReading(
        verification: TraceVerification,
        provenance: TraceProvenance
    ) -> NetworkReading {
        var evaluated = 0
        var violations: [ExperienceViolation] = []
        var inconclusive: [ExperienceInconclusive] = []
        var measurements: [MetricObservation] = []
        for scenario in verification.scenarios {
            evaluated += scenario.evaluatedInvariants.filter(networkInvariantIDs.contains).count
            violations += scenario.violations.filter { networkInvariantIDs.contains($0.invariantID) }
            inconclusive += scenario.inconclusive.filter { networkInvariantIDs.contains($0.invariantID) }
            measurements += scenario.measurements.filter { networkMetricIDs.contains($0.metricID) }
        }
        return NetworkReading(
            apexVersion: Apex.version,
            traceID: verification.traceID,
            effectiveProvenance: provenance,
            evaluatedInvariantCount: evaluated,
            violations: ExperienceViolation.ordered(violations),
            inconclusive: inconclusive,
            measurements: measurements
        )
    }

    private func emit(
        _ reading: NetworkReading,
        scenarioCount: Int,
        isSimulation: Bool = false,
        fault: NetworkFault? = nil
    ) throws -> ApexExitCode {
        if json {
            terminal.writeData(try ApexJSON.string(reading))
            return Self.exitCode(reading, isSimulation: isSimulation, fault: fault)
        }

        terminal.write("APEX \(Apex.version) — network reading of \(reading.traceID)")
        terminal.write("Provenance: \(reading.effectiveProvenance.rawValue)")
        terminal.write("Evaluated:  \(reading.evaluatedInvariantCount) network invariant(s) across \(scenarioCount) scenario(s)")
        terminal.write("")

        if reading.evaluatedInvariantCount == 0 {
            terminal.note("No contract in this suite declares a network policy, so no network invariant was evaluated. That is not a pass: nothing was asked.")
        }

        for violation in reading.violations {
            terminal.write("  \(violation.severity.rawValue.uppercased())  \(violation.invariantID)")
            terminal.write("    \(violation.subject): \(violation.detail)")
        }
        for entry in reading.inconclusive {
            terminal.write("  INCONCLUSIVE  \(entry.invariantID)")
            terminal.write("    \(entry.subject ?? "-"): \(entry.reason)")
        }

        if !reading.measurements.isEmpty {
            terminal.write("")
            for measurement in reading.measurements {
                let value = measurement.value.map { "\($0)" } ?? "unavailable"
                terminal.write("    \(measurement.metricID)  \(value)")
                if let detail = measurement.detail { terminal.write("      \(detail)") }
            }
        }

        terminal.write("")
        terminal.note("Every number here is trace_derived from events an application recorded about its own requests. None is a server-side latency, a throughput measurement or a service level.")
        if isSimulation {
            terminal.note("\(Self.simulationScope)")
        }
        return Self.exitCode(reading, isSimulation: isSimulation, fault: fault)
    }

    /// Exit 1 on a violation, as everywhere else — except for a simulation,
    /// where the fault's own violation is the expected result and its
    /// *absence* is the failure.
    ///
    /// Inverted deliberately rather than always exiting 0: a simulator whose
    /// scenarios have quietly stopped reproducing their defect reads as
    /// evidence, and a command that cannot report that is worse than none.
    private static func exitCode(
        _ reading: NetworkReading,
        isSimulation: Bool,
        fault: NetworkFault?
    ) -> ApexExitCode {
        guard isSimulation, let fault else {
            return reading.violations.isEmpty ? .success : .verificationFailed
        }
        guard let expected = fault.targetInvariantID else {
            return reading.violations.isEmpty ? .success : .verificationFailed
        }
        let fired = reading.violations.contains { $0.invariantID == expected }
        return fired ? .success : .verificationFailed
    }
}

/// The JSON shape of a network reading.
///
/// Its own type rather than a filtered `TraceVerification`, so that a reader
/// cannot mistake it for the whole verification: the invariants outside this
/// view were evaluated and are not reported here.
struct NetworkReading: Codable, Sendable {
    var apexVersion: String
    var traceID: String
    var effectiveProvenance: TraceProvenance
    var evaluatedInvariantCount: Int
    var violations: [ExperienceViolation]
    var inconclusive: [ExperienceInconclusive]
    var measurements: [MetricObservation]
    /// Present only for `apex network simulate`.
    var simulatedFault: String?
    var simulatedSeed: UInt64?
    /// The invariant the simulated fault was built to violate. A reading where
    /// this is set and the violation is absent is a defect in APEX.
    var expectedInvariantID: String?
    /// Read by a human or a pipeline, which is why it is in the document
    /// rather than only on the terminal.
    var scope = "Network invariants and metrics only. Other invariants in the same suite were evaluated and are not reported in this document; run 'apex experience validate' for all of them."
}
