import ApexCertification
import ApexCore
import ApexDesign
import ApexDiscovery
import ApexEcosystem
import ApexExperience
import ApexReporting
import ApexSentinel
import ApexVerification
import Foundation

extension Commands {
    struct CertifyOptions {
        var format: ReportFormat
        var output: String?
        var stage: ReleaseStage?
        var candidatePath: String?
        var policyPath: String?
        /// The file `apex certify import` reads.
        var filePath: String?
        var expectComposition: RuntimeComposition
        var approvedFrameworks: [String]
        var save: Bool
        var auditPath: String?
        var performancePath: String?
        var designPath: String?
        var accessibilityPath: String?
        var capabilityPath: String?
    }

    // MARK: apex certify plan

    /// Prints what genuine native verification would take and what this host
    /// can do. Exits 0 whatever it finds: listing the blockers is the command
    /// working, not failing.
    func certifyPlan(path: String, options: CertifyOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let configuration = try location.loadConfiguration()
        let plan = NativeVerificationPlanner.plan(
            projectName: configuration?.project.name ?? location.displayName,
            hostPlatform: Self.hostDescription
        )
        try emitCertify(
            try certificationRenderer(options).render(plan, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        if !json, options.output == nil, !plan.blocked.isEmpty {
            terminal.note(
                "\(plan.blocked.count) step(s) cannot run here. APEX installs nothing and dispatches nothing: each one names the owner action."
            )
        }
        return plan.exitCode
    }

    // MARK: apex certify inspect

    /// Reads one artifact. Needs no project: an artifact is a file.
    func certifyInspect(artifactPath: String, options: CertifyOptions) async throws -> ApexExitCode {
        let url = URL(fileURLWithPath: artifactPath).standardizedFileURL
        let hasher = ArtifactHasher(
            runner: SystemProcessRunner(),
            workingDirectory: FileManager.default.currentDirectoryPath
        )
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        guard exists else {
            throw ApexError.unreadable(path: artifactPath, reason: "there is no file or directory at this path")
        }
        // A bundle directory has no single digest, and saying so beats
        // hashing something arbitrary inside it.
        let digest = isDirectory.boolValue
            ? ArtifactDigest.unavailable("the artifact is a directory, which has no single digest")
            : await hasher.digest(of: url)

        let inspection = ArtifactInspector.inspect(
            at: url,
            displayPath: url.lastPathComponent,
            digest: digest,
            declaredComposition: options.expectComposition,
            approvedFrameworks: options.approvedFrameworks
        )
        try emitCertify(
            try certificationRenderer(options).render(inspection, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        if !json, options.output == nil {
            if let refusal = inspection.refusal {
                terminal.note("this artifact was not read in full: \(refusal)")
            } else if inspection.artifact.identity == nil {
                terminal.note(
                    "no application identity was read. For an Xcode-built IPA that is the binary Info.plist, and for an APK the binary manifest; 'apex certify plan' names the tool for each."
                )
            }
        }
        return inspection.exitCode
    }

    // MARK: apex certify import

    /// Brings outside evidence into a release candidate, marked imported.
    ///
    /// Two kinds of file, told apart by content rather than by extension: a
    /// release-candidate document, which is validated and rewritten with the
    /// artifact digests recomputed here; and a JUnit XML report, whose counts
    /// are added to the candidate as one imported test record.
    func certifyImport(path: String, options: CertifyOptions) async throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        guard let filePath = options.filePath else {
            throw ApexError.invalidArgument(
                "apex certify import needs --file <path to a release candidate document or a JUnit XML report>"
            )
        }
        let fileURL = URL(fileURLWithPath: filePath).standardizedFileURL
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw ApexError.unreadable(path: filePath, reason: "there is no file at this path")
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw ApexError.unreadable(path: filePath, reason: error.localizedDescription)
        }

        var candidate: ReleaseCandidate
        var notes: [String] = []
        if let text = String(data: data.prefix(256), encoding: .utf8),
           text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
            candidate = try ReleaseCandidate.decode(from: data)
            notes.append("read a release candidate document from \(fileURL.lastPathComponent)")
        } else {
            guard var existing = try ReleaseCandidate.load(projectRoot: location.root) else {
                throw ApexError.invalidArgument(
                    "\(fileURL.lastPathComponent) is not a release candidate document, and this project has no \(ReleaseCandidate.defaultRelativePath) to add test evidence to. Write one first"
                )
            }
            let redactor = Redactor(projectRoot: location.root.path)
            switch JUnitResults.read(file: fileURL, redactor: redactor) {
            case .failure(let rejection):
                throw ApexError.invalidArgument(
                    "\(fileURL.lastPathComponent) was not read: \(rejection.reason)"
                )
            case .success(let suites):
                guard !suites.isEmpty else {
                    throw ApexError.invalidArgument(
                        "\(fileURL.lastPathComponent) holds no <testsuite>, so it carries no test counts"
                    )
                }
                let executed = suites.compactMap(\.executedCount).reduce(0, +)
                let failed = suites.compactMap(\.failedCount).reduce(0, +)
                let skipped = suites.compactMap(\.skippedCount).reduce(0, +)
                let unknown = suites.filter { $0.executedCount == nil }.count
                existing.tests.append(CertificationTestEvidence(
                    provenance: .imported,
                    framework: "junit",
                    source: redactor.portablePath(fileURL.path),
                    executed: suites.allSatisfy { $0.executedCount == nil } ? nil : executed,
                    passed: max(0, executed - failed),
                    failed: failed,
                    skipped: skipped,
                    recordedAt: (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.modificationDate] as? Date) ?? nil,
                    limitations: [
                        EvidenceProvenance.imported.limitation,
                        "A JUnit document carries no run identifier, so nothing ties these counts to a particular build beyond the file's own modification time.",
                    ] + (unknown > 0
                        ? ["\(unknown) suite(s) declared no test total, so their counts are not in this record."]
                        : [])
                ))
                notes.append("added \(suites.count) JUnit suite(s) from \(fileURL.lastPathComponent) as one imported test record")
                candidate = existing
            }
        }

        // Every artifact the candidate names is re-hashed here, by APEX, so a
        // digest in an imported document never passes itself off as computed.
        let hasher = ArtifactHasher(runner: SystemProcessRunner(), workingDirectory: location.root.path)
        for index in candidate.artifacts.indices {
            let declared = candidate.artifacts[index].digest.declared
                ?? candidate.artifacts[index].digest.computed
            let artifactURL = location.root.appendingPathComponent(candidate.artifacts[index].path)
            candidate.artifacts[index].digest = await hasher.digest(of: artifactURL, declared: declared)
            notes.append(
                "\(candidate.artifacts[index].path): sha256 \(candidate.artifacts[index].digest.state.rawValue)"
            )
        }
        candidate.notes.append(contentsOf: notes)

        if options.save {
            let destination = location.root.appendingPathComponent(ReleaseCandidate.defaultRelativePath)
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try candidate.encoded().write(to: destination, options: .atomic)
            terminal.note("wrote \(ReleaseCandidate.defaultRelativePath)")
        }
        if json {
            terminal.writeData(try ApexJSON.string(candidate))
        } else {
            for note in notes { terminal.write("  \(note)") }
            terminal.write("")
            terminal.write("Imported evidence stays marked imported. It carries no signature and no attestation.")
        }
        return .success
    }

