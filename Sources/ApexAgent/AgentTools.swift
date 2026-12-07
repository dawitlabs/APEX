import ApexCertification
import ApexCore
import ApexDiscovery
import ApexPerformance
import ApexReporting
import ApexSentinel
import Foundation

/// The tools this build exposes over MCP.
///
/// Every one is read-only, confined to the project root the server was started
/// with, and backed by an engine that already exists: the discovery walk, the
/// Sentinel rule engine, the stored evidence, the performance suite and the
/// certification gate. None of them builds, tests or benchmarks anything, and
/// none can: `ApexAgent` links neither `ApexVerification` nor `ApexBenchmark`
/// ([ADR 0022](Documentation/decisions/0022-mcp-protocol-subset.md)).
///
/// What is deliberately absent, and why:
///
/// - **No execution tool.** Not `apex verify`, not `apex benchmark run`, not a
///   generic shell. An execution tool would need authorization this server
///   cannot establish: a client asking for it is a model asserting permission.
/// - **No write tool.** Not even for the checkpoint, which the operator writes
///   with `apex checkpoint create`.
/// - **No digest recomputation.** `ApexCore`'s hasher spawns `sha256sum`, so a
///   declared digest is reported as declared and `apex certify gate` is named
///   as the thing that recomputes it.
public extension AgentToolCatalogue {
    static let standard = AgentToolCatalogue(tools: [
        inventoryTool,
        contextTool,
        listRulesTool,
        explainRuleTool,
        auditTool,
        verificationTool,
        performanceTool,
        releaseTool,
        checkpointTool,
        evidenceTool,
        capabilitiesTool,
    ])

    // MARK: inventory

    static var inventoryTool: AgentTool {
        AgentTool(
            name: "apex_project_inventory",
            title: "Project inventory",
            description: """
            One read-only walk of the project: the ecosystems detected, the \
            independently buildable components, the manifests and lockfiles, \
            source counts by language, and the revision read out of .git as a \
            file. Start here: every other tool's scope is expressed in these \
            component ids.
            """,
            limitations: [
                "Classification is by file layout and manifest text; nothing is built, and declared Swift targets are absent because reading them would mean executing Package.swift.",
                "A truncated walk is reported as truncated rather than as a complete inventory.",
            ]
        ) { invocation in
            let location = try invocation.scope.location
            let configuration = try location.loadConfiguration()
            let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
            let components = inventory.components.map(ComponentDigest.init)
            return AgentToolResult(
                summary: "\(inventory.components.count) components, \(inventory.productionSources.count) production and \(inventory.testSources.count) test sources"
                    + (inventory.truncated ? "; the walk was truncated" : ""),
                structured: try JSONValue.encoding(InventoryDigest(
                    projectName: inventory.projectName,
                    sourceRevision: inventory.git?.headRevision,
                    branch: inventory.git?.branch,
                    ecosystems: inventory.detectedKinds.map(\.rawValue).sorted(),
                    components: components,
                    manifests: inventory.manifests.map(\.path).sorted(),
                    lockfiles: inventory.lockfiles.map(\.path).sorted(),
                    configurationFiles: inventory.configurationFiles.map(\.path).sorted(),
                    productionSourceCount: inventory.productionSources.count,
                    testSourceCount: inventory.testSources.count,
                    sourceCountsByLanguage: ContextEngine.languageCounts(inventory),
                    unreadablePathCount: inventory.unreadablePaths.count,
                    symlinksNotFollowedCount: inventory.symlinksNotFollowed.count,
                    truncated: inventory.truncated,
                    notes: inventory.notes
                ))
            )
        }
    }

    // MARK: context

