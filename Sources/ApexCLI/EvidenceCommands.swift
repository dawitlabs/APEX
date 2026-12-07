import ApexCertification
import ApexCore
import ApexDiscovery
import ApexReporting
import Foundation

extension Commands {
    // MARK: building an envelope

    /// Filename patterns never hashed into an input identity.
    ///
    /// A SHA-256 does not reveal the bytes it covers, so hashing a secret
    /// leaks nothing directly — but it does let somebody who can read the
    /// digest confirm a guessed value, and a credential is not a verification
    /// input in any case. These are excluded by name and the exclusion is
    /// recorded in the identity, so the gap in the inventory is stated rather
    /// than discovered later.
    static let secretFilePatterns = [
        ".env", ".netrc", ".npmrc", "id_rsa", "id_ed25519", "id_ecdsa",
        ".pem", ".key", ".p8", ".p12", ".pfx", ".cer", ".crt", ".jks",
        ".keystore", ".mobileprovision", ".provisionprofile", "credentials.json",
    ]

    static func looksLikeSecret(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        return secretFilePatterns.contains { pattern in
            pattern.hasPrefix(".") && !pattern.contains("/")
                ? (name == pattern || name.hasSuffix(pattern) || name.hasPrefix(pattern + "."))
                : name.contains(pattern)
        }
    }

    /// The inputs a verification result over this project depends on, as one
    /// identity.
    ///
    /// ## What is in scope
    ///
    /// Everything discovery found and the project's own policy documents: the
    /// source files, the manifests, the lockfiles, the configuration files,
    /// and `.apex/*.json`. Nothing else is walked — a digest over an unstated
    /// set of files is a number nobody can reproduce.
    ///
    /// ## Where it is incomplete, and says so
    ///
    /// A discovery walk stopped by `discovery.maximumFileCount` makes the
    /// identity a sample rather than a snapshot, and it is marked truncated.
    /// So does the digester's own file bound. A truncated identity cannot
    /// establish that the inputs are unchanged and no requirement treats it as
    /// though it could.
    /// - Parameter recordFileDigests: whether to keep the per-file map. False
    ///   for a report APEX writes: on this repository the map is 35 KB on a
    ///   92 KB audit report, and the combined digest is what answers whether
    ///   the inputs are the same. A caller comparing two records that both
    ///   carry the map gets the differing paths named; one that does not is
    ///   told so rather than left to assume the sets matched.
    func inputIdentity(
        location: ProjectLocation,
        configuration: ApexConfiguration?,
        inventory: ProjectInventory,
        component: String?,
        recordFileDigests: Bool = false
    ) async -> InputIdentity {
        var sources = inventory.allSources
        if let component {
            sources = sources.filter { $0.componentID == component }
        }
        var paths = sources.map(\.path)
        paths += inventory.manifests.map(\.path)
        paths += inventory.lockfiles.map(\.path)
        paths += inventory.configurationFiles.map(\.path)

        // The project's own policy documents decide what every engine does, so
        // a change to one changes the result without changing a source file.
        let apexDocuments = (try? FileManager.default.contentsOfDirectory(
            at: location.apexDirectory, includingPropertiesForKeys: nil
        )) ?? []
        paths += apexDocuments
            .filter { $0.pathExtension == "json" }
            .map { ".apex/" + $0.lastPathComponent }

        let secrets = paths.filter { Self.looksLikeSecret($0) }
        paths = paths.filter { !Self.looksLikeSecret($0) }

        var excluded = (configuration?.discovery.excludedDirectories ?? []).sorted()
        if !secrets.isEmpty {
            excluded.append(
                "\(secrets.count) file(s) whose name matches a credential pattern were not hashed, because a digest lets a guessed secret be confirmed and a credential is not a verification input"
            )
        }

        let digester = InputDigester(runner: SystemProcessRunner(), root: location.root)
        var identity = await digester.identity(
            relativePaths: paths,
            scope: [
                "discovered source files\(component.map { " in component \($0)" } ?? "")",
                "manifests", "lockfiles", "configuration files", ".apex/*.json",
            ],
            excluded: excluded,
            recordFileDigests: recordFileDigests
        )
        // A walk that stopped early did not see every input, whatever the
        // digester managed to hash of what it did see.
        if inventory.truncated {
            identity.truncated = true
            identity.refused.append(
                "the discovery walk reached discovery.maximumFileCount, so files beyond it were never offered to the hasher"
            )
        }
        return identity
    }

