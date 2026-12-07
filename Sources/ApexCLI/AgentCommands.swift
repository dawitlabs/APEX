import ApexAgent
import ApexCertification
import ApexCore
import ApexReporting
import Foundation

/// Reads newline-delimited messages from a file handle with a hard cap on how
/// much is held at once.
///
/// `readLine` would be shorter and would also read an unbounded line into
/// memory before anything could refuse it, which is the resource exhaustion the
/// server's own size gate exists to prevent. This reads fixed chunks, hands out
/// complete lines, and when the buffer passes the cap it hands out the
/// oversized line once — so the server answers with a refusal — and resumes at
/// the next delimiter.
struct BoundedLineReader {
    let handle: FileHandle
    let maximumLineBytes: Int
    private var buffer = Data()
    private var atEnd = false
    /// Set after an oversized line has been handed out: the rest of that line
    /// is dropped up to the next delimiter.
    ///
    /// Without this the remainder of a refused message is read as the next
    /// message, so one oversized request produces a refusal and then a parse
    /// error, and every later response is answered against the wrong request.
    /// APEX's own conformance client caught exactly that.
    private var discardingToDelimiter = false

    init(handle: FileHandle, maximumLineBytes: Int) {
        self.handle = handle
        self.maximumLineBytes = maximumLineBytes
    }

    mutating func next() -> String? {
        while true {
            if discardingToDelimiter {
                if let index = buffer.firstIndex(of: 0x0A) {
                    buffer = Data(buffer[buffer.index(after: index)...])
                    discardingToDelimiter = false
                } else {
                    buffer = Data()
                    if atEnd { return nil }
                    guard appendChunk() else { return nil }
                    continue
                }
            }
            if let index = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<index]
                buffer = Data(buffer[buffer.index(after: index)...])
                return String(decoding: line, as: UTF8.self)
            }
            if buffer.count > maximumLineBytes {
                // Hand the oversized prefix over so the server refuses it by
                // byte count, then drop the rest of that line.
                let line = buffer
                buffer = Data()
                discardingToDelimiter = true
                return String(decoding: line, as: UTF8.self)
            }
            if atEnd { break }
            guard appendChunk() else { break }
        }
        guard !buffer.isEmpty else { return nil }
        let line = buffer
        buffer = Data()
        return String(decoding: line, as: UTF8.self)
    }

    private mutating func appendChunk() -> Bool {
        let chunk = handle.availableData
        if chunk.isEmpty {
            atEnd = true
            return false
        }
        buffer.append(chunk)
        return true
    }
}

extension Commands {
    // MARK: shared composition

    /// What the agent layer needs from the parts of APEX it cannot link.
    static func agentServices(invocation: [String] = []) -> AgentServices {
        AgentServices(
            rules: Adapters.sentinel,
            host: Commands.hostCapability(),
            invocation: invocation
        )
    }

    static func agentScope(path: String) throws -> AgentScope {
        try AgentScope(root: try ProjectLocation(path: path).root)
    }

    // MARK: context

    struct ContextOptions {
        var format: ReportFormat
        var output: String?
        var focus: String?
        var component: String?
        var maxBytes: Int?
        var stage: String?
    }

    func context(path: String, options: ContextOptions) throws -> ApexExitCode {
        let scope = try Self.agentScope(path: path)
        var engineOptions = ContextEngine.Options()
        if let focus = options.focus { engineOptions.focus = try ContextFocus.parse(focus) }
        engineOptions.componentID = options.component
        if let maxBytes = options.maxBytes {
            guard maxBytes >= 512 else {
                throw ApexError.invalidArgument("--max-bytes must be at least 512; a smaller budget cannot hold the evidence that may not be dropped")
            }
            engineOptions.byteBudget = min(maxBytes, scope.limits.maximumContextBytes)
        }
        if let stage = options.stage { engineOptions.stage = try ReleaseStage.parse(stage) }

        let document = try ContextEngine(scope: scope, services: Self.agentServices())
            .build(options: engineOptions)

        let format = json ? ReportFormat.json : options.format
        let rendered: String
        switch format {
        case .json:
            rendered = try ApexJSON.string(document)
        default:
            rendered = AgentRenderer.context(document, verbose: verbose)
        }
        if let output = options.output {
            try Data(rendered.utf8).write(to: URL(fileURLWithPath: output), options: .atomic)
            terminal.note("wrote the context document to \(output)")
        } else {
            terminal.writeDocument(rendered)
        }
        return .success
    }