    static var contextTool: AgentTool {
        AgentTool(
            name: "apex_project_context",
            title: "Engineering context",
            description: """
            A compact, evidence-backed briefing on one project: inventory, the \
            stored verification run with its freshness, the Sentinel audit \
            evaluated now, declared performance budgets, declared release \
            stages and their blockers, and the checkpoint's objective. Every \
            number was read or counted, never estimated. When the document \
            exceeds its byte budget it names what it dropped and the command \
            that retrieves it, and a critical or high finding is never dropped.
            """,
            limitations: [
                "Stale evidence is reported as stale, not refreshed: generating a context runs no build, test or benchmark.",
                "The byte and character counts are measured. There is no token count, because APEX ships no tokenizer.",
            ],
            inputSchema: AgentTool.schema(properties: [
                "focus": AgentTool.enumeration(
                    ContextFocus.allCases.map(\.rawValue),
                    "Which part of the picture to include. Omitted sections are recorded as omissions."
                ),
                "component": AgentTool.property("string", "Narrow the walk and the audit to one component id."),
                "maxBytes": AgentTool.property("integer", "Byte budget for the document."),
                "stage": AgentTool.enumeration(
                    ReleaseStage.allCases.map(\.rawValue),
                    "Which release stage to judge when the project declares a release policy."
                ),
            ])
        ) { invocation in
            var options = ContextEngine.Options()
            if let focus = invocation.string("focus") { options.focus = try ContextFocus.parse(focus) }
            options.componentID = invocation.string("component")
            if let budget = invocation.integer("maxBytes") {
                options.byteBudget = min(max(budget, 512), invocation.scope.limits.maximumContextBytes)
            }
            if let stage = invocation.string("stage") { options.stage = try ReleaseStage.parse(stage) }

            let context = try ContextEngine(scope: invocation.scope, services: invocation.services)
                .build(options: options)
            let critical = context.findingCountsBySeverity[FindingSeverity.critical.rawValue] ?? 0
            let high = context.findingCountsBySeverity[FindingSeverity.high.rawValue] ?? 0
            return AgentToolResult(
                summary: "\(context.byteCount) bytes; verification \(context.verificationFreshness.rawValue); \(critical) critical and \(high) high findings; \(context.omissions.count) omissions recorded",
                structured: try JSONValue.encoding(context)
            )
        }
    }

    // MARK: rules

    static var listRulesTool: AgentTool {
        AgentTool(
            name: "apex_list_rules",
            title: "Sentinel rules",
            description: """
            Every rule this build of APEX ships, with its category, the \
            ecosystems it applies to, the quality of evidence it produces, and \
            whether it needs configuration before it will run at all. A rule \
            needing configuration reports 'skipped' on a project that never \
            enabled it, which establishes nothing.
            """,
            limitations: [
                "A rule's presence in this list says nothing about whether it ran on any project.",
            ],
            inputSchema: AgentTool.schema(properties: [
                "category": AgentTool.enumeration(RuleCategory.allCases.map(\.rawValue), "Only rules in this category."),
                "ecosystem": AgentTool.enumeration(Ecosystem.allCases.map(\.rawValue), "Only rules applying to this ecosystem."),
            ])
        ) { invocation in
            var descriptors = invocation.services.rules.descriptors
            if let raw = invocation.string("category") {
                let category = try RuleCategory.parse(raw)
                descriptors = descriptors.filter { $0.category == category }
            }
            if let raw = invocation.string("ecosystem") {
                let ecosystem = try Ecosystem.parse(raw)
                descriptors = descriptors.filter { $0.applies(to: ecosystem) }
            }
            let rules = descriptors.map(RuleSummary.init).sorted { $0.id < $1.id }
            return AgentToolResult(
                summary: "\(rules.count) rules, \(rules.filter(\.requiresConfiguration).count) of which do nothing until the project's policy enables them",
                structured: try JSONValue.encoding(RuleList(rules: rules))
            )
        }
    }

    static var explainRuleTool: AgentTool {
        AgentTool(
            name: "apex_explain_rule",
            title: "Explain a rule",
            description: """
            One rule in full: what it reads, what it establishes, what it \
            cannot establish, the settings that turn it on, and how to fix what \
            it reports.
            """,
            limitations: [
                "The limitations listed on a rule are the rule's own, and they bound what a finding from it means.",
            ],
            inputSchema: AgentTool.schema(
                properties: ["ruleID": AgentTool.property("string", "The rule id, as apex_list_rules gives it.")],
                required: ["ruleID"]
            )
        ) { invocation in
            guard let ruleID = invocation.string("ruleID") else {
                return .failure("apex_explain_rule needs a ruleID")
            }
            guard let descriptor = invocation.services.rules.descriptors.first(where: { $0.id == ruleID }) else {
                return .failure(
                    "no rule with id '\(ruleID)' in this build",
                    detail: "run apex_list_rules for the \(invocation.services.rules.descriptors.count) rules this build ships"
                )
            }
            return AgentToolResult(
                summary: "\(descriptor.id) v\(descriptor.version): \(descriptor.title)",
                structured: try JSONValue.encoding(RuleExplanation(descriptor))
            )
        }
    }

