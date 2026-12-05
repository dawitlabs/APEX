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

        let configuration = try ApexConfiguration.makeDefault(
            projectName: name ?? location.displayName
        ).validated()
        try FileManager.default.createDirectory(at: location.apexDirectory, withIntermediateDirectories: true)
        try configuration.encoded().write(to: configurationPath, options: .atomic)

        if json {
            terminal.writeData(try ApexJSON.string(configuration))
        } else {
            terminal.write("Wrote \(relative(configurationPath, location))")
            terminal.write("  project:       \(configuration.project.name)")
            terminal.write("  checks:        \(configuration.verification.checks.joined(separator: ", "))")
            terminal.write("  build allowed: \(configuration.verification.allowBuildExecution)")
            terminal.write("  tests allowed: \(configuration.verification.allowTestExecution)")
            terminal.write("")
            terminal.write("Executing this project's manifest, build or tests is off by default.")
            terminal.write("Authorize per run with --allow-build / --allow-test, or edit the configuration.")
        }
        return .success
    }

    // MARK: doctor

    func doctor(path: String) async throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let configuration = try? location.loadConfiguration()
        let probe = EnvironmentProbe(redactor: Redactor(projectRoot: location.root.path))
        let report = await probe.run(configuration: configuration, workingDirectory: location.root.path)

        if json {
            terminal.writeData(try ApexJSON.string(report))
            return .success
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
        if !verbose {
            terminal.write("")
            terminal.note("Run with --verbose for resolved paths and per-capability notes.")
        }
        return .success
    }

    // MARK: inspect

    func inspect(path: String, limit: Int?) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let configuration = try location.loadConfiguration()
        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()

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
        terminal.write("")
        terminal.write("Observed")
        terminal.write("  manifests:            \(inventory.manifests.count)")
        terminal.write("  lockfiles:            \(inventory.lockfiles.count)")
        terminal.write("")
        terminal.write("Inferred classification")
        terminal.write("  production sources:   \(inventory.productionSources.count)")
        terminal.write("  test sources (files): \(inventory.testSources.count)")
        terminal.write("  unclassified sources: \(inventory.unclassifiedSources.count)")
        terminal.write("")

        let show = limit ?? (verbose ? Int.max : 10)
        emit("Manifests", inventory.manifests.map(\.path), limit: show)
        emit("Lockfiles", inventory.lockfiles.map(\.path), limit: show)
        emit("Production sources", inventory.productionSources.map(\.path), limit: show)
        emit("Test sources", inventory.testSources.map(\.path), limit: show)
        emit("Unclassified sources", inventory.unclassifiedSources.map(\.path), limit: show)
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
    }

    func verify(path: String, options: VerifyOptions) async throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        var configuration: ApexConfiguration
        if let loaded = try location.loadConfiguration() {
            configuration = loaded
        } else {
            configuration = ApexConfiguration.makeDefault(projectName: location.displayName)
            terminal.note("No .apex/config.json found; using built-in defaults. Run 'apex init' to record them.")
        }

        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let environment = await EnvironmentProbe(redactor: Redactor(projectRoot: location.root.path))
            .run(configuration: configuration, workingDirectory: location.root.path)

        let runID = UUID().uuidString
        let scratch = location.apexDirectory.appendingPathComponent("scratch", isDirectory: true)
        let captureDirectory = location.evidenceDirectory(for: configuration)
            .appendingPathComponent("logs/\(runID.prefix(8))", isDirectory: true)

        let request = VerificationEngine.Request(
            location: location,
            configuration: configuration,
            inventory: inventory,
            requestedChecks: options.checks,
            allowBuild: options.allowBuild,
            allowTest: options.allowTest,
            allowManifest: options.allowManifest,
            timeout: TimeInterval(options.timeout ?? configuration.verification.timeoutSeconds),
            scratchDirectory: scratch,
            captureDirectory: options.save ? captureDirectory : nil,
            environment: environment
        )

        // Validate the selection before anything runs, so a typo costs nothing.
        let selected = try VerificationEngine.resolveCheckIDs(
            requested: options.checks,
            configured: configuration.verification.checks
        )
        if !json {
            terminal.write("Running \(selected.count) check\(selected.count == 1 ? "" : "s"): \(selected.joined(separator: ", "))")
        }

        let checks = try await VerificationEngine().run(request)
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
            terminal.write(renderer.terminal(record))
        }
        return bundle.exitCode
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
        let store = EvidenceStore(directory: location.evidenceDirectory(for: configuration))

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
            terminal.writeData(rendered)
        }
        return record.evidence.exitCode
    }

    // MARK: helpers

    private func relative(_ url: URL, _ location: ProjectLocation) -> String {
        let root = location.root.path
        if url.path.hasPrefix(root + "/") { return String(url.path.dropFirst(root.count + 1)) }
        return url.path
    }
}