    // MARK: checkpoint

    struct CheckpointOptions {
        var format: ReportFormat
        var objective: String?
        var completed: [String]
        var decisions: [String]
        var next: String?
        var uncommitted: Int?
        var stage: String?
    }

    func checkpointCreate(path: String, options: CheckpointOptions) throws -> ApexExitCode {
        let scope = try Self.agentScope(path: path)
        var engineOptions = ContextEngine.Options()
        if let stage = options.stage { engineOptions.stage = try ReleaseStage.parse(stage) }
        // The budget is the maximum: a checkpoint derives from the whole
        // picture, and trimming the context before summarizing it would drop
        // evidence the checkpoint is meant to carry forward.
        engineOptions.byteBudget = scope.limits.maximumContextBytes
        let document = try ContextEngine(scope: scope, services: Self.agentServices())
            .build(options: engineOptions)

        let checkpoint = CheckpointBuilder(context: document).build(
            objective: options.objective,
            completed: options.completed,
            ownerDecisions: options.decisions,
            nextAction: options.next,
            uncommittedPathCount: options.uncommitted
        )
        let store = CheckpointStore(projectRoot: scope.root)
        let previousExisted = store.exists
        let url = try store.save(checkpoint)

        if json || options.format == .json {
            terminal.writeData(try ApexJSON.string(checkpoint))
        } else {
            terminal.writeDocument(AgentRenderer.checkpoint(checkpoint))
        }
        terminal.note("wrote \(scope.relativePath(of: url))")
        if previousExisted {
            terminal.note("the checkpoint it replaced is beside it as checkpoint.previous.json")
        }
        return .success
    }

    func checkpointInspect(path: String, options: CheckpointOptions) throws -> ApexExitCode {
        let scope = try Self.agentScope(path: path)
        let store = CheckpointStore(projectRoot: scope.root)
        guard let checkpoint = try store.load() else {
            terminal.failure("no checkpoint at \(Checkpoint.defaultRelativePath)")
            terminal.writeError("Write one with 'apex checkpoint create --objective \"…\"'.")
            return .usageError
        }
        if json || options.format == .json {
            terminal.writeData(try ApexJSON.string(checkpoint))
        } else {
            terminal.writeDocument(AgentRenderer.checkpoint(checkpoint))
        }
        return .success
    }

    // MARK: mcp

    struct MCPOptions {
        var format: ReportFormat
    }

    /// The stdio transport.
    ///
    /// Standard output carries protocol messages and nothing else: no banner,
    /// no progress, no colour. Every diagnostic goes to standard error, which
    /// the specification allows a server to write freely. The loop ends when
    /// standard input reaches end of file, which is how a client shuts a stdio
    /// server down.
    func mcpServe(path: String) throws -> ApexExitCode {
        let scope = try Self.agentScope(path: path)
        let services = Self.agentServices(invocation: ["apex", "mcp", "serve", path])
        let server = MCPServer(scope: scope, catalogue: .standard, services: services)

        let output = FileHandle.standardOutput
        let errors = FileHandle.standardError
        func emitDiagnostics() {
            for line in server.takeDiagnostics() {
                errors.write(Data(("apex mcp: " + line + "\n").utf8))
            }
        }
        errors.write(Data("apex mcp: serving \(Apex.version) over stdio, revisions \(MCPRevision.supported.joined(separator: ", "))\n".utf8))

        var reader = BoundedLineReader(handle: FileHandle.standardInput, maximumLineBytes: scope.limits.maximumRequestBytes)
        while let line = reader.next() {
            guard let response = server.respond(to: line) else {
                emitDiagnostics()
                continue
            }
            do {
                output.write(Data((try response.line() + "\n").utf8))
            } catch {
                // A response that cannot be framed is a defect in APEX, and the
                // stream must not be left desynchronised: the client is told
                // in-band, on the protocol's own error shape.
                let fallback = MCPResponse.error(
                    id: .null,
                    code: .internalError,
                    message: "APEX could not frame its own response"
                )
                if let text = try? fallback.line() {
                    output.write(Data((text + "\n").utf8))
                }
            }
            emitDiagnostics()
        }
        emitDiagnostics()
        errors.write(Data("apex mcp: standard input closed after \(server.toolCallCount) tool calls; exiting\n".utf8))
        return .success
    }