    // MARK: audit

    static var auditTool: AgentTool {
        AgentTool(
            name: "apex_audit_project",
            title: "Audit the project",
            description: """
            Evaluates every applicable Sentinel rule over the current tree and \
            reports the findings, the gate failures, and — importantly — the \
            rules that ran without establishing anything. Architecture, supply \
            chain, configuration, design, interaction, accessibility, platform \
            capability and on-device model rules are all evaluated here: this \
            is one engine, not one per domain. Absence of a finding is not a \
            pass.
            """,
            limitations: [
                "Lexical analysis only: no type information, no build, no evaluated manifest.",
                "A finding suppressed by the project's baseline or policy is reported as suppressed, not dropped.",
            ],
            inputSchema: AgentTool.schema(properties: [
                "component": AgentTool.property("string", "Only this component id."),
                "category": AgentTool.enumeration(RuleCategory.allCases.map(\.rawValue), "Only rules in this category."),
                "limit": AgentTool.property("integer", "How many findings below high severity to return. Critical and high findings are always returned in full."),
                "includeSuppressed": AgentTool.property("boolean", "Include findings the baseline or policy suppressed."),
            ])
        ) { invocation in
            let location = try invocation.scope.location
            let configuration = try location.loadConfiguration()
            let policy = configuration?.sentinelPolicy ?? .default
            try PolicyValidator.validate(policy, against: invocation.services.rules.descriptors)
            let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
            let store = EvidenceStore(directory: location.evidenceDirectory(for: configuration))
            let bundle = try? store.loadLatest().record.evidence
            let freshness = ContextEngine.freshness(
                of: bundle?.checks.compactMap(\.sourceRevision).first,
                against: inventory.git?.headRevision,
                exists: bundle != nil
            )
            let baselineStore = BaselineStore(url: location.root.appendingPathComponent(policy.resolvedBaselinePath))
            let categories = try invocation.string("category").map { [try RuleCategory.parse($0)] }
            let report = invocation.services.rules.audit(
                inventory: ContextEngine.filtered(inventory, componentID: invocation.string("component")),
                root: location.root,
                policy: policy,
                selection: RuleSelection(
                    categories: categories,
                    componentIDs: invocation.string("component").map { [$0] }
                ),
                redactor: Redactor(
                    projectRoot: location.root.path,
                    enabled: configuration?.reporting.portablePaths ?? true
                ),
                verificationEvidence: freshness.isCurrent ? bundle : nil,
                baseline: try? baselineStore.load(),
                baselineExists: baselineStore.exists,
                runID: UUID().uuidString
            )

            let includeSuppressed = invocation.bool("includeSuppressed") ?? false
            let considered = includeSuppressed ? report.findings : report.findings.filter { !$0.isSuppressed }
            let limit = max(0, invocation.integer("limit") ?? 25)
            let ordered = Finding.ordered(considered).map(FindingDigest.init)
            var kept = ordered.filter(ContextEngine.undroppable)
            let droppable = ordered.filter { !ContextEngine.undroppable($0) }
            kept += droppable.prefix(limit)
            let omitted = max(0, droppable.count - limit)

            let digest = AuditDigest(
                policyID: report.policyID,
                passed: report.passed,
                gateFailures: report.gateFailures,
                rulesEvaluated: report.evaluations.count,
                rulesEstablishingAbsence: report.evaluations.filter { $0.outcome.establishesAbsence }.count,
                incompleteRules: report.incompleteEvaluations.map {
                    IncompleteRuleDigest(ruleID: $0.ruleID, outcome: $0.outcome.rawValue, summary: $0.summary)
                },
                findingCountsBySeverity: considered.reduce(into: [String: Int]()) {
                    $0[$1.severity.rawValue, default: 0] += 1
                },
                findings: kept,
                findingsOmitted: omitted,
                retrieveOmittedWith: omitted > 0 ? "apex audit --format json" : nil,
                verificationFreshness: freshness,
                filesRead: report.resources.filesRead,
                limitations: report.limitations
            )
            return AgentToolResult(
                summary: report.passed
                    ? "the gate passed: \(report.evaluations.count) rules evaluated, \(digest.rulesEstablishingAbsence) of which established an absence"
                    : "the gate failed: \(report.gateFailures.count) failures, \(considered.count) findings",
                structured: try JSONValue.encoding(digest)
            )
        }
    }

