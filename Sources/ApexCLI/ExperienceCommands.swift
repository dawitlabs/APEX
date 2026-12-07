import ApexBenchmark
import ApexCore
import ApexDiscovery
import ApexExperience
import ApexPerformance
import ApexReporting
import Foundation

extension Commands {
    struct ExperienceOptions {
        var format: ReportFormat
        var output: String?
        var filePath: String?
        var producer: String?
        var save: Bool
        var showMetrics: Bool
        var showInvariants: Bool
        var scenarios: Int?
        var events: Int?
        var seed: UInt64?
        var redact: Bool
        /// `apex network simulate --fault`. Defaulted so that every other
        /// construction of this type is unchanged.
        var fault: String? = nil
    }

    // MARK: contracts

    /// Prints what this project declares and what this binary can evaluate.
    /// Executes nothing and reads no trace.
    func experienceContracts(path: String, options: ExperienceOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)

        if options.showMetrics {
            if json {
                terminal.writeData(try ApexJSON.string(ExperienceMetricCatalogue.all))
                return .success
            }
            terminal.write("Experience metric catalogue (\(ExperienceMetricCatalogue.all.count))")
            terminal.write("  \(ExperienceMetricCatalogue.interaction.count) interaction and media, "
                + "\(ExperienceMetricCatalogue.reliability.count) reliability, "
                + "\(ExperienceMetricCatalogue.network.count) networking")
            terminal.write("")
            for descriptor in ExperienceMetricCatalogue.all {
                terminal.write("  \(descriptor.id)")
                terminal.write("    \(descriptor.title)")
                terminal.write("    unit \(descriptor.unit.rawValue) · method \(descriptor.method.rawValue) · scope \(descriptor.scope.rawValue) · \(descriptor.preference.rawValue)")
                for limitation in descriptor.limitations {
                    terminal.write("    - \(limitation)")
                }
            }
            terminal.write("")
            terminal.note("None of these is a host-process, device or frame measurement. Every one whose method is trace_derived is an interval between two events, or a ratio of two such intervals, in a trace APEX did not record; one, network.bandwidth.estimate, is external_tool — the producer's own figure, which APEX derived from nothing.")
            return .success
        }

        if options.showInvariants {
            if json {
                terminal.writeData(try ApexJSON.string(InvariantCatalogue.all))
                return .success
            }
            terminal.write("Lifecycle invariants (\(InvariantCatalogue.all.count))")
            terminal.write("")
            for descriptor in InvariantCatalogue.all {
                terminal.write("  \(descriptor.id)  [\(descriptor.defaultSeverity.rawValue)]")
                terminal.write("    \(descriptor.title)")
                terminal.write("    \(descriptor.description)")
                terminal.write("    needs: \(descriptor.requires)")
                for limitation in descriptor.limitations {
                    terminal.write("    - \(limitation)")
                }
            }
            terminal.write("")
            terminal.note("Every invariant is opt-in. One a contract does not declare is never evaluated, and a scenario with no contract is reported as such rather than as a pass.")
            return .success
        }

        guard let suite = try ExperienceSuite.load(projectRoot: location.root) else {
            terminal.failure("no experience suite at \(ExperienceSuite.defaultRelativePath)")
            terminal.writeError("Write one, then run 'apex experience contracts'. The format is documented in Documentation/experience/lifecycle-contracts.md.")
            terminal.writeError("Run 'apex experience contracts --invariants' to see what a contract can declare, and '--metrics' for the derived measurements.")
            return .usageError
        }
        if json {
            terminal.writeData(try ApexJSON.string(suite))
            return .success
        }