    func mcpTools(options: MCPOptions) throws -> ApexExitCode {
        let catalogue = AgentToolCatalogue.standard
        if json || options.format == .json {
            terminal.writeData(try JSONValue.object([
                "protocolRevisionsSupported": .strings(MCPRevision.supported),
                "protocolRevisionsUnsupported": .strings(MCPRevision.knownUnsupported),
                "tools": .array(catalogue.tools.map(\.descriptor)),
            ]).compactLine())
            return .success
        }
        terminal.write("MCP tools (\(catalogue.tools.count)), revisions \(MCPRevision.supported.joined(separator: ", "))")
        terminal.write("")
        for tool in catalogue.tools {
            terminal.write("  \(tool.name)")
            terminal.write("    \(tool.title) — read-only: \(tool.readOnly)")
            if verbose {
                for limitation in tool.limitations {
                    terminal.write("    limitation: \(limitation)")
                }
            }
        }
        terminal.write("")
        terminal.note("every tool is read-only and confined to the project root the server is started with")
        return .success
    }

    // MARK: agent

    struct AgentOptions {
        var format: ReportFormat
        var claude: Bool
        var codex: Bool
        var scope: String?
        var dryRun: Bool
        var skillsDirectory: String?
        var home: String?
        var command: String?
    }

    func clients(_ options: AgentOptions) throws -> [AgentClient] {
        if options.claude, options.codex { return AgentClient.allCases }
        if options.claude { return [.claude] }
        if options.codex { return [.codex] }
        throw ApexError.invalidArgument(
            "name the client: --claude, --codex, or both. APEX does not guess which coding agent you use."
        )
    }