    // MARK: stored evidence

    static var verificationTool: AgentTool {
        AgentTool(
            name: "apex_latest_verification",
            title: "Latest verification run",
            description: """
            The most recent stored `apex verify` run: every check with its \
            outcome, the test counts the toolchain reported, the toolchain \
            identity, and whether the run describes the revision this tree is \
            checked out at. Read the freshness before the outcomes.
            """,
            limitations: [
                "This reads a stored record. It runs nothing: an absent or stale run stays absent or stale.",
                "An outcome of not_executed, unsupported or inconclusive establishes nothing and is not a pass.",
            ]
        ) { invocation in
            let location = try invocation.scope.location
            let configuration = try location.loadConfiguration()
            let store = EvidenceStore(directory: location.evidenceDirectory(for: configuration))
            guard let latest = try? store.loadLatest() else {
                return AgentToolResult(
                    summary: "no stored verification run; run 'apex verify --allow-build --allow-test' on the command line",
                    structured: try JSONValue.encoding(VerificationDigest(
                        present: false,
                        freshness: .absent,
                        runRelativePath: nil,
                        runID: nil,
                        recordedAt: nil,
                        sourceRevision: nil,
                        treeRevision: nil,
                        overallStatus: nil,
                        hostPlatform: nil,
                        checks: [],
                        toolchains: []
                    ))
                )
            }
            let bundle = latest.record.evidence
            let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
            let recorded = bundle.checks.compactMap(\.sourceRevision).first
            let freshness = ContextEngine.freshness(
                of: recorded,
                against: inventory.git?.headRevision,
                exists: true
            )
            let digest = VerificationDigest(
                present: true,
                freshness: freshness,
                runRelativePath: invocation.scope.relativePath(of: latest.url),
                runID: bundle.runID,
                recordedAt: bundle.generatedAt,
                sourceRevision: recorded,
                treeRevision: inventory.git?.headRevision,
                overallStatus: bundle.overallStatus.rawValue,
                hostPlatform: "\(bundle.hostPlatform) \(bundle.hostArchitecture)",
                checks: bundle.checks.map(CheckDigest.init),
                toolchains: bundle.checks.compactMap(\.toolchain).map {
                    "\($0.tool) \($0.versionDescription ?? "version not recorded")"
                }
            )
            return AgentToolResult(
                summary: "\(bundle.overallStatus.rawValue), \(bundle.checks.count) checks, \(freshness.rawValue): \(freshness.explanation)",
                structured: try JSONValue.encoding(digest)
            )
        }
    }

    static var performanceTool: AgentTool {
        AgentTool(
            name: "apex_performance_evidence",
            title: "Performance evidence",
            description: """
            The benchmarks and budgets the project declared, and the accepted \
            baseline if it has one, with the environment each figure was \
            measured in.
            """,
            limitations: [
                "Every figure here is a host-process measurement: elapsed wall time, CPU time and peak resident set size of a process on this machine. None of it is a device, app, frame, battery or thermal measurement.",
                "A baseline measured on one machine is not comparable with a run from another, and the environment identity is reported so that the comparison can be refused.",
                "Nothing is measured here. Running a benchmark is 'apex benchmark run --allow-benchmark-execution' on the command line.",
            ]
        ) { invocation in
            let location = try invocation.scope.location
            let suite = try BenchmarkSuite.load(projectRoot: location.root)
            let store = BenchmarkStore(projectRoot: location.root)
            let accepted = try? store.loadBaseline()
            let digest = PerformanceDigest(
                suiteDeclared: suite != nil,
                benchmarks: (suite?.benchmarks ?? []).map { "\($0.id): \($0.description)" }.sorted(),
                budgets: (suite?.budgets ?? []).map(BudgetSummary.init).sorted { $0.id < $1.id },
                baselinePresent: accepted != nil,
                baselineRunID: accepted?.runID,
                baselineRecordedAt: accepted?.generatedAt,
                baselineEnvironment: accepted.map {
                    "\($0.environment.operatingSystem) \($0.environment.architecture)"
                        + ($0.environment.containerized == true ? ", containerized" : "")
                },
                baselineResults: (accepted?.results ?? []).map {
                    "\($0.benchmarkID): \($0.outcome.rawValue), \($0.completedMeasuredIterations) measured iterations"
                }.sorted(),
                limitations: accepted?.limitations ?? []
            )
            return AgentToolResult(
                summary: suite == nil
                    ? "the project declares no benchmark suite at \(BenchmarkSuite.defaultRelativePath)"
                    : "\(digest.benchmarks.count) benchmarks, \(digest.budgets.count) budgets, baseline \(accepted == nil ? "absent" : "present")",
                structured: try JSONValue.encoding(digest)
            )
        }
    }

