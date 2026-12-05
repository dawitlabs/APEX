import ApexCore
import ApexPerformance
import Foundation

/// Turns a trace verification into the performance record the rest of APEX
/// already understands.
///
/// There is no second comparison engine, no second budget evaluator and no
/// second baseline store: a scenario becomes a `BenchmarkResult`, each run of
/// that scenario becomes a measured iteration, and `apex benchmark compare`,
/// `apex benchmark gate` and `apex benchmark accept` work on it unchanged.
///
/// The source is always `imported_external`. APEX derived these numbers, but it
/// derived them from somebody else's events, and `executed_by_apex` would claim
/// a measurement APEX did not take.
public enum ExperienceMeasurementExport {
    /// The workload version of the trace-derived pseudo-benchmark. Raised only
    /// when a metric definition changes in a way that makes new numbers
    /// incomparable with old ones, which is what stops a redefinition from
    /// looking like a regression.
    public static let workloadVersion = 1

    public static func run(
        verification: TraceVerification,
        environment: EnvironmentIdentity,
        projectName: String,
        projectRoot: String,
        runID: String,
        generatedAt: Date
    ) -> BenchmarkRun {
        var grouped: [String: [ScenarioVerification]] = [:]
        var order: [String] = []
        for scenario in verification.scenarios {
            if grouped[scenario.scenarioID] == nil { order.append(scenario.scenarioID) }
            grouped[scenario.scenarioID, default: []].append(scenario)
        }

        let results = order.sorted().map { scenarioID in
            result(
                scenarioID: scenarioID,
                instances: grouped[scenarioID] ?? [],
                verification: verification,
                generatedAt: generatedAt
            )
        }

        var limitations = [
            "These numbers were derived by APEX from an interaction trace it did not record. The source is imported_external for that reason: APEX executed no measurement.",
            "Every observation's method is trace_derived and its scope is interaction_trace. A trace-derived interval is not a host-process measurement, not a device measurement and not a frame measurement, and comparing one with any of those is not a comparison.",
            "One iteration is one run of the scenario as the trace recorded it. A statistic over them describes the runs in this trace and the conditions they were captured under, which APEX cannot see.",
        ]
        limitations += verification.limitations

        return BenchmarkRun(
            runID: runID,
            generatedAt: generatedAt,
            projectName: projectName,
            projectRoot: projectRoot,
            source: .importedExternal,
            externalTool: ExternalToolIdentity(
                name: verification.producer.name,
                version: verification.producer.version,
                artifactPath: verification.producer.artifactPath,
                artifactByteCount: verification.producer.artifactByteCount,
                artifactDigestFNV1a: verification.producer.artifactDigestFNV1a,
                notes: verification.producer.notes + [
                    "Declared trace provenance: \(verification.declaredProvenance.rawValue). APEX reasons with \(verification.effectiveProvenance.rawValue), because it read a document rather than recording events.",
                ]
            ),
            environment: environment,
            results: results,
            limitations: limitations
        )
    }

    private static func result(
        scenarioID: String,
        instances: [ScenarioVerification],
        verification: TraceVerification,
        generatedAt: Date
    ) -> BenchmarkResult {
        let contractID = instances.first?.contractID
        let definition = BenchmarkDefinition(
            id: scenarioID,
            description: instances.first?.title ?? scenarioID,
            executable: "<interaction trace>",
            arguments: ["scenario=\(scenarioID)", "contract=\(contractID ?? "none")"],
            workingDirectory: ".",
            requiredMetrics: [],
            optionalMetrics: [],
            workloadVersion: workloadVersion,
            inputIdentity: "trace-schema-\(verification.schemaVersion)/contract-\(contractID ?? "none")"
        )

        let iterations = instances.enumerated().map { index, instance in
            BenchmarkIteration(
                index: index + 1,
                role: .measured,
                outcome: instance.outcome.isAdverse ? .unexpectedExitStatus : .completed,
                startedAt: generatedAt,
                observations: instance.measurements,
                note: instance.summary
            )
        }

        var missingRequired: [String] = []
        for metric in instances.flatMap(\.missingRequiredMetrics) where !missingRequired.contains(metric) {
            missingRequired.append(metric)
        }
        var contractMetrics: [String] = []
        for metric in instances.flatMap(\.requiredMetrics) where !contractMetrics.contains(metric) {
            contractMetrics.append(metric)
        }

        let adverse = instances.filter { $0.outcome.isAdverse }.count
        let withheld = instances.filter { $0.outcome.withholdsAssurance }.count
        let outcome: BenchmarkOutcome
        if instances.isEmpty {
            outcome = .notExecuted
        } else if !missingRequired.isEmpty || adverse > 0 {
            outcome = .partiallyMeasured
        } else if withheld > 0 {
            outcome = .partiallyMeasured
        } else {
            outcome = .measured
        }

        var limitations = [
            "Derived from a trace, not executed. The workload is the scenario definition; the executable field names the trace because there is no process here.",
        ]
        if withheld > 0 {
            limitations.append(
                "\(withheld) of \(instances.count) run(s) of this scenario did not verify, so the statistics describe runs whose contract compliance is not established."
            )
        }
        if !missingRequired.isEmpty {
            limitations.append(
                "The contract requires \(missingRequired.joined(separator: ", ")), which the events did not yield. A budget on a missing metric cannot be satisfied."
            )
        }

        var result = BenchmarkResult(
            benchmarkID: scenarioID,
            description: definition.description,
            workload: WorkloadIdentity(definition: definition),
            outcome: outcome,
            summary: instances.isEmpty
                ? "no run of this scenario is present in the trace"
                : "\(instances.count) run(s) of '\(scenarioID)' derived from the trace; \(instances.count - withheld) verified",
            requestedWarmupIterations: 0,
            requestedMeasuredIterations: instances.count,
            completedWarmupIterations: 0,
            completedMeasuredIterations: instances.count - adverse,
            failedMeasuredIterations: adverse,
            iterations: iterations,
            requiredMetrics: contractMetrics,
            missingRequiredMetrics: missingRequired,
            limitations: limitations
        )
        result.statistics = result.recomputedStatistics()
        return result
    }
}
