import ApexCertification
import ApexCore
import ApexDesign
import ApexEcosystem
import ApexPerformance
import ApexReporting
import ApexSentinel
import Foundation

@main
struct ApexMain {
    private static let globalBooleans: Set<String> = ["help", "version", "json", "verbose", "quiet", "no-color"]
    private static let aliases = ["h": "help", "v": "verbose", "q": "quiet"]

    private static let commandBooleans: [String: Set<String>] = [
        "init": ["force"],
        "doctor": [],
        "inspect": [],
        "verify": ["allow-build", "allow-test", "allow-manifest", "no-save", "all-components"],
        "report": ["list"],
        "diff": [],
        "audit": ["no-baseline"],
        "rules": [],
        "baseline": ["force"],
        "benchmark": ["allow-benchmark-execution", "no-save", "force", "metrics", "shared-only"],
        "experience": ["no-save", "metrics", "invariants", "redact"],
        "design": ["preview", "pixel"],
        "ecosystem": [],
        "intelligence": ["metrics"],
        "evidence": [],
        "reliability": ["metrics", "invariants"],
        "network": ["metrics", "invariants", "redact"],
        "certify": ["save"],
        "context": [],
        "checkpoint": [],
        "mcp": [],
        "agent": ["claude", "codex", "dry-run"],
    ]

    private static let commandValues: [String: Set<String>] = [
        "init": ["name"],
        "doctor": ["require"],
        "inspect": ["limit", "ecosystem", "component"],
        "verify": ["checks", "timeout", "ecosystem", "component"],
        "report": ["format", "output", "run"],
        "diff": ["baseline", "current"],
        "audit": ["format", "output", "rule", "category", "ecosystem", "component", "fail-on", "baseline"],
        "rules": ["category", "ecosystem"],
        "baseline": ["note", "path"],
        "benchmark": [
            "benchmark", "warmup", "iterations", "timeout", "format", "output",
            "run", "baseline", "current", "file", "tool", "statistic", "tolerance",
        ],
        "experience": ["format", "output", "file", "producer", "scenarios", "events", "seed"],
        "design": [
            "format", "output", "file", "theme", "platform", "check", "target",
            "export-to", "baseline", "candidate", "foreground", "background",
            "review", "compare-with",
        ],
        "ecosystem": ["format", "output", "component", "platform", "capability"],
        "intelligence": ["format", "output"],
        "evidence": ["format", "output", "report", "component", "expect-digest"],
        "reliability": ["format", "output", "file", "producer"],
        "network": ["format", "output", "file", "producer", "fault", "seed"],
        "certify": [
            "format", "output", "stage", "candidate", "policy", "file",
            "expect-composition", "approved-framework", "audit-report",
            "performance-report",
            "design-report", "accessibility-report", "capability-report",
        ],
        "context": ["format", "output", "focus", "component", "max-bytes", "stage"],
        "checkpoint": ["format", "objective", "completed", "decision", "next", "uncommitted", "stage"],
        "mcp": ["format"],
        "agent": ["format", "scope", "skills", "home", "command"],
    ]

    /// Commands whose first positional is a subcommand rather than a path, so
    /// `apex rules explain supply.insecure-repository` is not read as a path.
    private static let subcommands: [String: Set<String>] = [
        "rules": ["list", "explain"],
        "baseline": ["create", "inspect"],
        "benchmark": ["list", "run", "import", "inspect", "compare", "gate", "accept"],
        "experience": ["contracts", "validate", "inspect", "measure", "accessibility", "synthesize"],
        "design": ["inspect", "tokens", "audit", "contrast", "export", "compare", "report"],
        "ecosystem": ["list", "inspect", "validate"],
        "intelligence": ["inspect", "validate"],
        "evidence": ["inspect", "validate"],
        "reliability": ["inspect", "validate"],
        "network": ["inspect", "validate", "simulate"],
        "certify": ["plan", "inspect", "import", "gate", "report"],
        "checkpoint": ["create", "inspect"],
        "mcp": ["serve", "tools"],
        "agent": ["install", "uninstall", "status", "doctor"],
    ]