    static var releaseTool: AgentTool {
        AgentTool(
            name: "apex_release_blockers",
            title: "Release blockers",
            description: """
            Judges the project's declared release candidate against its own \
            declared policy for one stage, and lists the mandatory \
            requirements that are not satisfied. A pass means the evidence \
            satisfied the requirements the project itself declared. It is not \
            store approval, and no store API was called.
            """,
            limitations: [
                "Five of the seven outcomes are not a pass. 'unsupported' means run this on a machine that can; 'not_executed' means run this. A mandatory requirement with either fails the gate.",
                "A waiver is applied after a requirement is judged and only to a result that did not pass, so the record always carries what the outcome would have been.",
                "Declared artifact digests are not recomputed here: recomputing one spawns a hashing process, which this server cannot do. Run 'apex certify gate' for that.",
                "Nothing is extracted from an artifact and nothing is executed.",
            ],
            inputSchema: AgentTool.schema(properties: [
                "stage": AgentTool.enumeration(ReleaseStage.allCases.map(\.rawValue), "Which stage to judge. Defaults to the earliest stage the policy declares."),
            ])
        ) { invocation in
            let location = try invocation.scope.location
            guard let policy = try ReleasePolicy.load(projectRoot: location.root) else {
                return AgentToolResult(
                    summary: "the project declares no release policy at \(ReleasePolicy.defaultRelativePath), so no stage can be judged",
                    structured: .object([
                        "policyDeclared": .bool(false),
                        "stagesDeclared": .array([]),
                        "note": .string("a project with no release policy has no release requirements to fail; that is not a pass"),
                    ])
                )
            }
            let declared = policy.stages.keys.sorted()
            let stage: ReleaseStage
            if let raw = invocation.string("stage") {
                stage = try ReleaseStage.parse(raw)
            } else if let earliest = ReleaseStage.allCases.first(where: { policy.stages[$0.rawValue] != nil }) {
                stage = earliest
            } else {
                return .failure("the release policy declares no stage")
            }
            guard let candidate = try ReleaseCandidate.load(projectRoot: location.root) else {
                return AgentToolResult(
                    summary: "no release candidate at \(ReleaseCandidate.defaultRelativePath); the policy declares \(declared.count) stages",
                    structured: .object([
                        "policyDeclared": .bool(true),
                        "stagesDeclared": .strings(declared),
                        "candidateDeclared": .bool(false),
                    ]),
                    isError: false
                )
            }
            let report = CertificationEvaluator.evaluate(
                candidate: candidate,
                policy: policy,
                stage: stage,
                host: invocation.services.host,
                projectName: location.displayName
            )
            let digest = ReleaseDigest(
                stage: stage.rawValue,
                stagesDeclared: declared,
                passed: report.passed,
                host: invocation.services.host.platformDescription,
                requirements: report.results.map {
                    RequirementSummary(
                        requirement: $0.requirement.rawValue,
                        mandatory: $0.mandatory,
                        outcome: $0.outcome.rawValue,
                        waivedFrom: $0.waivedOutcome?.rawValue,
                        summary: $0.summary
                    )
                },
                blockers: report.results
                    .filter { $0.mandatory && !$0.outcome.satisfiesMandatory }
                    .map { "\($0.requirement.rawValue): \($0.outcome.rawValue)" },
                limitations: report.limitations
            )
            return AgentToolResult(
                summary: report.passed
                    ? "\(stage.rawValue): every mandatory requirement the project declared was satisfied. This is not store approval."
                    : "\(stage.rawValue): \(digest.blockers.count) mandatory requirements not satisfied",
                structured: try JSONValue.encoding(digest)
            )
        }
    }