    // MARK: apex certify gate

    func certifyGate(path: String, options: CertifyOptions) async throws -> ApexExitCode {
        let loaded = try await loadCertification(path: path, options: options)
        guard let policy = loaded.policy else {
            terminal.failure("no release policy at \(options.policyPath ?? ReleasePolicy.defaultRelativePath)")
            terminal.writeError(
                "Declare what each release stage requires there, then run 'apex certify gate --stage <stage>'. The format is documented in Documentation/certification/release-policy.md."
            )
            return .usageError
        }
        guard let stage = options.stage else {
            terminal.failure("apex certify gate needs --stage <\(ReleaseStage.allCases.map(\.rawValue).joined(separator: "|"))>")
            terminal.writeError("A development pass is not a production pass, so the stage is never defaulted.")
            return .usageError
        }
        guard policy.policy(for: stage) != nil else {
            terminal.failure("the release policy declares no '\(stage.rawValue)' stage")
            terminal.writeError(
                "Stages declared: \(policy.stages.keys.sorted().joined(separator: ", ")). A stage with no requirements cannot pass a gate."
            )
            return .usageError
        }

        let report = CertificationEvaluator.evaluate(
            candidate: loaded.candidate,
            policy: policy,
            stage: stage,
            host: loaded.host,
            external: loaded.external,
            projectName: loaded.projectName,
            policyPath: options.policyPath ?? ReleasePolicy.defaultRelativePath
        )
        try emitCertify(
            try certificationRenderer(options).render(report, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        if !json, options.output == nil {
            let unsupported = report.results.filter { $0.outcome == .unsupported }
            if !unsupported.isEmpty {
                terminal.note(
                    "\(unsupported.count) requirement(s) are unsupported on this host, which fails the gate rather than passing it. Run 'apex certify plan' for the exact owner actions."
                )
            }
            if !report.waived.isEmpty {
                terminal.note(
                    "\(report.waived.count) requirement(s) did not pass and are waived. A waiver does not turn a failure into a pass; it records who accepted it and until when."
                )
            }
        }
        return report.exitCode
    }

    // MARK: apex certify report

    /// Renders the candidate and, where a policy and stage are given, the gate
    /// it would produce. Judges nothing: always exits 0, like every other APEX
    /// reporting command.
    func certifyReport(path: String, options: CertifyOptions) async throws -> ApexExitCode {
        let loaded = try await loadCertification(path: path, options: options)
        let renderer = certificationRenderer(options)
        if let policy = loaded.policy, let stage = options.stage, policy.policy(for: stage) != nil {
            let report = CertificationEvaluator.evaluate(
                candidate: loaded.candidate,
                policy: policy,
                stage: stage,
                host: loaded.host,
                external: loaded.external,
                projectName: loaded.projectName,
                policyPath: options.policyPath ?? ReleasePolicy.defaultRelativePath
            )
            try emitCertify(
                try renderer.render(report, as: options.format),
                to: options.output,
                label: options.format.rawValue
            )
            if !json, options.output == nil, !report.passed {
                terminal.note(
                    "\(report.blockers.count) requirement(s) would fail 'apex certify gate --stage \(stage.rawValue)'. Reporting does not judge, so this exited 0."
                )
            }
            return .success
        }
        if json {
            terminal.writeData(try ApexJSON.string(loaded.candidate))
            return .success
        }
        terminal.writeDocument(try renderer.render(candidateSummary(loaded.candidate), as: options.format))
        terminal.note(
            "No policy and stage were given, so this is the candidate's evidence rather than a gate. Add --stage to see what a gate would make of it."
        )
        return .success
    }

    // MARK: helpers

    /// A one-artifact inspection view of the candidate, for `certify report`
    /// with no stage. Reuses the inspection renderer rather than growing a
    /// third rendering of the same fields.
    private func candidateSummary(_ candidate: ReleaseCandidate) -> ArtifactInspection {
        ArtifactInspection(
            generatedAt: candidate.generatedAt,
            artifact: candidate.primaryArtifact ?? ArtifactEvidence(
                kind: .other,
                path: "no artifact in the candidate",
                digest: .absent()
            ),
            signature: candidate.signature,
            runtimeComposition: candidate.runtimeComposition
        )
    }

    struct LoadedCertification {
        var candidate: ReleaseCandidate
        var policy: ReleasePolicy?
        var host: HostCapability
        var external: ExternalEvidenceSummary
        var projectName: String
    }

    private func loadCertification(path: String, options: CertifyOptions) async throws -> LoadedCertification {
        let location = try ProjectLocation(path: path)
        let configuration = try location.loadConfiguration()
        let candidateRelative = options.candidatePath ?? ReleaseCandidate.defaultRelativePath
        guard var candidate = try ReleaseCandidate.load(projectRoot: location.root, relativePath: candidateRelative) else {
            throw ApexError.invalidArgument(
                "no \(candidateRelative) in this project. Write one, or build it with 'apex certify import --file <evidence>'; the format is documented in Documentation/certification/evidence-schema.md"
            )
        }
        // The gate recomputes every artifact digest rather than trusting the
        // one in the document. A gate that accepts a declared digest is a gate
        // that accepts whatever the document says the bytes were, which is the
        // one thing a digest exists to stop.
        let hasher = ArtifactHasher(runner: SystemProcessRunner(), workingDirectory: location.root.path)
        for index in candidate.artifacts.indices {
            let declared = candidate.artifacts[index].digest.declared
                ?? candidate.artifacts[index].digest.computed
            candidate.artifacts[index].digest = await hasher.digest(
                of: location.root.appendingPathComponent(candidate.artifacts[index].path),
                declared: declared
            )
        }
        let policy = try ReleasePolicy.load(
            projectRoot: location.root,
            relativePath: options.policyPath ?? ReleasePolicy.defaultRelativePath
        )
        // What is being certified, so each report the caller named can be
        // compared with it. The revision and the working tree come from the
        // candidate rather than from this host: the candidate is the record of
        // the build being certified, and a gate run on a different machine
        // must compare evidence with that build and not with whatever is
        // checked out here.
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let expectation = EvidenceExpectation(
            project: configuration?.project.name ?? location.displayName,
            sourceRevision: candidate.source.revision ?? inventory.git?.headRevision,
            workingTree: candidate.source.dirty.map { $0 ? .dirty : .clean } ?? .unknown,
            inputs: await inputIdentity(
                location: location, configuration: configuration, inventory: inventory,
                component: nil, recordFileDigests: true
            ),
            configurationID: Self.policyIdentity(configuration),
            policyID: configuration?.sentinelPolicy.identity,
            artifactDigest: candidate.primaryArtifact?.digest.computed
                ?? candidate.primaryArtifact?.digest.declared
        )
        return LoadedCertification(
            candidate: candidate,
            policy: policy,
            host: Self.hostCapability(),
            external: try await externalEvidence(
                options: options,
                expectation: expectation,
                candidate: candidate,
                workingDirectory: location.root.path
            ),
            projectName: configuration?.project.name ?? location.displayName
        )
    }

    /// The host as one line, for a report somebody reads. Not a capability
    /// claim: `HostCapability` carries those.
    static var hostDescription: String {
        var info = utsname()
        guard uname(&info) == 0 else { return "unknown host" }
        func field(_ pointer: UnsafePointer<CChar>) -> String {
            String(cString: pointer)
        }
        let system = withUnsafePointer(to: info.sysname) {
            field(UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self))
        }
        let machine = withUnsafePointer(to: info.machine) {
            field(UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self))
        }
        return "\(system) \(machine)"
    }

