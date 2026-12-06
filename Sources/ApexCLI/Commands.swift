import ApexCore
import ApexDiscovery
import ApexReporting
import ApexVerification
import Foundation

/// The command implementations. Argument handling stays in ApexMain and
/// CommandLineInput; everything here works on validated values.
struct Commands {
    let terminal: Terminal
    let json: Bool
    let verbose: Bool

    // MARK: init

    func initialize(path: String, name: String?, force: Bool) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let configurationPath = location.configurationFile

        if FileManager.default.fileExists(atPath: configurationPath.path) {
            // Decoding first means an unsupported or corrupt file is reported
            // rather than quietly replaced.
            let existing = try location.loadConfiguration()
            guard force else {
                terminal.write("APEX configuration already present at \(relative(configurationPath, location)); left unchanged.")
                terminal.note("Pass --force to replace it.")
                if json, let existing { terminal.writeData(try ApexJSON.string(existing)) }
                return .success
            }
        }

        var configuration = ApexConfiguration.makeDefault(projectName: name ?? location.displayName)
        // Read-only discovery: it walks the filesystem and parses nothing it
        // would have to execute. Detecting an ecosystem authorizes no
        // execution, so every default check leaves the project's code unrun.
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        configuration.verification.checks = Adapters.registry.defaultChecks(for: inventory)
        configuration = try configuration.validated()
        try FileManager.default.createDirectory(at: location.apexDirectory, withIntermediateDirectories: true)
        try configuration.encoded().write(to: configurationPath, options: .atomic)