    static var checkpointTool: AgentTool {
        AgentTool(
            name: "apex_read_checkpoint",
            title: "Read the checkpoint",
            description: """
            The project's engineering checkpoint, if one was written: the \
            objective, what was completed, what verification ran, what is \
            still failing, what the owner decided, and the recommended next \
            action. A checkpoint is a handoff. It is not an authorization to \
            continue implementing, and the recommended next action is a \
            suggestion to put to the owner.
            """,
            limitations: [
                "A checkpoint is written by hand or by 'apex checkpoint create'. It can be out of date, and its recorded revision says whether it is.",
                "Uncommitted changes in the working tree are not attributed to anybody.",
            ]
        ) { invocation in
            let location = try invocation.scope.location
            let store = CheckpointStore(projectRoot: location.root)
            guard let checkpoint = try store.load() else {
                return AgentToolResult(
                    summary: "no checkpoint at \(Checkpoint.defaultRelativePath); write one with 'apex checkpoint create'",
                    structured: .object(["present": .bool(false), "path": .string(Checkpoint.defaultRelativePath)])
                )
            }
            let inventory = try ProjectScanner(location: location, configuration: try location.loadConfiguration()).scan()
            let freshness = ContextEngine.freshness(
                of: checkpoint.sourceRevision,
                against: inventory.git?.headRevision,
                exists: true
            )
            var structured = try JSONValue.encoding(checkpoint).objectValue ?? [:]
            structured["present"] = .bool(true)
            structured["freshness"] = .string(freshness.rawValue)
            structured["freshnessExplanation"] = .string(freshness.explanation)
            return AgentToolResult(
                summary: "checkpoint recorded \(freshness.rawValue): \(freshness.explanation)",
                structured: .object(structured)
            )
        }
    }

    static var evidenceTool: AgentTool {
        AgentTool(
            name: "apex_read_evidence",
            title: "Read a stored evidence document",
            description: """
            Reads one JSON document APEX itself wrote, by its project-relative \
            path — a run record, an audit report, a benchmark run, a baseline, \
            a checkpoint. Use it to follow a path another tool reported.

            Deliberately narrow: the path must resolve inside the project root, \
            must be under '.apex/', and must end in '.json'. It is not a file \
            reader. Source files, manifests, dotfiles and anything holding a \
            credential are outside what it will open, so a model cannot turn \
            this into a way to exfiltrate a repository one path at a time.
            """,
            limitations: [
                "Only .json documents under .apex/ are readable; every other path is refused with the reason.",
                "A symbolic link leading outside the project root is refused, and so is any path with a '..' in it.",
                "A document larger than this server's read budget is refused rather than truncated.",
            ],
            inputSchema: AgentTool.schema(
                properties: [
                    "path": AgentTool.property(
                        "string",
                        "Project-relative path under .apex/, ending in .json. Example: .apex/agent/checkpoint.json"
                    ),
                ],
                required: ["path"]
            )
        ) { invocation in
            guard let requested = invocation.string("path") else {
                return .failure("apex_read_evidence needs a path")
            }
            // The allow-list is applied to what the client asked for and again
            // to what it resolved to, because the first answers "did they ask
            // for something allowed" and the second answers "is what they
            // reached still allowed".
            guard requested.hasSuffix(".json") else {
                return .failure(
                    "refused '\(requested)': only a .json document APEX wrote is readable here",
                    detail: "this tool is not a file reader"
                )
            }
            let url = try invocation.scope.resolve(requested)
            let relative = invocation.scope.relativePath(of: url)
            guard relative == ".apex" || relative.hasPrefix(".apex/") else {
                return .failure(
                    "refused '\(requested)': it is not under .apex/",
                    detail: "resolved to \(relative), and only documents APEX wrote are readable here"
                )
            }
            let data = try invocation.scope.read(requested)
            guard let value = try? ApexJSON.decoder().decode(JSONValue.self, from: data) else {
                return .failure("\(relative) is not valid JSON")
            }
            return AgentToolResult(
                summary: "\(relative): \(data.count) bytes",
                structured: .object([
                    "path": .string(relative),
                    "byteCount": .integer(data.count),
                    "document": value,
                ])
            )
        }
    }