    /// What this host can do, decided by resolving executables against PATH.
    /// A lookup, not an execution: nothing is run to find out.
    static func hostCapability() -> HostCapability {
        #if os(macOS)
        let onMacOS = true
        #else
        let onMacOS = false
        #endif
        func has(_ name: String) -> Bool {
            SystemProcessRunner.resolve(executable: name) != nil
        }
        return HostCapability(
            canBuildApple: onMacOS && has("xcodebuild"),
            canBuildAndroid: has("gradle") || has("kotlinc"),
            canVerifyAppleSignature: onMacOS && has("codesign"),
            canVerifyAndroidSignature: has("apksigner"),
            canComputeDigest: ArtifactHasher.availableBackend() != nil,
            platformDescription: Self.hostDescription
        )
    }

    /// Reads the other engines' reports from files the caller names.
    ///
    /// `ApexCertification` links none of those engines, so the gate is handed
    /// summaries rather than being able to run anything. A report nobody named
    /// stays `nil`, which fails a requirement that needs it.
    private func externalEvidence(
        options: CertifyOptions,
        expectation: EvidenceExpectation,
        candidate: ReleaseCandidate,
        workingDirectory: String
    ) async throws -> ExternalEvidenceSummary {
        var summary = ExternalEvidenceSummary()
        var newest: Date?
        var assessments: [EvidenceAssessment] = []
        let hasher = ArtifactHasher(runner: SystemProcessRunner(), workingDirectory: workingDirectory)

        func readJSON(_ relative: String?) throws -> (object: [String: Any], modified: Date?)? {
            guard let relative else { return nil }
            let url = URL(fileURLWithPath: relative).standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw ApexError.unreadable(
                    path: url.path,
                    reason: "there is no file at this path. A report path is resolved against the working directory, the same as --output writes it"
                )
            }
            let data = try Data(contentsOf: url)
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ApexError.configurationInvalid(reason: "\(relative) is not a JSON object")
            }
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil
            return (object, modified)
        }

        /// Judges one report before anything it contains is used.
        ///
        /// The report's own bytes are hashed here and compared with the digest
        /// the candidate declared for that kind in `referencedEvidence`. The
        /// digest is declared outside the document on purpose: a document
        /// cannot carry a digest of itself, and one that carried a field
        /// called `payloadDigest` would be carrying whatever its author put
        /// there.
        func assess(_ kind: ExternalEvidenceKind, _ relative: String, _ object: [String: Any]) async {
            var scoped = expectation
            scoped.declaredPayloadDigest = candidate.referencedEvidence[kind.rawValue]
            // Each report stamps the identity of the policy *it* evaluated: an
            // audit stamps the Sentinel policy, a design audit the design
            // document, a capability report the capability policy. The gate
            // reads the Sentinel policy out of the configuration and reads
            // none of the others, so for every other kind there is nothing to
            // compare against and the field says so. Comparing a design
            // report's policy against the Sentinel policy's identity was a
            // guaranteed mismatch over two unrelated documents, which made
            // the reference application's design_checks requirement
            // unsatisfiable.
            if kind != .audit { scoped.policyID = nil }
            let observed = await hasher.digest(of: URL(fileURLWithPath: relative).standardizedFileURL)
            assessments.append(EvidenceCorrespondence.assess(
                kind: kind.rawValue,
                path: relative,
                envelope: Self.envelope(inReportObject: object),
                observedPayloadDigest: observed.computed,
                expectation: scoped
            ))
        }

        if let audit = try readJSON(options.auditPath) {
            var counts: [String: Int] = [:]
            // 'evaluations' is what `apex audit --format json` writes: one entry
            // per rule that was evaluated, carrying its own finding count. Every
            // rule the audit ran is a key, so a rule absent from the report is
            // absent from the map and fails a requirement naming it rather than
            // reading as zero.
            if let rules = audit.object["evaluations"] as? [[String: Any]] {
                for entry in rules {
                    guard let id = entry["ruleID"] as? String else { continue }
                    counts[id] = (entry["findingCount"] as? Int) ?? 0
                }
            }
            // A report from a build that recorded no per-rule evaluations is
            // still counted from its findings, and a rule that is in both is
            // taken from its evaluation rather than counted twice.
            if let findings = audit.object["findings"] as? [[String: Any]] {
                var fromFindings: [String: Int] = [:]
                for finding in findings {
                    guard let id = finding["ruleID"] as? String else { continue }
                    fromFindings[id] = (fromFindings[id] ?? 0) + 1
                }
                for (id, count) in fromFindings where counts[id] == nil {
                    counts[id] = count
                }
            }
            summary.sentinelFindingsByRule = counts
            summary.sentinelReportPath = options.auditPath
            if let relative = options.auditPath { await assess(.audit, relative, audit.object) }
            newest = [newest, audit.modified].compactMap { $0 }.max()
        }
        if let performance = try readJSON(options.performancePath) {
            // A gate report with no evaluation in it establishes nothing: a
            // suite that declared no budget has not passed one. So the summary
            // stays nil in that case and the requirement reports not_executed
            // rather than reading an empty list as success.
            if let evaluations = performance.object["evaluations"] as? [[String: Any]] {
                let gating = evaluations.filter { ($0["failureBehavior"] as? String) != "warn" }
                // An advisory budget does not gate, so a report holding only
                // advisory ones gated nothing and establishes nothing: the
                // summary stays nil and the requirement reports not_executed.
                // Reading an empty list as 'everything passed' is how a
                // mandatory requirement passes on a suite with no budget in it.
                if !gating.isEmpty {
                    summary.performanceBudgetsPassed = gating.allSatisfy { ($0["outcome"] as? String) == "satisfied" }
                    summary.performanceReportPath = options.performancePath
                    if let relative = options.performancePath { await assess(.performance, relative, performance.object) }
                }
                newest = [newest, performance.modified].compactMap { $0 }.max()
            }
        }
        if let design = try readJSON(options.designPath) {
            // 'apex design audit --json' writes 'evaluations', each naming its
            // check in 'check'. A check absent from the map is absent from the
            // report, and the gate reports it as establishing nothing rather
            // than as a pass.
            var outcomes: [String: String] = [:]
            if let checks = design.object["evaluations"] as? [[String: Any]] {
                for check in checks {
                    guard let id = check["check"] as? String, let outcome = check["outcome"] as? String else { continue }
                    outcomes[id] = outcome
                }
            }
            summary.designCheckOutcomes = outcomes
            summary.designReportPath = options.designPath
            if let relative = options.designPath { await assess(.design, relative, design.object) }
            newest = [newest, design.modified].compactMap { $0 }.max()
        }
        if let accessibility = try readJSON(options.accessibilityPath) {
            // 'apex experience accessibility --json' writes one evaluation per
            // declared requirement and no overall verdict, so the overall one is
            // derived here: satisfied only when every evaluation is, and
            // otherwise the outcome that is holding it up. A report with no
            // evaluation in it establishes nothing and stays nil.
            if let evaluations = accessibility.object["evaluations"] as? [[String: Any]], !evaluations.isEmpty {
                let outcomes = evaluations.compactMap { $0["outcome"] as? String }
                let unsatisfied = outcomes.filter { $0 != "satisfied" }
                if unsatisfied.isEmpty {
                    summary.accessibilityOutcome = "satisfied"
                } else {
                    let worst = unsatisfied.contains("violated") ? "violated" : unsatisfied[0]
                    summary.accessibilityOutcome = "\(worst) for \(unsatisfied.count) of \(outcomes.count) declared requirement(s)"
                }
                summary.accessibilityReportPath = options.accessibilityPath
                if let relative = options.accessibilityPath { await assess(.accessibility, relative, accessibility.object) }
            }
            newest = [newest, accessibility.modified].compactMap { $0 }.max()
        }
        if let capabilities = try readJSON(options.capabilityPath) {
            var outcomes: [String: String] = [:]
            if let evaluations = capabilities.object["evaluations"] as? [[String: Any]] {
                for evaluation in evaluations {
                    guard let id = evaluation["capabilityID"] as? String,
                          let outcome = evaluation["outcome"] as? String else { continue }
                    outcomes[id] = outcome
                }
            }
            summary.capabilityOutcomes = outcomes
            summary.capabilityReportPath = options.capabilityPath
            if let relative = options.capabilityPath { await assess(.capability, relative, capabilities.object) }
            newest = [newest, capabilities.modified].compactMap { $0 }.max()
        }
        summary.recordedAt = newest
        summary.assessments = assessments
        return summary
    }

    private func certificationRenderer(_ options: CertifyOptions) -> CertificationRenderer {
        CertificationRenderer(style: ReportRenderer.Style(
            color: terminal.colorEnabled && options.output == nil,
            verbose: verbose
        ))
    }

    private func emitCertify(_ rendered: String, to output: String?, label: String) throws {
        guard let output else {
            terminal.writeDocument(rendered)
            return
        }
        let url = URL(fileURLWithPath: output)
        try Data(rendered.utf8).write(to: url, options: .atomic)
        terminal.note("wrote \(label) report to \(url.path)")
    }
}