    /// Whether the tree has uncommitted or untracked changes.
    ///
    /// Answered by `git status --porcelain`, bounded and with a timeout. Absent
    /// git, a non-repository or a failed invocation all give `unknown`, which
    /// is never read as `clean`: the whole point of the third state is that
    /// "nobody looked" and "it was clean" are different facts.
    func workingTreeState(root: URL) async -> WorkingTreeState {
        guard let git = SystemProcessRunner.resolve(executable: "git") else { return .unknown }
        guard let result = try? await SystemProcessRunner().run(ProcessInvocation(
            executable: git,
            arguments: ["status", "--porcelain"],
            workingDirectory: root.standardizedFileURL.path,
            timeout: 30,
            maximumCapturedBytes: 1 << 18
        )) else { return .unknown }
        guard result.toolSucceeded else { return .unknown }
        // A capture that hit its bound had output, which means changes.
        if result.standardOutput.truncated { return .dirty }
        return result.standardOutput.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .clean : .dirty
    }

    /// The envelope APEX stamps into every report it writes.
    ///
    /// `trust` is recorded as `local_execution`, which is the truth at the
    /// moment of writing: this process ran the engine. It is a *claim* to
    /// whoever reads the file later, and the reader clamps it — a document
    /// read from a path can reach `integrity_checked` and no further. Both
    /// values end up in the assessment, which is how a producer that
    /// overstates itself becomes visible instead of being believed.
    func evidenceEnvelope(
        kind: ExternalEvidenceKind,
        location: ProjectLocation,
        configuration: ApexConfiguration?,
        inventory: ProjectInventory,
        policyID: String?,
        component: String? = nil,
        workloadID: String? = nil,
        completion: EvidenceCompletion,
        artifactPath: String? = nil,
        artifactDigest: String? = nil
    ) async -> EvidenceEnvelope {
        let configurationID = configuration.flatMap { config -> String? in
            guard let encoded = try? ApexJSON.string(config) else { return nil }
            return FindingFingerprint.hash(encoded)
        }
        let inputs = await inputIdentity(
            location: location, configuration: configuration,
            inventory: inventory, component: component
        )
        let project = configuration?.project.name ?? location.displayName
        return EvidenceEnvelope(
            evidenceID: FindingFingerprint.hash([
                kind.rawValue, project, component ?? "",
                inventory.git?.headRevision ?? "", policyID ?? "",
                configurationID ?? "", inputs.combinedDigest ?? "",
            ].joined(separator: "\u{0}")),
            evidenceKind: kind.rawValue,
            producer: Apex.name,
            producerVersion: Apex.version,
            project: project,
            component: component,
            sourceRevision: inventory.git?.headRevision,
            branch: inventory.git?.branch,
            workingTree: await workingTreeState(root: location.root),
            inputs: inputs,
            configurationID: configurationID,
            policyID: policyID,
            workloadID: workloadID,
            artifactPath: artifactPath,
            artifactDigest: artifactDigest,
            recordedAt: Date(),
            completion: completion,
            environment: Self.hostDescription,
            trust: .locallyExecuted
        )
    }

    /// The envelope for a command that has a project but no inventory of its
    /// own.
    ///
    /// Discovery runs once here rather than inside the identity computation,
    /// so the walk and the hashing are both visible in one place when the cost
    /// is measured.
    func stampedEnvelope(
        kind: ExternalEvidenceKind,
        location: ProjectLocation,
        configuration: ApexConfiguration?,
        policyID: String?,
        component: String? = nil,
        workloadID: String? = nil,
        completion: EvidenceCompletion
    ) async throws -> EvidenceEnvelope {
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        return await evidenceEnvelope(
            kind: kind, location: location, configuration: configuration, inventory: inventory,
            policyID: policyID, component: component, workloadID: workloadID, completion: completion
        )
    }

    /// A readable identity for whatever policy document was in force.
    ///
    /// FNV-1a over the canonical encoding, which detects a changed policy and
    /// is **not** a tamper check: it is not collision-resistant against a
    /// deliberately constructed input. The policy document's own SHA-256 is
    /// covered by the input identity, which includes `.apex/*.json`.
    static func policyIdentity<T: Encodable>(_ value: T?) -> String? {
        guard let value, let encoded = try? ApexJSON.string(value) else { return nil }
        return FindingFingerprint.hash(encoded)
    }

    // MARK: reading one back