    // MARK: capabilities

    static var capabilitiesTool: AgentTool {
        AgentTool(
            name: "apex_capabilities",
            title: "What this server can and cannot establish",
            description: """
            The honest surface: the tools this server exposes, the protocol \
            revisions it speaks, the project root it is confined to, what it \
            structurally cannot do, and the commands the operator must run \
            themselves. Call this before promising a user anything.
            """,
            limitations: [
                "This describes APEX, not the agent calling it: APEX cannot prevent a coding agent from using its other tools on the same project.",
            ]
        ) { invocation in
            let digest = CapabilityDigest(
                apexVersion: invocation.services.apexVersion,
                protocolRevisionsSupported: MCPRevision.supported,
                protocolRevisionsUnsupported: MCPRevision.knownUnsupported,
                tools: AgentToolCatalogue.standard.names,
                projectRootConfinedTo: ".",
                executionAllowed: invocation.scope.allowsExecution,
                maximumRequestBytes: invocation.scope.limits.maximumRequestBytes,
                maximumReadBytes: invocation.scope.limits.maximumReadBytes,
                maximumContextBytes: invocation.scope.limits.maximumContextBytes,
                hostCanBuildApple: invocation.services.host.canBuildApple,
                hostCanBuildAndroid: invocation.services.host.canBuildAndroid,
                hostCanComputeDigest: invocation.services.host.canComputeDigest,
                hostDescription: invocation.services.host.platformDescription,
                serverInvocation: invocation.services.invocation,
                cannotDo: [
                    "build, test, benchmark or run anything: the module this server is built from links neither the verification engine nor the benchmark executor",
                    "write any file, including the checkpoint",
                    "read a path outside the project root the process was started with",
                    "recompute an artifact digest, which needs a hashing process",
                    "render a screen, decode an image, or reach a device, simulator or assistive technology",
                    "call a store API, a network service or a model provider",
                ],
                operatorMustRun: [
                    "apex verify --allow-build --allow-test — the only way a build or test outcome is established",
                    "apex benchmark run --allow-benchmark-execution — the only way a measurement is taken",
                    "apex certify gate --stage <stage> — recomputes declared digests and inspects artifacts",
                    "apex checkpoint create — writes the checkpoint this server can only read",
                ]
            )
            return AgentToolResult(
                summary: "APEX \(digest.apexVersion), \(digest.tools.count) read-only tools, revisions \(MCPRevision.supported.joined(separator: ", ")), execution \(digest.executionAllowed ? "allowed" : "refused")",
                structured: try JSONValue.encoding(digest)
            )
        }
    }
}

// MARK: - structured payloads

struct InventoryDigest: Codable, Sendable {
    var projectName: String
    var sourceRevision: String?
    var branch: String?
    var ecosystems: [String]
    var components: [ComponentDigest]
    var manifests: [String]
    var lockfiles: [String]
    var configurationFiles: [String]
    var productionSourceCount: Int
    var testSourceCount: Int
    var sourceCountsByLanguage: [String: Int]
    var unreadablePathCount: Int
    var symlinksNotFollowedCount: Int
    var truncated: Bool
    var notes: [String]
}

struct RuleSummary: Codable, Sendable {
    var id: String
    var version: Int
    var title: String
    var category: String
    var scope: String
    var defaultSeverity: String
    var evidenceQuality: String
    var ecosystems: [String]
    var requiresConfiguration: Bool

    init(_ descriptor: RuleDescriptor) {
        id = descriptor.id
        version = descriptor.version
        title = descriptor.title
        category = descriptor.category.rawValue
        scope = descriptor.scope.rawValue
        defaultSeverity = descriptor.defaultSeverity.rawValue
        evidenceQuality = descriptor.evidenceQuality.rawValue
        ecosystems = descriptor.ecosystems.map(\.rawValue).sorted()
        requiresConfiguration = descriptor.requiresConfiguration
    }
}