    func installer(path: String, options: AgentOptions) throws -> AgentInstaller {
        let location = try ProjectLocation(path: path)
        let environment = ProcessInfo.processInfo.environment
        guard let homePath = options.home ?? environment["HOME"], !homePath.isEmpty else {
            throw ApexError.invalidArgument("no HOME in the environment; pass --home <directory>")
        }
        let home = URL(fileURLWithPath: homePath, isDirectory: true)
        let codexHome = environment["CODEX_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }

        let skillsRoot = try Self.resolveSkills(explicit: options.skillsDirectory, projectRoot: location.root)
        let command = (options.command?.split(separator: " ").map(String.init))
            ?? ["apex", "mcp", "serve"]
        return AgentInstaller(
            projectRoot: location.root,
            home: home,
            codexHome: codexHome,
            serverCommand: command,
            skills: try SkillSource.read(directory: skillsRoot)
        )
    }

    /// Where the canonical skills live.
    ///
    /// A skill is one file on disk, written once and installed into whichever
    /// client the operator uses; nothing is embedded in the binary, because a
    /// copy compiled into the executable is a second canonical source that
    /// drifts from the first.
    static func resolveSkills(explicit: String?, projectRoot: URL) throws -> URL {
        if let explicit {
            let url = URL(fileURLWithPath: explicit, isDirectory: true)
            guard FileManager.default.directoryExists(url) else {
                throw ApexError.pathNotFound(explicit)
            }
            return url
        }
        let candidates = [
            projectRoot.appendingPathComponent("Skills", isDirectory: true),
            URL(fileURLWithPath: CommandLine.arguments.first ?? "apex")
                .deletingLastPathComponent()
                .appendingPathComponent("Skills", isDirectory: true),
        ]
        for candidate in candidates where FileManager.default.directoryExists(candidate) {
            return candidate
        }
        throw ApexError.invalidArgument(
            "no Skills directory found beside the project or the binary; pass --skills <directory>"
        )
    }

    func agentInstall(path: String, options: AgentOptions) throws -> ApexExitCode {
        let installer = try installer(path: path, options: options)
        let scope = try InstallScope.parse(options.scope ?? InstallScope.project.rawValue)
        var plans: [InstallPlan] = []
        var applied: [AgentInstaller.ApplyResult] = []

        for client in try clients(options) {
            let plan = try installer.plan(client: client, scope: scope)
            plans.append(plan)
            if !options.dryRun, plan.conflicts.isEmpty {
                applied.append(try installer.apply(plan))
            }
        }

        if json || options.format == .json {
            terminal.writeData(try JSONValue.object([
                "dryRun": .bool(options.dryRun),
                "scope": .string(scope.rawValue),
                "plans": .array(plans.map(AgentRenderer.planValue)),
                "applied": .array(applied.map { .strings($0.written) }),
            ]).compactLine())
        } else {
            terminal.writeDocument(AgentRenderer.plans(plans, dryRun: options.dryRun, scope: scope))
        }

        let conflicts = plans.flatMap(\.conflicts)
        if !conflicts.isEmpty {
            terminal.failure("\(conflicts.count) files were left exactly as they are; nothing was installed for the clients they belong to")
            terminal.writeError("Move each aside, or edit it yourself, then run install again.")
            return .usageError
        }
        if options.dryRun {
            terminal.note("--dry-run: nothing was written")
        }
        return .success
    }

    func agentUninstall(path: String, options: AgentOptions) throws -> ApexExitCode {
        let installer = try installer(path: path, options: options)
        let scope = try InstallScope.parse(options.scope ?? InstallScope.project.rawValue)
        var results: [(AgentClient, AgentInstaller.UninstallResult)] = []
        for client in try clients(options) {
            results.append((client, try installer.uninstall(client: client, scope: scope, dryRun: options.dryRun)))
        }
        if json || options.format == .json {
            terminal.writeData(try JSONValue.object([
                "dryRun": .bool(options.dryRun),
                "results": .array(results.map { client, result in
                    .object([
                        "client": .string(client.rawValue),
                        "removed": .strings(result.removed),
                        "blocksRemoved": .strings(result.blocksRemoved),
                        "preserved": .array(result.preserved.map {
                            .object(["path": .string($0.path), "reason": .string($0.reason)])
                        }),
                        "notRecorded": .bool(result.notRecorded),
                    ])
                }),
            ]).compactLine())
            return .success
        }
        for (client, result) in results {
            terminal.write("\(client.displayName)")
            if result.notRecorded {
                terminal.write("  nothing recorded for this client at \(scope.rawValue) scope")
                continue
            }
            for path in result.removed { terminal.write("  removed      \(path)") }
            for path in result.blocksRemoved { terminal.write("  took out of  \(path)") }
            for entry in result.preserved {
                terminal.write("  PRESERVED    \(entry.path): \(entry.reason)")
            }
        }
        if options.dryRun { terminal.note("--dry-run: nothing was removed") }
        return .success
    }

    func agentStatus(path: String, options: AgentOptions) throws -> ApexExitCode {
        let installer = try installer(path: path, options: options)
        let entries = try installer.status()
        if json || options.format == .json {
            terminal.writeData(try JSONValue.object([
                "installations": .array(entries.map {
                    .object([
                        "client": .string($0.client.rawValue),
                        "scope": .string($0.scope.rawValue),
                        "path": .string($0.path),
                        "kind": .string($0.kind),
                        "state": .string($0.state),
                    ])
                }),
            ]).compactLine())
            return .success
        }
        guard !entries.isEmpty else {
            terminal.write("No APEX agent integration recorded for this project.")
            terminal.note("Install one with 'apex agent install --claude' or '--codex'.")
            return .success
        }
        terminal.write("Recorded agent integrations (\(entries.count) files)")
        terminal.write("")
        for entry in entries {
            terminal.write("  \(entry.state.padding(toLength: 13, withPad: " ", startingAt: 0)) \(entry.client.rawValue)/\(entry.scope.rawValue)  \(entry.path)")
        }
        let modified = entries.filter { $0.state == "modified" }
        if !modified.isEmpty {
            terminal.write("")
            terminal.note("\(modified.count) files have been edited since APEX wrote them; uninstall will preserve them")
        }
        return .success
    }

    func agentDoctor(path: String, options: AgentOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        var findings: [(String, String, String)] = []

        // The skills source, read exactly as the installer would read it.
        let skillsRoot = try? Self.resolveSkills(explicit: options.skillsDirectory, projectRoot: location.root)
        if let skillsRoot {
            do {
                let skills = try SkillSource.read(directory: skillsRoot)
                findings.append(("skills", "ok", "\(skills.count) skills, each declaring a name matching its directory and a description"))
            } catch let error as ApexError {
                findings.append(("skills", "invalid", error.description))
            }
        } else {
            findings.append(("skills", "missing", "no Skills directory beside the project or the binary; pass --skills"))
        }

        // Each client's binary, resolved against PATH. A lookup, not an
        // execution: APEX does not run another agent's CLI to find out it is
        // there, and a version it did not read is a version it does not state.
        for (name, executable) in [("claude-code", "claude"), ("codex", "codex")] {
            if let resolved = SystemProcessRunner.resolve(executable: executable) {
                findings.append((name, "present", "\(executable) resolves to \(resolved); its version was not read, because reading it means running it"))
            } else {
                findings.append((name, "not-on-path", "\(executable) is not on PATH, so APEX cannot tell whether it is installed"))
            }
        }

        let command = (options.command?.split(separator: " ").map(String.init)) ?? ["apex", "mcp", "serve"]
        if let first = command.first {
            if first.contains("/") {
                findings.append(("server-command", FileManager.default.isExecutableFile(atPath: first) ? "ok" : "not-executable", first))
            } else if let resolved = SystemProcessRunner.resolve(executable: first) {
                findings.append(("server-command", "ok", "\(first) resolves to \(resolved)"))
            } else {
                findings.append(("server-command", "unresolvable", "'\(first)' is not on PATH; pass --command with an absolute path, or install apex on PATH"))
            }
        }

        // Where each client would read from, and whether something is there.
        if let installer = try? installer(path: path, options: options) {
            for client in AgentClient.allCases {
                for scope in InstallScope.allCases {
                    let directory = installer.skillsDirectory(client, scope)
                    let present = FileManager.default.directoryExists(directory)
                    findings.append((
                        "\(client.rawValue)/\(scope.rawValue)",
                        present ? "present" : "absent",
                        installer.label(directory)
                    ))
                }
            }
        }

        if json || options.format == .json {
            terminal.writeData(try JSONValue.object([
                "checks": .array(findings.map {
                    .object(["name": .string($0.0), "state": .string($0.1), "detail": .string($0.2)])
                }),
            ]).compactLine())
        } else {
            terminal.write("apex agent doctor")
            terminal.write("")
            for (name, state, detail) in findings {
                terminal.write("  \(name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(state.padding(toLength: 14, withPad: " ", startingAt: 0)) \(detail)")
            }
            terminal.write("")
            terminal.note("a present directory is not a working integration: run 'apex agent status' for what APEX installed, and the client's own command to confirm it connects")
        }
        let blocking = findings.filter { $0.1 == "invalid" || $0.1 == "missing" || $0.1 == "unresolvable" || $0.1 == "not-executable" }
        return blocking.isEmpty ? .success : .infrastructureError
    }
}
