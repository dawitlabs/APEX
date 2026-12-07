import ApexCore
import ApexDiscovery
import ApexEcosystem
import ApexReporting
import ApexSentinel
import Foundation

extension Commands {
    struct EcosystemOptions {
        var format: ReportFormat
        var output: String?
        var component: String?
        var platform: CapabilityPlatform?
        var capabilities: [String]
        var showMetrics: Bool
    }

    // MARK: ecosystem list

    /// Prints the capability catalogue this build ships. Reads no project file.
    func ecosystemList(options: EcosystemOptions) throws -> ApexExitCode {
        var catalogue = CapabilityCatalogue.all
        if let platform = options.platform {
            catalogue = catalogue.filter { $0.platform == platform }
        }
        if !options.capabilities.isEmpty {
            let wanted = Set(options.capabilities)
            catalogue = catalogue.filter { wanted.contains($0.id) }
            let unknown = wanted.subtracting(catalogue.map(\.id)).sorted()
            guard unknown.isEmpty else {
                throw ApexError.invalidArgument(
                    "no capability named \(unknown.map { "'\($0)'" }.joined(separator: ", ")). Run 'apex ecosystem list' for the catalogue"
                )
            }
        }
        guard !catalogue.isEmpty else {
            terminal.failure("no capability matches that filter")
            return .usageError
        }
        try emitEcosystem(
            try renderer(options).render(catalogue: catalogue, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        if !json, options.output == nil {
            terminal.note(
                "APEX states no minimum OS version for any capability here. Those change every platform release, and a figure APEX had not read from the vendor's documentation would be a guess; each descriptor carries the vendor's page instead."
            )
        }
        return .success
    }

    // MARK: ecosystem inspect

    /// Detects declared capabilities and, where a policy exists, reports what it
    /// makes of them. Judges nothing: inspection exits 0 even when a required
    /// capability is missing, and says which command judges.
    func ecosystemInspect(path: String, options: EcosystemOptions) throws -> ApexExitCode {
        let loaded = try loadEcosystem(path: path, options: options)
        try emitEcosystem(
            try renderer(options).render(loaded.report, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        if !json, options.output == nil {
            if loaded.policy == nil {
                terminal.note(
                    "No \(CapabilityPolicy.defaultRelativePath). Declare what the product requires there, then 'apex ecosystem validate' gates it."
                )
            } else if !loaded.report.gateFailures.isEmpty {
                terminal.note(
                    "\(loaded.report.gateFailures.count) declaration(s) would fail 'apex ecosystem validate'. Inspection does not judge, so this exited 0."
                )
            }
        }
        return .success
    }

    // MARK: ecosystem validate

    /// Judges the policy. Exits 1 on a missing required capability, a prohibited
    /// one, an unknown capability id, or a required capability APEX could not
    /// establish the absence of.
    func ecosystemValidate(path: String, options: EcosystemOptions) async throws -> ApexExitCode {
        var loaded = try loadEcosystem(path: path, options: options)
        guard loaded.policy != nil else {
            terminal.failure("no capability policy at \(CapabilityPolicy.defaultRelativePath)")
            terminal.writeError(
                "Write one, then run 'apex ecosystem validate'. The format is documented in Documentation/ecosystem/capability-policy.md."
            )
            terminal.writeError("Run 'apex ecosystem list' for the capabilities this build can detect, and 'apex ecosystem inspect' to see what is already declared in the project.")
            return .usageError
        }
        // A declaration APEX could not decide established nothing, so the run
        // is partial: an unreadable Info.plist must not make a prohibited
        // capability read as clean.
        let location = try ProjectLocation(path: path)
        loaded.report.evidence = try await stampedEnvelope(
            kind: .capability,
            location: location,
            configuration: try location.loadConfiguration(),
            policyID: Self.policyIdentity(loaded.policy),
            component: loaded.report.componentID,
            completion: loaded.report.indeterminateCount == 0 ? .complete : .partial
        )
        try emitEcosystem(
            try renderer(options).render(loaded.report, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        if !json, options.output == nil, loaded.report.indeterminateCount > 0 {
            terminal.note(
                "\(loaded.report.indeterminateCount) declaration(s) established nothing: an unknown capability id, or a scope APEX could not read in full. Those fail the gate rather than passing it."
            )
        }
        return loaded.report.exitCode
    }

    // MARK: intelligence

    /// Prints the declared models and everything APEX could and could not check
    /// about them. Exits 0: inspection does not judge.
    func intelligenceInspect(path: String, options: EcosystemOptions) async throws -> ApexExitCode {
        if options.showMetrics {
            if json {
                terminal.writeData(try ApexJSON.string(IntelligenceMetricCatalogue.all))
                return .success
            }
            terminal.write("Intelligence metric catalogue (\(IntelligenceMetricCatalogue.all.count))")
            terminal.write("")
            for descriptor in IntelligenceMetricCatalogue.all {
                terminal.write("  \(descriptor.id)")
                terminal.write("    \(descriptor.title)")
                terminal.write("    unit \(descriptor.unit.rawValue) · method \(descriptor.method.rawValue) · scope \(descriptor.scope.rawValue) · \(descriptor.preference.rawValue)")
                for limitation in descriptor.limitations {
                    terminal.write("    - \(limitation)")
                }
            }
            terminal.write("")
            terminal.note(
                "Every one of these is imported. APEX loads no model, runs no inference and measures nothing on a device, and there is deliberately no accuracy, precision or recall metric here."
            )
            return .success
        }

        let validation = try await loadIntelligence(path: path, options: options)
        try emitEcosystem(
            try renderer(options).render(validation, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        if !json, options.output == nil, validation.defectCount > 0 {
            terminal.note(
                "\(validation.defectCount) defect(s) would fail 'apex intelligence validate'. Inspection does not judge, so this exited 0."
            )
        }
        return .success
    }

    func intelligenceValidate(path: String, options: EcosystemOptions) async throws -> ApexExitCode {
        let validation = try await loadIntelligence(path: path, options: options)
        try emitEcosystem(
            try renderer(options).render(validation, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        if !json, options.output == nil, validation.incompletenessCount > 0 {
            terminal.note(
                "\(validation.incompletenessCount) declared detail(s) could not be checked. Those are not defects and they are not passes either."
            )
        }
        return validation.exitCode
    }

    // MARK: helpers

    private func style(_ options: EcosystemOptions) -> ReportRenderer.Style {
        ReportRenderer.Style(
            color: terminal.colorEnabled && options.output == nil,
            verbose: verbose
        )
    }

    private func renderer(_ options: EcosystemOptions) -> EcosystemRenderer {
        EcosystemRenderer(style: style(options))
    }

    struct LoadedEcosystem {
        var report: EcosystemReport
        var policy: CapabilityPolicy?
    }

    private func loadEcosystem(path: String, options: EcosystemOptions) throws -> LoadedEcosystem {
        let location = try ProjectLocation(path: path)
        let configuration = try location.loadConfiguration()
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let component = try resolveComponent(options.component, inventory: inventory)
        let policy = try CapabilityPolicy.load(projectRoot: location.root)

        var catalogue = CapabilityCatalogue.all
        if let platform = options.platform {
            catalogue = catalogue.filter { $0.platform == platform }
        }

        let files = ProjectFileReader(root: location.root)
        let detection = CapabilityDetector.detect(
            catalogue: catalogue,
            scope: CapabilityScope.make(inventory: inventory, component: component),
            files: files
        )
        let report = CapabilityPolicyEvaluator.report(
            projectName: configuration?.project.name ?? location.displayName,
            componentID: component?.id,
            policy: policy,
            policyPath: policy == nil ? nil : CapabilityPolicy.defaultRelativePath,
            detection: detection,
            catalogue: catalogue
        )
        return LoadedEcosystem(report: report, policy: policy)
    }

    private func loadIntelligence(path: String, options: EcosystemOptions) async throws -> IntelligenceValidation {
        let location = try ProjectLocation(path: path)
        let configuration = try location.loadConfiguration()
        guard let suite = try IntelligenceSuite.load(projectRoot: location.root) else {
            throw ApexError.invalidArgument(
                "no \(IntelligenceSuite.defaultRelativePath) in this project. Declare the models the product runs on a device there; the format is documented in Documentation/intelligence/model-evidence.md"
            )
        }
        let files = ProjectFileReader(root: location.root)
        return IntelligenceValidator.validate(
            suite: suite,
            projectName: configuration?.project.name ?? location.displayName,
            files: files,
            digests: await Self.digests(for: suite, files: files, root: location.root)
        )
    }

    /// Recomputes each declared artifact's SHA-256. `ApexEcosystem` cannot
    /// spawn a process, so the hashing happens here and the results are handed
    /// to the validator as values.
    ///
    /// The invocation is a fixed system tool with a fixed argument vector over
    /// a path the bounded reader already confined to the project root: no
    /// project file chooses what runs. A model with no declared digest is
    /// hashed anyway, so the record identifies the bytes that were inspected.
    static func digests(
        for suite: IntelligenceSuite,
        files: ProjectFileReader,
        root: URL
    ) async -> [String: ArtifactDigest] {
        let hasher = ArtifactHasher(runner: SystemProcessRunner(), workingDirectory: root.path)
        var result: [String: ArtifactDigest] = [:]
        for model in suite.models {
            let declaredPath = model.artifact.path
            guard result[declaredPath] == nil else { continue }
            guard let url = files.resolve(declaredPath) else {
                result[declaredPath] = .unavailable(
                    "the artifact path resolves outside the project root and was not read",
                    declared: model.artifact.declaredSHA256
                )
                continue
            }
            result[declaredPath] = await hasher.digest(of: url, declared: model.artifact.declaredSHA256)
        }
        return result
    }

    private func resolveComponent(
        _ id: String?,
        inventory: ProjectInventory
    ) throws -> ProjectComponent? {
        guard let id else { return nil }
        guard let component = inventory.components.first(where: { $0.id == id }) else {
            throw ApexError.invalidArgument(
                "no component '\(id)'. Run 'apex inspect' to list them"
            )
        }
        return component
    }

    private func emitEcosystem(_ rendered: String, to output: String?, label: String) throws {
        guard let output else {
            terminal.writeDocument(rendered)
            return
        }
        let url = URL(fileURLWithPath: output)
        try Data(rendered.utf8).write(to: url, options: .atomic)
        terminal.note("wrote \(label) report to \(url.path)")
    }
}