struct RuleList: Codable, Sendable {
    var rules: [RuleSummary]
}

struct RuleExplanation: Codable, Sendable {
    var id: String
    var version: Int
    var title: String
    var description: String
    var category: String
    var scope: String
    var defaultSeverity: String
    var evidenceQuality: String
    var ecosystems: [String]
    var requiredEvidence: String
    var requiresConfiguration: Bool
    var settingKeys: [String]
    var limitations: [String]
    var remediation: String
    var references: [String]

    init(_ descriptor: RuleDescriptor) {
        id = descriptor.id
        version = descriptor.version
        title = descriptor.title
        description = descriptor.description
        category = descriptor.category.rawValue
        scope = descriptor.scope.rawValue
        defaultSeverity = descriptor.defaultSeverity.rawValue
        evidenceQuality = descriptor.evidenceQuality.rawValue
        ecosystems = descriptor.ecosystems.map(\.rawValue).sorted()
        requiredEvidence = descriptor.requiredEvidence
        requiresConfiguration = descriptor.requiresConfiguration
        settingKeys = descriptor.settingKeys
        limitations = descriptor.limitations
        remediation = descriptor.remediation
        references = descriptor.references
    }
}

struct AuditDigest: Codable, Sendable {
    var policyID: String
    var passed: Bool
    var gateFailures: [String]
    var rulesEvaluated: Int
    var rulesEstablishingAbsence: Int
    var incompleteRules: [IncompleteRuleDigest]
    var findingCountsBySeverity: [String: Int]
    var findings: [FindingDigest]
    var findingsOmitted: Int
    var retrieveOmittedWith: String?
    var verificationFreshness: EvidenceFreshness
    var filesRead: Int
    var limitations: [String]
}

struct VerificationDigest: Codable, Sendable {
    var present: Bool
    var freshness: EvidenceFreshness
    var runRelativePath: String?
    var runID: String?
    var recordedAt: Date?
    var sourceRevision: String?
    var treeRevision: String?
    var overallStatus: String?
    var hostPlatform: String?
    var checks: [CheckDigest]
    var toolchains: [String]
}

struct BudgetSummary: Codable, Sendable {
    var id: String
    var benchmark: String
    var metric: String
    var statistic: String
    var maximum: Double?
    var minimum: Double?
    var machineSpecific: Bool

    init(_ budget: PerformanceBudget) {
        id = budget.id
        benchmark = budget.benchmark
        metric = budget.metric
        statistic = budget.statistic.rawValue
        maximum = budget.maximum
        minimum = budget.minimum
        machineSpecific = budget.machineSpecific
    }
}

struct PerformanceDigest: Codable, Sendable {
    var suiteDeclared: Bool
    var benchmarks: [String]
    var budgets: [BudgetSummary]
    var baselinePresent: Bool
    var baselineRunID: String?
    var baselineRecordedAt: Date?
    var baselineEnvironment: String?
    var baselineResults: [String]
    var limitations: [String]
}

struct RequirementSummary: Codable, Sendable {
    var requirement: String
    var mandatory: Bool
    var outcome: String
    var waivedFrom: String?
    var summary: String
}

struct ReleaseDigest: Codable, Sendable {
    var stage: String
    var stagesDeclared: [String]
    var passed: Bool
    var host: String
    var requirements: [RequirementSummary]
    var blockers: [String]
    var limitations: [String]
}

struct CapabilityDigest: Codable, Sendable {
    var apexVersion: String
    var protocolRevisionsSupported: [String]
    var protocolRevisionsUnsupported: [String]
    var tools: [String]
    var projectRootConfinedTo: String
    var executionAllowed: Bool
    var maximumRequestBytes: Int
    var maximumReadBytes: Int
    var maximumContextBytes: Int
    var hostCanBuildApple: Bool
    var hostCanBuildAndroid: Bool
    var hostCanComputeDigest: Bool
    var hostDescription: String
    var serverInvocation: [String]
    var cannotDo: [String]
    var operatorMustRun: [String]
}