    /// Pulls the envelope out of any APEX report.
    ///
    /// One key in one place, so a reader covers every report type without
    /// knowing which engine wrote it. A report with no envelope decodes to an
    /// empty one, which the assessment classifies as legacy rather than
    /// rejecting outright: the report is still readable, and what it cannot
    /// establish is stated.
    static func envelope(inReportObject object: [String: Any]) -> EvidenceEnvelope {
        guard let nested = object[EvidenceEnvelope.reportKey] as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: nested),
              let decoded = try? ApexJSON.decoder().decode(EvidenceEnvelope.self, from: data) else {
            return EvidenceEnvelope()
        }
        return decoded
    }

    // MARK: apex evidence inspect

    /// Prints what a report's envelope establishes about its own origin.
    ///
    /// Needs no project: a report is a file. Exits 0 whatever it finds —
    /// describing an envelope is the command working, and `apex evidence
    /// validate` is the one that judges.
    func evidenceInspect(reportPath: String, options: EvidenceOptions) throws -> ApexExitCode {
        let object = try Self.readReportObject(at: reportPath)
        let envelope = Self.envelope(inReportObject: object)
        let inspection = EvidenceInspection(
            generatedAt: Date(),
            path: reportPath,
            envelope: envelope,
            payloadDigestComputed: false
        )
        try emitEvidence(try evidenceRenderer(options).render(inspection, as: options.format), options: options)
        if !json, options.output == nil, envelope.isEmpty {
            terminal.note(
                "this report carries no evidence envelope, so nothing in it establishes which project, revision or inputs produced it. Regenerate it with this version of APEX."
            )
        }
        return .success
    }

    // MARK: apex evidence validate

    /// Judges a report against a project: is this evidence about this release.
    ///
    /// The same comparison `apex certify gate` performs, exposed on its own so
    /// it can be run before a release and in CI, and so the gate's refusal can
    /// be reproduced without a release policy. Exits 1 where any binding field
    /// mismatches, which is a defect in the evidence rather than in APEX.
    func evidenceValidate(path: String, options: EvidenceOptions) async throws -> ApexExitCode {
        guard let reportPath = options.reportPath else {
            throw ApexError.invalidArgument(
                "apex evidence validate needs --report <path to an APEX JSON report>. The project to validate it against is the positional path"
            )
        }
        let location = try ProjectLocation(path: path)
        let configuration = try location.loadConfiguration()
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let object = try Self.readReportObject(at: reportPath)
        let envelope = Self.envelope(inReportObject: object)

        let hasher = ArtifactHasher(runner: SystemProcessRunner(), workingDirectory: location.root.path)
        let payload = await hasher.digest(of: URL(fileURLWithPath: reportPath).standardizedFileURL)
        let expectation = EvidenceExpectation(
            project: configuration?.project.name ?? location.displayName,
            sourceRevision: inventory.git?.headRevision,
            workingTree: await workingTreeState(root: location.root),
            inputs: await inputIdentity(
                location: location, configuration: configuration, inventory: inventory,
                component: options.component, recordFileDigests: true
            ),
            policyID: configuration?.sentinelPolicy.identity,
            declaredPayloadDigest: options.expectDigest
        )
        let assessment = EvidenceCorrespondence.assess(
            kind: envelope.evidenceKind ?? "unknown",
            path: reportPath,
            envelope: envelope,
            observedPayloadDigest: payload.computed,
            expectation: expectation
        )
        try emitEvidence(try evidenceRenderer(options).render(assessment, as: options.format), options: options)
        if !json, options.output == nil, !assessment.bindingMismatches.isEmpty {
            terminal.note(
                "this report is not evidence about this project. A gate reading it would refuse it, whatever the report itself says it found."
            )
        }
        return assessment.bindingMismatches.isEmpty ? .success : .verificationFailed
    }

    // MARK: helpers

    struct EvidenceOptions {
        var format: ReportFormat
        var output: String?
        var reportPath: String?
        var component: String?
        /// A digest to compare the report's bytes against, for a caller with
        /// no release candidate to declare one in.
        var expectDigest: String?
    }

    static func readReportObject(at path: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ApexError.unreadable(
                path: url.path,
                reason: "there is no file at this path. A report path is resolved against the working directory"
            )
        }
        let data = try Data(contentsOf: url)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ApexError.configurationInvalid(reason: "\(path) is not a JSON object, so it is not an APEX report")
        }
        return object
    }

    private func evidenceRenderer(_ options: EvidenceOptions) -> EvidenceRenderer {
        EvidenceRenderer(style: ReportRenderer.Style(
            color: terminal.colorEnabled && options.output == nil,
            verbose: verbose
        ))
    }

    private func emitEvidence(_ rendered: String, options: EvidenceOptions) throws {
        guard let output = options.output else {
            terminal.writeDocument(rendered)
            return
        }
        let url = URL(fileURLWithPath: output)
        try Data(rendered.utf8).write(to: url, options: .atomic)
        terminal.note("wrote \(options.format.rawValue) evidence report to \(url.path)")
    }
}