        if json {
            terminal.writeData(try ApexJSON.string(configuration))
        } else {
            let ecosystems = Set(inventory.components.compactMap(\.ecosystem)).map(\.rawValue).sorted()
            terminal.write("Wrote \(relative(configurationPath, location))")
            terminal.write("  project:       \(configuration.project.name)")
            terminal.write("  schema:        \(configuration.schemaVersion)")
            terminal.write("  components:    \(inventory.components.count)")
            terminal.write("  ecosystems:    \(ecosystems.isEmpty ? "none detected" : ecosystems.joined(separator: ", "))")
            terminal.write("  checks:        \(configuration.verification.checks.isEmpty ? "none" : configuration.verification.checks.joined(separator: ", "))")
            terminal.write("  build allowed: \(configuration.verification.allowBuildExecution)")
            terminal.write("  tests allowed: \(configuration.verification.allowTestExecution)")
            terminal.write("")
            if configuration.verification.checks.isEmpty {
                terminal.note("No ecosystem APEX has an adapter for was discovered, so no check was recorded rather than one guessed.")
                terminal.note("Run 'apex inspect' to see what discovery found, then name checks in verification.checks.")
            } else {
                terminal.write("Checks were chosen from the ecosystems discovery observed. Each one runs none of this project's own code.")
            }
            terminal.write("Executing this project's manifest, build or tests is off by default.")
            terminal.write("Authorize per run with --allow-build / --allow-test, or edit the configuration.")
        }
        return .success
    }

    // MARK: doctor

    struct DoctorOptions {
        var require: [String]?
    }

    func doctor(path: String, options: DoctorOptions) async throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        // A configuration APEX cannot read is reported, not stepped over: with
        // it silently nil, doctor describes an unconfigured project and the
        // image digest pin stops being checked at all.
        var configurationError: String?
        var configuration: ApexConfiguration?
        do {
            configuration = try location.loadConfiguration()
        } catch {
            configurationError = "\(error)"
        }
        let inventory = try? ProjectScanner(location: location, configuration: configuration).scan()
        let probe = EnvironmentProbe(redactor: Redactor(projectRoot: location.root.path))
        let report = await probe.run(
            configuration: configuration,
            workingDirectory: location.root.path,
            inventory: inventory
        )

        let required = options.require ?? configuration?.verification.requiredCapabilities ?? []
        let unmet = report.unmetRequirements(required)

        if json {
            terminal.writeData(try ApexJSON.string(report))
            if configurationError != nil { return .infrastructureError }
            return unmet.isEmpty ? .success : .infrastructureError
        }

        if let configurationError {
            terminal.failure("\(relative(location.configurationFile, location)) could not be read: \(configurationError)")
            terminal.note("Everything below was probed with no configuration, so any configured image, required capability or check list was not applied.")
        }
        terminal.write("APEX \(Apex.version) — environment")
        terminal.write("  os:           \(report.operatingSystem)")
        terminal.write("  version:      \(report.operatingSystemVersion)")
        terminal.write("  architecture: \(report.architecture)")
        terminal.write("")
        terminal.write("Capabilities")
        let width = report.capabilities.map(\.id.count).max() ?? 10
        for capability in report.capabilities {
            let id = capability.id.padded(to: width)
            let state = capability.state.rawValue.padded(to: 22)
            terminal.write("  \(id)  \(state)\(capability.detail ?? "")")
            if verbose {
                if let path = capability.path { terminal.write("  \(String(repeating: " ", count: width))  path: \(path)") }
                for note in capability.notes { terminal.write("  \(String(repeating: " ", count: width))  \(note)") }
            }
        }
        terminal.write("")
        terminal.write("Apple-platform verification available: \(report.appleVerificationAvailable ? "yes" : "no")")
        for note in report.notes { terminal.write("  \(note)") }

        if !required.isEmpty {
            terminal.write("")
            terminal.write("Required capabilities (\(required.count))")
            for id in required {
                let state = report.capability(id)?.state.rawValue ?? "not probed"
                let verdict = report.capability(id)?.state == .available ? "ok" : "MISSING"
                terminal.write("  \(id.padded(to: width))  \(state.padded(to: 22))\(verdict)")
            }
        }
        if !verbose {
            terminal.write("")
            terminal.note("Run with --verbose for resolved paths and per-capability notes.")
        }
        if !unmet.isEmpty {
            terminal.failure("\(unmet.count) required capability\(unmet.count == 1 ? " is" : "s are") not available: \(unmet.map(\.id).joined(separator: ", "))")
            return .infrastructureError
        }
        return configurationError == nil ? .success : .infrastructureError
    }

    // MARK: inspect

    struct InspectOptions {
        var limit: Int?
        var ecosystem: Ecosystem?
        var component: String?
    }

    func inspect(path: String, options: InspectOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let configuration = try location.loadConfiguration()
        let full = try ProjectScanner(location: location, configuration: configuration).scan()
        let inventory = try Self.filter(full, ecosystem: options.ecosystem, component: options.component)

        if json {
            terminal.writeData(try ApexJSON.string(inventory))
            return .success
        }

        terminal.write("APEX \(Apex.version) — inventory of \(inventory.projectName)")
        terminal.write("  root:  \(inventory.projectRoot)")
        terminal.write("  kinds: \(inventory.detectedKinds.map(\.rawValue).joined(separator: ", "))")
        if let git = inventory.git {
            terminal.write("  git:   \(git.branch ?? "detached") @ \(git.headRevision?.prefix(12) ?? "unknown")")
        }
        if let ecosystem = options.ecosystem {
            terminal.write("  filter: ecosystem = \(ecosystem.rawValue)")
        }
        if let component = options.component {
            terminal.write("  filter: component = \(component)")
        }
        terminal.write("")
        terminal.write("Observed")
        terminal.write("  manifests:            \(inventory.manifests.count)")
        terminal.write("  lockfiles:            \(inventory.lockfiles.count)")
        terminal.write("  gradle wrappers:      \(inventory.gradleWrappers.count)")
        terminal.write("")
        terminal.write("Components (\(inventory.components.count))")
        if inventory.components.isEmpty {
            terminal.write("  none detected: no manifest declares a component root here")
        }
        for component in inventory.components {
            terminal.write("  \(component.id)")
            terminal.write("    classification: \(component.classification.rawValue)")
            terminal.write("    ecosystem:      \(component.ecosystem?.rawValue ?? "none (no APEX adapter)")")
            terminal.write("    build systems:  \(component.buildSystems.map(\.rawValue).joined(separator: ", "))")
            terminal.write("    languages:      \(component.languages.isEmpty ? "none" : component.languages.map(\.rawValue).joined(separator: ", "))")
            terminal.write("    platforms:      \(component.targetPlatforms.map(\.rawValue).joined(separator: ", "))")
            terminal.write("    sources:        \(component.sourceCounts.production) production, \(component.sourceCounts.test) test, \(component.sourceCounts.unclassified) unclassified")
            if verbose {
                for evidence in component.evidence {
                    terminal.write("    \(evidence.basis.rawValue): \(evidence.detail)\(evidence.path.map { " (\($0))" } ?? "")")
                }
            }
        }
        terminal.write("")
        terminal.write("Inferred classification")
        terminal.write("  production sources:   \(inventory.productionSources.count)")
        terminal.write("  test sources (files): \(inventory.testSources.count)")
        terminal.write("  unclassified sources: \(inventory.unclassifiedSources.count)")
        let byLanguage = inventory.sourceCountsByLanguage
        if !byLanguage.isEmpty {
            terminal.write("  by language:          \(byLanguage.keys.sorted().map { "\($0): \(byLanguage[$0] ?? 0)" }.joined(separator: ", "))")
        }
        terminal.write("")

        let show = options.limit ?? (verbose ? Int.max : 10)
        emit("Manifests", inventory.manifests.map(\.path), limit: show)
        emit("Lockfiles", inventory.lockfiles.map(\.path), limit: show)
        emit("Gradle wrappers", inventory.gradleWrappers.map { "\($0.propertiesPath) → \($0.distributionURL ?? "no distributionUrl")" }, limit: show)
        emit("Production sources", inventory.productionSources.map { "\($0.path) [\($0.language.rawValue)]" }, limit: show)
        emit("Test sources", inventory.testSources.map { "\($0.path) [\($0.language.rawValue)]" }, limit: show)
        emit("Unclassified sources", inventory.unclassifiedSources.map { "\($0.path) [\($0.language.rawValue)]" }, limit: show)
        emit("Excluded directories", inventory.excludedDirectories, limit: show)
        emit("Symlinks not followed", inventory.symlinksNotFollowed, limit: show)
        emit("Unreadable paths", inventory.unreadablePaths, limit: show)

        terminal.write("Notes")
        for note in inventory.notes { terminal.write("  - \(note)") }
        if inventory.truncated {
            terminal.write("")
            terminal.failure("the inventory is incomplete: discovery.maximumFileCount was reached")
        }
        return .success
    }

    /// Narrows an inventory to one ecosystem or one component. Sources follow
    /// their component, so a filtered inventory never double-counts and never
    /// shows a file under a component it does not belong to.
    static func filter(_ inventory: ProjectInventory, ecosystem: Ecosystem?, component componentID: String?) throws -> ProjectInventory {
        guard ecosystem != nil || componentID != nil else { return inventory }
        var components = inventory.components
        if let ecosystem {
            components = components.filter { $0.ecosystem == ecosystem }
        }
        if let componentID {
            guard inventory.component(id: componentID) != nil else {
                throw ApexError.invalidArgument(
                    inventory.components.isEmpty
                        ? "no component '\(componentID)': this project has no detected components"
                        : "no component '\(componentID)'. Detected: \(inventory.components.map(\.id).joined(separator: ", "))"
                )
            }
            components = components.filter { $0.id == componentID }
        }
        let ids = Set(components.map(\.id))
        var filtered = inventory
        filtered.components = components
        filtered.detectedKinds = Array(Set(components.map(\.classification))).sorted { $0.rawValue < $1.rawValue }
        filtered.productionSources = inventory.productionSources.filter { $0.componentID.map(ids.contains) ?? false }
        filtered.testSources = inventory.testSources.filter { $0.componentID.map(ids.contains) ?? false }
        filtered.unclassifiedSources = inventory.unclassifiedSources.filter { $0.componentID.map(ids.contains) ?? false }
        filtered.notes = inventory.notes + ["This inventory was filtered; files belonging to other components are not shown or counted."]
        return filtered
    }

    private func emit(_ title: String, _ paths: [String], limit: Int) {
        guard !paths.isEmpty else { return }
        terminal.write("\(title) (\(paths.count))")
        for path in paths.prefix(limit) { terminal.write("  \(path)") }
        if paths.count > limit { terminal.write("  … \(paths.count - limit) more") }
        terminal.write("")
    }

    // MARK: verify

    struct VerifyOptions {
        var checks: [String]?
        var allowBuild: Bool
        var allowTest: Bool
        var allowManifest: Bool
        var timeout: Int?
        var save: Bool
        var ecosystem: Ecosystem?
        var component: String?
        var allComponents: Bool
    }

    func verify(path: String, options: VerifyOptions) async throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        var configuration: ApexConfiguration
        let loadedFromDisk = try location.loadConfiguration()
        configuration = loadedFromDisk ?? ApexConfiguration.makeDefault(projectName: location.displayName)

        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        if loadedFromDisk == nil {
            // The same ecosystem-aware defaults 'apex init' would record, so an
            // unconfigured Kotlin project is not offered a Swift check list.
            configuration.verification.checks = Adapters.registry.defaultChecks(for: inventory)
            let checks = configuration.verification.checks
            terminal.note("No .apex/config.json found; using defaults for the ecosystems discovered: \(checks.isEmpty ? "no adapter matched, so no check" : checks.joined(separator: ", ")). Run 'apex init' to record them.")
        }
        let environment = await EnvironmentProbe(redactor: Redactor(projectRoot: location.root.path))
            .run(configuration: configuration, workingDirectory: location.root.path, inventory: inventory)

        let runID = UUID().uuidString
        let runStartedAt = Date()
        // Outside the project: APEX does not write into what it inspects. The
        // only files it leaves in a project are the evidence the owner asked
        // for under reporting.evidenceDirectory.
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("apex-\(runID.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let captureDirectory = location.evidenceDirectory(for: configuration)
            .appendingPathComponent("logs/\(runID.prefix(8))", isDirectory: true)

        let selection = Self.selection(options: options, configuration: configuration)
        let engine = VerificationEngine(registry: Adapters.registry)
        let request = VerificationEngine.Request(
            location: location,
            configuration: configuration,
            inventory: inventory,
            requestedChecks: options.checks,
            selection: selection,
            authorization: ExecutionAuthorization(
                manifest: options.allowManifest,
                build: options.allowBuild,
                test: options.allowTest
            ),
            timeout: TimeInterval(options.timeout ?? configuration.verification.timeoutSeconds),
            scratchDirectory: scratch,
            captureDirectory: options.save ? captureDirectory : nil,
            environment: environment,
            runStartedAt: runStartedAt
        )

        // Validate the selection before anything runs, so a typo costs nothing.
        let selected = try engine.resolveCheckIDs(
            requested: options.checks,
            configured: configuration.verification.checks
        )
        let scopes = try VerificationEngine.resolveComponents(selection: selection, inventory: inventory)
        if !json {
            let scopeText = scopes.compactMap { $0?.id }.joined(separator: ", ")
            terminal.write("Running \(selected.count) check\(selected.count == 1 ? "" : "s"): \(selected.joined(separator: ", "))")
            terminal.write("Scope: \(scopeText.isEmpty ? "the project root (no component detected)" : scopeText)")
        }

        let checks = try await engine.run(request)
        let redactor = Redactor(projectRoot: location.root.path, enabled: configuration.reporting.portablePaths)
        let bundle = EvidenceBundle(
            runID: runID,
            generatedAt: Date(),
            projectName: configuration.project.name,
            projectRoot: redactor.portablePath(location.root.path),
            hostPlatform: environment.operatingSystem,
            hostArchitecture: environment.architecture,
            checks: checks,
            inventory: inventory.summary,
            capabilities: environment.capabilities.map(\.summary)
        )
        let record = RunRecord(evidence: bundle, inventory: inventory, environment: environment)

        if options.save {
            let url = try EvidenceStore(directory: location.evidenceDirectory(for: configuration)).save(record)
            if !json { terminal.note("evidence: \(redactor.portablePath(url.path))") }
        }

        let renderer = ReportRenderer(style: .init(color: terminal.colorEnabled, verbose: verbose))
        if json {
            terminal.writeData(try renderer.json(record))
        } else {
            terminal.write("")
            terminal.writeDocument(renderer.terminal(record))
        }
        return bundle.exitCode
    }

    static func selection(options: VerifyOptions, configuration: ApexConfiguration) -> ComponentSelection {
        if let component = options.component { return .component(component) }
        if let ecosystem = options.ecosystem { return .ecosystem(ecosystem) }
        if options.allComponents { return .allComponents }
        if let configured = configuration.verification.ecosystems, configured.count == 1,
           let ecosystem = try? Ecosystem.parse(configured[0]) {
            return .ecosystem(ecosystem)
        }
        if configuration.verification.components?.isEmpty == false { return .allComponents }
        return .automatic
    }

    // MARK: report

    struct ReportOptions {
        var format: ReportFormat
        var output: String?
        var run: String?
        var list: Bool
    }

    func report(path: String, options: ReportOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let configuration = try? location.loadConfiguration()
        let store = EvidenceStore(directory: location.evidenceDirectory(for: configuration ?? nil))

        if options.list {
            let files = store.runFiles()
            guard !files.isEmpty else {
                throw ApexError.noEvidence(store.directory.path)
            }
            if json {
                terminal.writeData(try ApexJSON.string(files.map(\.lastPathComponent)))
            } else {
                terminal.write("Run records in \(relative(store.directory, location)) (\(files.count))")
                for file in files { terminal.write("  \(file.lastPathComponent)") }
            }
            return .success
        }

        let record: RunRecord
        if let run = options.run {
            record = try store.load(at: URL(fileURLWithPath: run))
        } else {
            record = try store.loadLatest().record
        }

        let renderer = ReportRenderer(style: .init(
            color: options.output == nil ? terminal.colorEnabled : false,
            verbose: verbose
        ))
        let rendered = try renderer.render(record, as: options.format)

        if let output = options.output {
            let url = URL(fileURLWithPath: output)
            try Data(rendered.utf8).write(to: url, options: .atomic)
            terminal.note("wrote \(options.format.rawValue) report to \(url.path)")
        } else {
            terminal.writeDocument(rendered)
        }
        return record.evidence.exitCode
    }

    // MARK: diff

    struct DiffOptions {
        var baseline: String
        var current: String?
    }

    func diff(path: String, options: DiffOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let configuration = try? location.loadConfiguration()
        let store = EvidenceStore(directory: location.evidenceDirectory(for: configuration ?? nil))

        let baseline = try store.load(at: URL(fileURLWithPath: options.baseline))
        let current: RunRecord
        if let currentPath = options.current {
            current = try store.load(at: URL(fileURLWithPath: currentPath))
        } else {
            current = try store.loadLatest().record
        }

        let comparison = EvidenceDiff.compare(baseline: baseline, current: current)
        if json {
            terminal.writeData(try EvidenceDiff.json(comparison))
        } else {
            terminal.writeDocument(EvidenceDiff.terminal(comparison, color: terminal.colorEnabled))
        }
        return comparison.exitCode
    }

    // MARK: helpers

    private func relative(_ url: URL, _ location: ProjectLocation) -> String {
        let root = location.root.path
        if url.path.hasPrefix(root + "/") { return String(url.path.dropFirst(root.count + 1)) }
        return url.path
    }
}