        terminal.write("Experience suite — \(ExperienceSuite.defaultRelativePath) (schema \(suite.schemaVersion))")
        terminal.write("  limits: \(suite.limits.maximumFileBytes) bytes, \(suite.limits.maximumScenarios) scenarios, \(suite.limits.maximumTotalEvents) events in total")
        terminal.write("")
        terminal.write("Traces (\(suite.traces.count))")
        for trace in suite.traces.sorted() {
            let url = location.root.appendingPathComponent(trace)
            let present = FileManager.default.fileExists(atPath: url.path)
            terminal.write("  \(trace)\(present ? "" : "  [not present]")")
        }
        terminal.write("")
        terminal.write("Contracts (\(suite.contracts.count))")
        for contract in suite.contracts {
            terminal.write("  \(contract.id)")
            terminal.write("    \(contract.description)")
            terminal.write("    scenarios: \(contract.scenarios.map(\.pattern).joined(separator: ", "))")
            for line in declarationLines(contract) {
                terminal.write("    \(line)")
            }
            if contract.declaresNoInvariant {
                terminal.write("    declares no invariant, so it could never fail")
            }
        }
        terminal.write("")
        terminal.write("Accessibility requirements (\(accessibilityCount(suite.accessibility)))")
        terminal.write("  text contrast:        \(suite.accessibility.textContrast.count)")
        terminal.write("  non-text contrast:    \(suite.accessibility.nonTextContrast.count)")
        terminal.write("  touch targets:        \(suite.accessibility.touchTargets.count)")
        terminal.write("  native workflows:     \(suite.accessibility.nativeVerification.count) (never executed by APEX)")
        terminal.write("")
        terminal.note("Listing a contract does not evaluate it. 'apex experience validate --file <trace>' does.")
        return .success
    }

    private func accessibilityCount(_ policy: AccessibilityPolicy) -> Int {
        policy.textContrast.count + policy.nonTextContrast.count
            + policy.touchTargets.count + policy.nativeVerification.count
    }

    private func declarationLines(_ contract: ScenarioContract) -> [String] {
        var lines: [String] = []
        if contract.requireInteractionTerminalEvent {
            lines.append("interactions: every start must commit or cancel")
        }
        for operation in contract.operations {
            var parts = ["ownership \(operation.ownership.rawValue)"]
            if operation.requireTerminalEvent { parts.append("terminal event required") }
            if operation.allowCompletionAfterCancellation { parts.append("late completion allowed") }
            if operation.allowDuplicateCompletion { parts.append("duplicate completion allowed") }
            lines.append("operations \(operation.operations.pattern): \(parts.joined(separator: ", "))")
        }
        for resource in contract.resources {
            var parts: [String] = []
            if resource.exclusive { parts.append("exclusive") }
            if resource.requireReleaseWithinScenario { parts.append("release required") }
            if let scope = resource.ownerScope { parts.append("scoped to \(scope.rawValue)") }
            lines.append("resources \(resource.resources.pattern): \(parts.isEmpty ? "no invariant" : parts.joined(separator: ", "))")
        }
        if contract.haptics.isConfigured {
            var parts: [String] = []
            if contract.haptics.forbidDuplicatePerInteraction { parts.append("no duplicate per interaction") }
            if contract.haptics.forbidAfterCancellation { parts.append("none after cancellation") }
            if contract.haptics.forbidAgainstUserPreference { parts.append("none against the user's preference") }
            lines.append("haptics: \(parts.joined(separator: ", "))")
        }
        if contract.motion.isConfigured {
            var parts: [String] = []
            if contract.motion.requireReducedMotionAlternative { parts.append("reduced-motion alternative required") }
            if contract.motion.requireTerminalEvent { parts.append("terminal animation event required") }
            lines.append("motion: \(parts.joined(separator: ", "))")
        }
        if contract.images.isConfigured {
            var parts: [String] = []
            if let pixels = contract.images.maximumDecodedPixels { parts.append("at most \(pixels) decoded pixels") }
            if let cost = contract.images.maximumAdmittedCacheCostBytes { parts.append("at most \(cost) bytes admitted") }
            if contract.images.forbidDecodeAboveRequestedSize { parts.append("no decode above the requested size") }
            lines.append("images: \(parts.joined(separator: ", "))")
        }
        if contract.playback.isConfigured {
            var parts: [String] = []
            if contract.playback.exclusivePlayback { parts.append("one session at a time") }
            if contract.playback.forbidStaleReadiness { parts.append("no stale readiness may start playback") }
            if contract.playback.requireReleaseWhenHidden { parts.append("release when hidden") }
            lines.append("playback: \(parts.joined(separator: ", "))")
        }
        if contract.authorization.isConfigured {
            var parts: [String] = []
            if contract.authorization.requireGrantBeforeUse { parts.append("a grant before any use") }
            if contract.authorization.forbidUseAfterRevocation { parts.append("no use after revocation") }
            if contract.authorization.requireGrantOwnerMatch { parts.append("the use's owner matches the grant's") }
            lines.append("authorization: \(parts.joined(separator: ", "))")
        }
        if let provenance = contract.requiredDeclaredProvenance {
            lines.append("evidence: declared provenance '\(provenance.rawValue)' or stronger")
        }
        if !contract.requiredMetrics.isEmpty {
            lines.append("required measurements: \(contract.requiredMetrics.joined(separator: ", "))")
        }
        return lines
    }

    // MARK: validate

    func experienceValidate(path: String, options: ExperienceOptions) throws -> ApexExitCode {
        let loaded = try loadTrace(path: path, options: options)
        let verification = LifecycleVerifier.verify(
            trace: loaded.trace,
            suite: loaded.suite,
            effectiveProvenance: loaded.effectiveProvenance,
            projectName: loaded.projectName
        )
        try emitExperience(
            try renderer(options).render(verification, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        return verification.exitCode
    }

    // MARK: inspect

    func experienceInspect(path: String, options: ExperienceOptions) throws -> ApexExitCode {
        let loaded = try loadTrace(path: path, options: options)
        let verification = LifecycleVerifier.verify(
            trace: loaded.trace,
            suite: loaded.suite,
            effectiveProvenance: loaded.effectiveProvenance,
            projectName: loaded.projectName
        )
        try emitExperience(
            try renderer(options).render(inspection: verification, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        // Inspection does not judge, so it does not fail on a violation. A
        // trace that could not be read has already thrown.
        return .success
    }

    // MARK: measure

    /// Derives the interaction metrics and writes them as a performance run,
    /// so `apex benchmark compare`, `gate` and `accept` work on them unchanged.
    func experienceMeasure(path: String, options: ExperienceOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let loaded = try loadTrace(path: path, options: options)
        let inventory = try ProjectScanner(
            location: location,
            configuration: loaded.configuration
        ).scan()
        let verification = LifecycleVerifier.verify(
            trace: loaded.trace,
            suite: loaded.suite,
            effectiveProvenance: loaded.effectiveProvenance,
            projectName: loaded.projectName
        )
        // The host identity is captured for the record's completeness, and the
        // notes say plainly that it is the machine that did the arithmetic and
        // not the machine the events came from.
        var environment = HostEnvironment.capture(
            buildConfiguration: .unspecified,
            sourceRevision: inventory.git?.headRevision,
            toolchain: nil
        )
        environment.measurementTool = "apex experience measure"
        environment.notes.append(
            "This is the host that derived these numbers from a trace, not the device or process the events were recorded on. APEX knows nothing about that environment beyond what the trace's scenarios declare."
        )

        let run = ExperienceMeasurementExport.run(
            verification: verification,
            environment: environment,
            projectName: loaded.projectName,
            projectRoot: loaded.redactor.portablePath(location.root.path),
            runID: UUID().uuidString,
            generatedAt: Date()
        )
        if options.save {
            let url = try BenchmarkStore(projectRoot: location.root).save(run)
            if !json { terminal.note("stored derived measurements: \(loaded.redactor.portablePath(url.path))") }
        }
        if !json {
            for note in loaded.notes { terminal.note("\(note)") }
            terminal.note("APEX derived these numbers; it measured nothing. The record's source is imported_external for that reason.")
        }
        try emitExperience(
            try BenchmarkRenderer(style: style(options)).render(run, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        return run.exitCode
    }

    // MARK: accessibility

    func experienceAccessibility(path: String, options: ExperienceOptions) async throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        guard let suite = try ExperienceSuite.load(projectRoot: location.root) else {
            terminal.failure("no experience suite at \(ExperienceSuite.defaultRelativePath), so no accessibility requirement is declared")
            return .usageError
        }
        var report = AccessibilityEvaluator.evaluate(suite.accessibility)
        // A requirement awaiting a device was not evaluated here, so the run
        // that produced this report did not do all of the work the policy
        // declares.
        report.evidence = try await stampedEnvelope(
            kind: .accessibility,
            location: location,
            configuration: try location.loadConfiguration(),
            policyID: Self.policyIdentity(suite.accessibility),
            completion: report.awaitingNativeVerification.isEmpty ? .complete : .partial
        )
        try emitExperience(
            try renderer(options).render(report, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        if !json, !report.awaitingNativeVerification.isEmpty {
            terminal.note("\(report.awaitingNativeVerification.count) requirement(s) need a device. APEX ran no assistive technology and reports them as unexecuted.")
        }
        return report.exitCode
    }

    // MARK: synthesize

    /// Writes a synthetic trace. The one producer in this repository that
    /// genuinely runs, and the input the self-performance benchmarks use.
    func experienceSynthesize(path: String, options: ExperienceOptions) throws -> ApexExitCode {
        guard let output = options.output else {
            terminal.failure("apex experience synthesize requires --output <path to write the trace to>")
            return .usageError
        }
        let scenarios = options.scenarios ?? 1
        let events = options.events ?? 60
        let seed = options.seed ?? 1
        let trace = SyntheticTraceGenerator.make(
            traceID: "synthetic-\(scenarios)x\(events)-seed\(seed)",
            scenarios: scenarios,
            eventsPerScenario: events,
            seed: seed,
            // A fixed instant, so the same arguments produce the same bytes.
            // A generated fixture that changes every run cannot be committed.
            generatedAt: Date(timeIntervalSince1970: 0)
        )
        let url = URL(fileURLWithPath: output)
        try trace.encoded().write(to: url, options: .atomic)
        terminal.write("Wrote \(url.path)")
        terminal.write("  scenario runs: \(trace.scenarios.count)")
        terminal.write("  events:        \(trace.totalEventCount)")
        terminal.write("  provenance:    \(trace.declaredProvenance.rawValue)")
        terminal.write("  seed:          \(seed)")
        terminal.note("Synthetic. These events describe no application, no device and no user, and a contract requiring recorded evidence refuses them.")
        return .success
    }

    // MARK: helpers

    private func style(_ options: ExperienceOptions) -> ReportRenderer.Style {
        ReportRenderer.Style(
            color: terminal.colorEnabled && options.output == nil,
            verbose: verbose
        )
    }

    private func renderer(_ options: ExperienceOptions) -> ExperienceRenderer {
        ExperienceRenderer(style: style(options))
    }

    struct LoadedTrace {
        var trace: InteractionTrace
        var suite: ExperienceSuite
        var effectiveProvenance: TraceProvenance
        var configuration: ApexConfiguration?
        var redactor: Redactor
        var projectName: String
        var notes: [String]
    }

    func loadTrace(path: String, options: ExperienceOptions) throws -> LoadedTrace {
        let location = try ProjectLocation(path: path)
        guard let filePath = options.filePath else {
            // One trace, one report: the declared traces are a policy input,
            // and `apex audit` is what evaluates all of them at once.
            let declared = (try? ExperienceSuite.load(projectRoot: location.root))??.traces ?? []
            let pointer = declared.isEmpty
                ? "Declare traces in \(ExperienceSuite.defaultRelativePath) to have `apex audit` evaluate them as policy."
                : "\(ExperienceSuite.defaultRelativePath) declares \(declared.count): `apex audit` evaluates all of them, and --file reports on one."
            throw ApexError.invalidArgument(
                "this command requires --file <path to an APEX interaction trace>. \(pointer)"
            )
        }
        let configuration = try location.loadConfiguration()
        let redactor = Redactor(
            projectRoot: location.root.path,
            enabled: configuration?.reporting.portablePaths ?? true
        )
        // A project with no suite still gets a verification: every scenario is
        // reported as having no contract, which is the honest answer and not a
        // pass.
        let suite = try ExperienceSuite.load(projectRoot: location.root) ?? ExperienceSuite()
        let fileURL = URL(fileURLWithPath: filePath).standardizedFileURL
        let imported = try TraceImport.load(
            fileURL: fileURL,
            limits: suite.limits,
            portableArtifactPath: redactor.portablePath(fileURL.path),
            producerOverride: options.producer
        )
        var notes = imported.notes
        var trace = imported.trace
        if options.redact {
            trace = ExperienceRedaction.redacted(trace)
            let note = "--redact removed every owner identifier before this trace was verified, so every ownership invariant reports inconclusive rather than a verdict."
            trace.limitations.append(note)
            notes.append(note)
        }
        return LoadedTrace(
            trace: trace,
            suite: suite,
            effectiveProvenance: imported.effectiveProvenance,
            configuration: configuration,
            redactor: redactor,
            projectName: configuration?.project.name ?? location.displayName,
            notes: notes
        )
    }

    private func emitExperience(_ rendered: String, to output: String?, label: String) throws {
        guard let output else {
            terminal.writeDocument(rendered)
            return
        }
        let url = URL(fileURLWithPath: output)
        try Data(rendered.utf8).write(to: url, options: .atomic)
        terminal.note("wrote \(label) report to \(url.path)")
    }
}