    /// A subcommand that takes a subcommand of its own. One entry, because one
    /// command group needs it: `apex design tokens validate` reads better than
    /// a flag, and flattening it into `design-tokens` would be a fourth naming
    /// convention.
    private static let nestedSubcommands: [String: [String: Set<String>]] = [
        "design": ["tokens": ["validate", "resolve"]],
    ]

    /// Splits a comma-separated option value, dropping empty entries.
    private static func list(_ value: String?) -> [String]? {
        guard let value else { return nil }
        let items = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return items.isEmpty ? nil : items
    }

    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let exitCode = await run(arguments: arguments)
        exit(exitCode.rawValue)
    }

    static func run(arguments: [String]) async -> ApexExitCode {
        // Before anything parses: a budget or a benchmark definition naming an
        // interaction metric has to be able to resolve it to a unit.
        Adapters.registerMetrics()

        // The command name is read before full parsing so that each command's
        // own options are known, and an unknown option is still an error.
        let commandName = arguments.first(where: { !$0.hasPrefix("-") })
        let bareTerminal = Terminal(colorEnabled: Terminal.shouldUseColor(noColorFlag: false, jsonOutput: false))

        if let commandName, commandBooleans[commandName] == nil {
            bareTerminal.failure("\(ApexError.unknownCommand(commandName).description)")
            bareTerminal.writeError("Run 'apex --help' for the available commands.")
            return .usageError
        }

        let input: CommandLineInput
        do {
            input = try CommandLineInput.parse(
                arguments,
                booleanFlags: globalBooleans.union(commandName.flatMap { commandBooleans[$0] } ?? []),
                valueOptions: commandName.flatMap { commandValues[$0] } ?? [],
                aliases: aliases
            )
        } catch let error as ApexError {
            bareTerminal.failure("\(error.description)")
            if let commandName, let help = Help.text(for: commandName) {
                bareTerminal.writeError("")
                bareTerminal.writeErrorDocument(help)
            }
            return error.exitCode
        } catch {
            bareTerminal.failure("\(String(describing: error))")
            return .infrastructureError
        }

        let json = input.boolean("json")
        let terminal = Terminal(
            colorEnabled: Terminal.shouldUseColor(noColorFlag: input.boolean("no-color"), jsonOutput: json),
            quiet: input.boolean("quiet")
        )

        if input.boolean("version") {
            terminal.writeData("\(Apex.name) \(Apex.version)")
            return .success
        }
        if input.boolean("help") || input.command == nil {
            terminal.writeDocument(Help.text(for: input.command) ?? Help.root)
            return input.command == nil && !input.boolean("help") ? .usageError : .success
        }

        // For `rules` and `baseline` the first positional is the subcommand and
        // the second, if any, is the path.
        var positionals = input.positionals
        var subcommand: String?
        if let command = input.command, let allowed = subcommands[command] {
            guard let first = positionals.first else {
                terminal.failure("apex \(command) needs a subcommand: \(allowed.sorted().joined(separator: ", "))")
                terminal.writeError("")
                terminal.writeErrorDocument(Help.text(for: command) ?? Help.root)
                return .usageError
            }
            guard allowed.contains(first) else {
                terminal.failure("unknown subcommand 'apex \(command) \(first)'. Available: \(allowed.sorted().joined(separator: ", "))")
                return .usageError
            }
            subcommand = first
            positionals = Array(positionals.dropFirst())

            if let nested = nestedSubcommands[command]?[first] {
                guard let action = positionals.first else {
                    terminal.failure("apex \(command) \(first) needs an action: \(nested.sorted().joined(separator: ", "))")
                    terminal.writeError("")
                    terminal.writeErrorDocument(Help.text(for: command) ?? Help.root)
                    return .usageError
                }
                guard nested.contains(action) else {
                    terminal.failure("unknown subcommand 'apex \(command) \(first) \(action)'. Available: \(nested.sorted().joined(separator: ", "))")
                    return .usageError
                }
                subcommand = "\(first) \(action)"
                positionals = Array(positionals.dropFirst())
            }
        }

        guard positionals.count <= 1 else {
            terminal.failure("expected at most one path, got \(positionals.count): \(positionals.joined(separator: ", "))")
            return .usageError
        }
        let path = positionals.first ?? FileManager.default.currentDirectoryPath
        let commands = Commands(terminal: terminal, json: json, verbose: input.boolean("verbose"))

        do {
            switch input.command {
            case "init":
                return try commands.initialize(
                    path: path,
                    name: input.value("name"),
                    force: input.boolean("force")
                )
            case "doctor":
                return try await commands.doctor(path: path, options: .init(
                    require: list(input.value("require"))
                ))
            case "inspect":
                return try commands.inspect(path: path, options: .init(
                    limit: try input.integer("limit"),
                    ecosystem: try input.value("ecosystem").map { try Ecosystem.parse($0) },
                    component: input.value("component")
                ))
            case "verify":
                return try await commands.verify(path: path, options: .init(
                    checks: list(input.value("checks")),
                    allowBuild: input.boolean("allow-build"),
                    allowTest: input.boolean("allow-test"),
                    allowManifest: input.boolean("allow-manifest"),
                    timeout: try input.integer("timeout"),
                    save: !input.boolean("no-save"),
                    ecosystem: try input.value("ecosystem").map { try Ecosystem.parse($0) },
                    component: input.value("component"),
                    allComponents: input.boolean("all-components")
                ))
            case "report":
                let format = try input.value("format").map { try ReportFormat.parse($0) }
                    ?? (json ? ReportFormat.json : ReportFormat.terminal)
                return try commands.report(path: path, options: .init(
                    format: format,
                    output: input.value("output"),
                    run: input.value("run"),
                    list: input.boolean("list")
                ))
            case "diff":
                guard let baseline = input.value("baseline") else {
                    terminal.failure("apex diff requires --baseline <path to a run record>")
                    terminal.writeError("")
                    terminal.writeErrorDocument(Help.diff)
                    return .usageError
                }
                return try commands.diff(path: path, options: .init(
                    baseline: baseline,
                    current: input.value("current")
                ))
            case "audit":
                return try await commands.audit(path: path, options: .init(
                    format: try input.value("format").map { try AuditFormat.parse($0) } ?? .terminal,
                    output: input.value("output"),
                    rules: list(input.value("rule")) ?? [],
                    categories: try (list(input.value("category")) ?? []).map { try RuleCategory.parse($0) },
                    ecosystem: try input.value("ecosystem").map { try Ecosystem.parse($0) },
                    component: input.value("component"),
                    failOn: try input.value("fail-on").map { try FailureThreshold.parse($0) },
                    useBaseline: !input.boolean("no-baseline"),
                    baselinePath: input.value("baseline")
                ))
            case "rules":
                let options = Commands.RulesOptions(
                    ruleID: nil,
                    categories: try (list(input.value("category")) ?? []).map { try RuleCategory.parse($0) },
                    ecosystem: try input.value("ecosystem").map { try Ecosystem.parse($0) }
                )
                switch subcommand {
                case "explain":
                    guard let ruleID = positionals.first else {
                        terminal.failure("apex rules explain needs a rule id. Run 'apex rules list' to see them.")
                        return .usageError
                    }
                    return try commands.rulesExplain(ruleID: ruleID)
                default:
                    return try commands.rulesList(options: options)
                }
            case "baseline":
                let options = Commands.BaselineOptions(
                    force: input.boolean("force"),
                    note: input.value("note"),
                    baselinePath: input.value("path")
                )
                switch subcommand {
                case "create":
                    return try commands.baselineCreate(path: path, options: options)
                default:
                    return try commands.baselineInspect(path: path, options: options)
                }
            case "benchmark":
                let options = Commands.BenchmarkOptions(
                    format: try input.value("format").map { try ReportFormat.parse($0) }
                        ?? (json ? ReportFormat.json : ReportFormat.terminal),
                    output: input.value("output"),
                    benchmarks: list(input.value("benchmark")) ?? [],
                    allowExecution: input.boolean("allow-benchmark-execution"),
                    warmup: try input.nonNegativeInteger("warmup"),
                    iterations: try input.integer("iterations"),
                    timeout: try input.integer("timeout"),
                    save: !input.boolean("no-save"),
                    runPath: input.value("run"),
                    baselinePath: input.value("baseline"),
                    currentPath: input.value("current"),
                    filePath: input.value("file"),
                    tool: input.value("tool"),
                    statistic: try input.value("statistic").map { try StatisticKind.parse($0) },
                    toleranceFraction: try input.fraction("tolerance"),
                    force: input.boolean("force"),
                    showMetrics: input.boolean("metrics"),
                    sharedOnly: input.boolean("shared-only")
                )
                switch subcommand {
                case "run":
                    return try await commands.benchmarkRun(path: path, options: options)
                case "import":
                    return try commands.benchmarkImport(path: path, options: options)
                case "inspect":
                    return try commands.benchmarkInspect(path: path, options: options)
                case "compare":
                    return try commands.benchmarkCompare(path: path, options: options)
                case "gate":
                    return try await commands.benchmarkGate(path: path, options: options)
                case "accept":
                    return try commands.benchmarkAccept(path: path, options: options)
                default:
                    return try commands.benchmarkList(path: path, options: options)
                }
            case "experience":
                let options = Commands.ExperienceOptions(
                    format: try input.value("format").map { try ReportFormat.parse($0) }
                        ?? (json ? ReportFormat.json : ReportFormat.terminal),
                    output: input.value("output"),
                    filePath: input.value("file"),
                    producer: input.value("producer"),
                    save: !input.boolean("no-save"),
                    showMetrics: input.boolean("metrics"),
                    showInvariants: input.boolean("invariants"),
                    scenarios: try input.integer("scenarios"),
                    events: try input.integer("events"),
                    seed: try input.unsignedInteger("seed"),
                    redact: input.boolean("redact")
                )
                switch subcommand {
                case "validate":
                    return try commands.experienceValidate(path: path, options: options)
                case "inspect":
                    return try commands.experienceInspect(path: path, options: options)
                case "measure":
                    return try commands.experienceMeasure(path: path, options: options)
                case "accessibility":
                    return try await commands.experienceAccessibility(path: path, options: options)
                case "synthesize":
                    return try commands.experienceSynthesize(path: path, options: options)
                default:
                    return try commands.experienceContracts(path: path, options: options)
                }
            case "design":
                let options = Commands.DesignOptions(
                    format: try input.value("format").map { try ReportFormat.parse($0) }
                        ?? (json ? ReportFormat.json : ReportFormat.terminal),
                    output: input.value("output"),
                    filePath: input.value("file"),
                    theme: input.value("theme"),
                    platform: try input.value("platform").map { try DesignPlatform.parse($0) },
                    checks: try list(input.value("check")).map { Set(try $0.map(DesignCheckID.parse)) },
                    targets: try list(input.value("target"))?.map(ExportTarget.parse) ?? [],
                    exportDirectory: input.value("export-to"),
                    preview: input.boolean("preview"),
                    baseline: input.value("baseline"),
                    candidate: input.value("candidate"),
                    requirePixelComparison: input.boolean("pixel"),
                    foreground: input.value("foreground"),
                    background: input.value("background"),
                    review: input.value("review"),
                    compareWith: input.value("compare-with")
                )
                switch subcommand {
                case "tokens validate":
                    return try commands.designTokensValidate(path: path, options: options)
                case "tokens resolve":
                    return try commands.designTokensResolve(path: path, options: options)
                case "audit":
                    return try await commands.designAudit(path: path, options: options)
                case "contrast":
                    return try commands.designContrast(path: path, options: options)
                case "export":
                    return try commands.designExport(path: path, options: options)
                case "compare":
                    return try commands.designCompare(path: path, options: options)
                case "report":
                    return try commands.designReport(path: path, options: options)
                default:
                    return try commands.designInspect(path: path, options: options)
                }
            case "ecosystem":
                let options = Commands.EcosystemOptions(
                    format: try input.value("format").map { try ReportFormat.parse($0) }
                        ?? (json ? ReportFormat.json : ReportFormat.terminal),
                    output: input.value("output"),
                    component: input.value("component"),
                    platform: try input.value("platform").map { try CapabilityPlatform.parse($0) },
                    capabilities: list(input.value("capability")) ?? [],
                    showMetrics: false
                )
                switch subcommand {
                case "inspect":
                    return try commands.ecosystemInspect(path: path, options: options)
                case "validate":
                    return try await commands.ecosystemValidate(path: path, options: options)
                default:
                    return try commands.ecosystemList(options: options)
                }
            case "intelligence":
                let options = Commands.EcosystemOptions(
                    format: try input.value("format").map { try ReportFormat.parse($0) }
                        ?? (json ? ReportFormat.json : ReportFormat.terminal),
                    output: input.value("output"),
                    component: nil,
                    platform: nil,
                    capabilities: [],
                    showMetrics: input.boolean("metrics")
                )
                switch subcommand {
                case "validate":
                    return try await commands.intelligenceValidate(path: path, options: options)
                default:
                    return try await commands.intelligenceInspect(path: path, options: options)
                }
            case "reliability":
                let options = Commands.ExperienceOptions(
                    format: try input.value("format").map { try ReportFormat.parse($0) }
                        ?? (json ? ReportFormat.json : ReportFormat.terminal),
                    output: input.value("output"),
                    filePath: input.value("file"),
                    producer: input.value("producer"),
                    save: false,
                    showMetrics: input.boolean("metrics"),
                    showInvariants: input.boolean("invariants"),
                    scenarios: nil,
                    events: nil,
                    seed: nil,
                    redact: false
                )
                switch subcommand {
                case "validate":
                    return try commands.reliabilityValidate(path: path, options: options)
                default:
                    return try commands.reliabilityInspect(path: path, options: options)
                }
            case "network":
                let options = Commands.ExperienceOptions(
                    format: try input.value("format").map { try ReportFormat.parse($0) }
                        ?? (json ? ReportFormat.json : ReportFormat.terminal),
                    output: input.value("output"),
                    filePath: input.value("file"),
                    producer: input.value("producer"),
                    save: false,
                    showMetrics: input.boolean("metrics"),
                    showInvariants: input.boolean("invariants"),
                    scenarios: nil,
                    events: nil,
                    seed: try input.unsignedInteger("seed"),
                    redact: input.boolean("redact"),
                    fault: input.value("fault")
                )
                switch subcommand {
                case "validate":
                    return try commands.networkValidate(path: path, options: options)
                case "simulate":
                    return try commands.networkSimulate(path: path, options: options)
                default:
                    return try commands.networkInspect(path: path, options: options)
                }
            case "evidence":
                let options = Commands.EvidenceOptions(
                    format: try input.value("format").map { try ReportFormat.parse($0) }
                        ?? (json ? ReportFormat.json : ReportFormat.terminal),
                    output: input.value("output"),
                    reportPath: input.value("report"),
                    component: input.value("component"),
                    expectDigest: input.value("expect-digest")
                )
                switch subcommand {
                case "validate":
                    return try await commands.evidenceValidate(path: path, options: options)
                case "inspect":
                    guard let report = options.reportPath ?? (path == "." ? nil : path) else {
                        terminal.failure("apex evidence inspect needs a report: 'apex evidence inspect <path>' or --report <path>")
                        return .usageError
                    }
                    return try commands.evidenceInspect(reportPath: report, options: options)
                default:
                    terminal.failure("apex evidence takes 'inspect' or 'validate'")
                    terminal.writeError("")
                    terminal.writeErrorDocument(Help.evidence)
                    return .usageError
                }
            case "certify":
                let options = Commands.CertifyOptions(
                    format: try input.value("format").map { try ReportFormat.parse($0) }
                        ?? (json ? ReportFormat.json : ReportFormat.terminal),
                    output: input.value("output"),
                    stage: try input.value("stage").map { try ReleaseStage.parse($0) },
                    candidatePath: input.value("candidate"),
                    policyPath: input.value("policy"),
                    filePath: input.value("file"),
                    expectComposition: try input.value("expect-composition")
                        .map { try RuntimeComposition.parse($0) } ?? .unspecified,
                    approvedFrameworks: list(input.value("approved-framework")) ?? [],
                    save: input.boolean("save"),
                    auditPath: input.value("audit-report"),
                    performancePath: input.value("performance-report"),
                    designPath: input.value("design-report"),
                    accessibilityPath: input.value("accessibility-report"),
                    capabilityPath: input.value("capability-report")
                )
                switch subcommand {
                case "inspect":
                    return try await commands.certifyInspect(artifactPath: path, options: options)
                case "import":
                    return try await commands.certifyImport(path: path, options: options)
                case "gate":
                    return try await commands.certifyGate(path: path, options: options)
                case "report":
                    return try await commands.certifyReport(path: path, options: options)
                default:
                    return try commands.certifyPlan(path: path, options: options)
                }
            case "context":
                return try commands.context(path: path, options: .init(
                    format: try input.value("format").map { try ReportFormat.parse($0) }
                        ?? (json ? ReportFormat.json : ReportFormat.terminal),
                    output: input.value("output"),
                    focus: input.value("focus"),
                    component: input.value("component"),
                    maxBytes: try input.integer("max-bytes"),
                    stage: input.value("stage")
                ))
            case "checkpoint":
                let options = Commands.CheckpointOptions(
                    format: try input.value("format").map { try ReportFormat.parse($0) }
                        ?? (json ? ReportFormat.json : ReportFormat.terminal),
                    objective: input.value("objective"),
                    completed: list(input.value("completed")) ?? [],
                    decisions: list(input.value("decision")) ?? [],
                    next: input.value("next"),
                    uncommitted: try input.nonNegativeInteger("uncommitted"),
                    stage: input.value("stage")
                )
                switch subcommand {
                case "create":
                    return try commands.checkpointCreate(path: path, options: options)
                default:
                    return try commands.checkpointInspect(path: path, options: options)
                }
            case "mcp":
                let options = Commands.MCPOptions(
                    format: try input.value("format").map { try ReportFormat.parse($0) }
                        ?? (json ? ReportFormat.json : ReportFormat.terminal)
                )
                switch subcommand {
                case "serve":
                    return try commands.mcpServe(path: path)
                default:
                    return try commands.mcpTools(options: options)
                }
            case "agent":
                let options = Commands.AgentOptions(
                    format: try input.value("format").map { try ReportFormat.parse($0) }
                        ?? (json ? ReportFormat.json : ReportFormat.terminal),
                    claude: input.boolean("claude"),
                    codex: input.boolean("codex"),
                    scope: input.value("scope"),
                    dryRun: input.boolean("dry-run"),
                    skillsDirectory: input.value("skills"),
                    home: input.value("home"),
                    command: input.value("command")
                )
                switch subcommand {
                case "install":
                    return try commands.agentInstall(path: path, options: options)
                case "uninstall":
                    return try commands.agentUninstall(path: path, options: options)
                case "status":
                    return try commands.agentStatus(path: path, options: options)
                default:
                    return try commands.agentDoctor(path: path, options: options)
                }
            default:
                terminal.failure("\(ApexError.unknownCommand(input.command ?? "").description)")
                return .usageError
            }
        } catch let error as ApexError {
            terminal.failure("\(error.description)")
            return error.exitCode
        } catch is CancellationError {
            terminal.failure("cancelled")
            return .infrastructureError
        } catch {
            terminal.failure("\(String(describing: error))")
            return .infrastructureError
        }
    }
}
