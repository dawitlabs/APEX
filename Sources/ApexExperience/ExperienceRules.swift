import ApexCore
import ApexDiscovery
import ApexSentinel
import Foundation

/// Reads `.apex/experience.json` and the traces it names, through the bounded,
/// root-confined reader every rule uses.
///
/// Shared by the two rules below so one audit reads each trace once.
struct ExperienceEvidence {
    enum Problem {
        case suiteMissing
        case suiteUnreadable(String)
        case suiteInvalid(String)
        case noTracesDeclared
    }

    var suite: ExperienceSuite?
    var problem: Problem?
    var traceResults: [(path: String, outcome: TraceOutcome)] = []

    enum TraceOutcome {
        case verified(TraceVerification)
        case unreadable(String)
        case invalid(String)
    }

    static func load(context: RuleContext) -> ExperienceEvidence {
        var evidence = ExperienceEvidence()
        let suitePath = ExperienceSuite.defaultRelativePath
        guard context.files.exists(suitePath) else {
            evidence.problem = .suiteMissing
            return evidence
        }
        switch context.files.text(at: suitePath) {
        case .failure(let failure):
            evidence.problem = .suiteUnreadable("\(suitePath) \(failure.describe)")
            return evidence
        case .success(let text):
            do {
                evidence.suite = try ExperienceSuite.decode(from: Data(text.utf8))
            } catch let error as ApexError {
                evidence.problem = .suiteInvalid(error.description)
                return evidence
            } catch {
                evidence.problem = .suiteInvalid(String(describing: error))
                return evidence
            }
        }
        guard let suite = evidence.suite else { return evidence }
        guard !suite.traces.isEmpty else {
            evidence.problem = .noTracesDeclared
            return evidence
        }

        for path in suite.traces.sorted() {
            switch context.files.text(at: path) {
            case .failure(let failure):
                evidence.traceResults.append((path, .unreadable("\(path) \(failure.describe)")))
            case .success(let text):
                do {
                    let imported = try TraceImport.decode(
                        data: Data(text.utf8),
                        limits: suite.limits,
                        portableArtifactPath: path
                    )
                    let verification = LifecycleVerifier.verify(
                        trace: imported.trace,
                        suite: suite,
                        effectiveProvenance: imported.effectiveProvenance,
                        suitePath: suitePath
                    )
                    evidence.traceResults.append((path, .verified(verification)))
                } catch let error as ApexError {
                    evidence.traceResults.append((path, .invalid(error.description)))
                } catch {
                    evidence.traceResults.append((path, .invalid(String(describing: error))))
                }
            }
        }
        return evidence
    }
}

/// Reports the lifecycle contracts an interaction trace shows the application
/// breaking.
///
/// Not a source pattern. It reads no Swift and no Kotlin, names no framework
/// API as a defect, and produces nothing at all unless the owner has declared
/// contracts and traces to judge against them.
public struct InteractionLifecycleRule: SentinelRule {
    public init() {}

    public static let descriptor = RuleDescriptor(
        id: "experience.lifecycle-violation",
        version: 2,
        title: "An interaction trace breaks a declared lifecycle contract",
        description: """
        Reads the traces named in .apex/experience.json, evaluates each scenario \
        against the contract that claims it, and reports every invariant the \
        events show broken: a commit after a cancellation, a superseded \
        generation completing, two holders of an exclusive resource, a resource \
        never released, feedback after a cancelled action, a decode above the \
        declared ceiling, a stale readiness callback starting playback, an \
        unsafe method retried with nothing to recognise the repeat by, a cache \
        key read under two accounts, a reconnection loop that gets faster after \
        every drop, a credential carried across a redirect. Every invariant is \
        opt-in, so a project that declares none gets no findings.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .high,
        defaultFindingCategory: .policyViolation,
        evidenceQuality: .structured,
        requiredEvidence: ".apex/experience.json declaring at least one contract and one trace path",
        limitations: [
            "Established from events the application emitted into a trace APEX read. It is not evidence of what a framework, the operating system, a display or an actuator did.",
            "A trace establishes what it reports. APEX did not record it and cannot tell whether the producer recorded everything that happened.",
            "An invariant the events could not decide is reported as inconclusive by 'apex experience validate' and produces no finding here. Absence of a finding is therefore not a pass.",
        ],
        remediation: """
        Read the violation's own detail and the events it names, then fix the \
        lifecycle it describes. Where the behaviour is deliberate, say so in the \
        contract: an operation that legitimately runs concurrently declares \
        ownership 'concurrent', and a pipeline that delivers and discards a late \
        result declares allowCompletionAfterCancellation.
        """,
        requiresConfiguration: true,
        references: [
            "Documentation/experience/lifecycle-contracts.md",
        ]
    )

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        component == nil
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let evidence = ExperienceEvidence.load(context: context)
        if let problem = evidence.problem {
            switch problem {
            case .suiteMissing:
                return .notApplicable(
                    "no \(ExperienceSuite.defaultRelativePath), so no interaction contract is declared and nothing was evaluated"
                )
            case .suiteUnreadable(let detail):
                return RuleResult(
                    outcome: .inconclusive,
                    summary: "the experience suite could not be read, so no trace was verified",
                    limitations: [detail]
                )
            case .suiteInvalid(let detail):
                return RuleResult(
                    outcome: .inconclusive,
                    summary: "the experience suite is not valid, so no trace was verified",
                    limitations: [detail]
                )
            case .noTracesDeclared:
                return .notApplicable(
                    "\(ExperienceSuite.defaultRelativePath) declares no trace path, so there is no evidence to evaluate the contracts against"
                )
            }
        }

        var findings: [Finding] = []
        var inspected: [String] = []
        var limitations: [String] = []
        var evaluatedAnything = false

        for (path, outcome) in evidence.traceResults {
            inspected.append(path)
            switch outcome {
            case .unreadable(let detail), .invalid(let detail):
                limitations.append(detail)
            case .verified(let verification):
                for scenario in verification.scenarios {
                    if !scenario.evaluatedInvariants.isEmpty { evaluatedAnything = true }
                    for violation in scenario.violations {
                        findings.append(finding(
                            context: context,
                            path: path,
                            token: "\(violation.invariantID)\u{0}\(violation.scenarioID)\u{0}\(violation.subject)",
                            message: "\(violation.invariantID): \(violation.detail)",
                            locator: "\(violation.scenarioID)/\(violation.subject)",
                            evidence: violation.eventIDs.isEmpty
                                ? nil
                                : "events \(violation.eventIDs.prefix(4).joined(separator: ", "))",
                            severity: violation.severity,
                            extraLimitations: violation.limitations
                        ))
                    }
                    for undecided in scenario.inconclusive {
                        limitations.append(
                            "\(path): \(undecided.invariantID) in '\(undecided.scenarioID)' could not be decided: \(undecided.reason)"
                        )
                    }
                }
            }
        }

        if !findings.isEmpty {
            return RuleResult(
                outcome: .findings,
                findings: findings,
                summary: "\(findings.count) lifecycle violation(s) across \(inspected.count) trace(s)",
                limitations: limitations,
                inspectedPaths: inspected
            )
        }
        if !limitations.isEmpty, !evaluatedAnything {
            return RuleResult(
                outcome: .inconclusive,
                summary: "no invariant could be evaluated over the declared traces",
                limitations: limitations,
                inspectedPaths: inspected
            )
        }
        return RuleResult(
            outcome: .passed,
            summary: "every declared invariant that the events could decide held, across \(inspected.count) trace(s)",
            limitations: limitations,
            inspectedPaths: inspected
        )
    }
}

/// Reports interaction evidence that cannot support a verdict.
///
/// The failure this exists for is a green audit that is green because the
/// evidence never arrived: a trace path that does not exist, a document over
/// the read limit, a malformed event, a scenario no contract claims, or a
/// synthetic trace standing in for a recording.
public struct InteractionEvidenceIntegrityRule: SentinelRule {
    public init() {}

    public static let descriptor = RuleDescriptor(
        id: "experience.evidence-incomplete",
        version: 1,
        title: "Declared interaction evidence is missing, malformed or weaker than required",
        description: """
        Checks that each trace named in .apex/experience.json exists, is within \
        the read limits, parses, carries no structural defect, is claimed by a \
        contract, and declares provenance at least as strong as the contract \
        requires. Absence of evidence is reported here so that it cannot be \
        mistaken for compliance elsewhere.
        """,
        category: .configuration,
        scope: .project,
        defaultSeverity: .medium,
        defaultFindingCategory: .confirmedDefect,
        evidenceQuality: .structured,
        requiredEvidence: ".apex/experience.json declaring at least one trace path",
        limitations: [
            "A trace that is present, parses and is claimed by a contract satisfies this rule. That says nothing about whether the producer recorded everything that happened.",
            "A declared provenance is a claim by whoever wrote the document. Reading it does not authenticate it.",
        ],
        remediation: """
        Produce the missing trace, or remove the path from .apex/experience.json. \
        For a scenario no contract claims, write a contract or drop the scenario. \
        For a trace declaring weaker provenance than the contract requires, \
        record one from the application rather than lowering the requirement.
        """,
        requiresConfiguration: true,
        references: [
            "Documentation/experience/interaction-evidence.md",
        ]
    )

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        component == nil
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let evidence = ExperienceEvidence.load(context: context)
        if let problem = evidence.problem {
            switch problem {
            case .suiteMissing:
                return .notApplicable("no \(ExperienceSuite.defaultRelativePath), so no interaction evidence is declared")
            case .suiteUnreadable(let detail), .suiteInvalid(let detail):
                return RuleResult(
                    outcome: .inconclusive,
                    summary: "the experience suite could not be read or is not valid",
                    limitations: [detail]
                )
            case .noTracesDeclared:
                return RuleResult(
                    outcome: .findings,
                    findings: [finding(
                        context: context,
                        path: ExperienceSuite.defaultRelativePath,
                        token: "no-traces",
                        message: "\(ExperienceSuite.defaultRelativePath) declares \(evidence.suite?.contracts.count ?? 0) contract(s) and no trace path, so no contract can ever be evaluated",
                        locator: "traces",
                        category: .policyViolation
                    )],
                    summary: "contracts are declared with no evidence to evaluate them against",
                    inspectedPaths: [ExperienceSuite.defaultRelativePath]
                )
            }
        }

        guard let suite = evidence.suite else {
            return .notApplicable("no experience suite was loaded")
        }
        var findings: [Finding] = []
        var inspected: [String] = [ExperienceSuite.defaultRelativePath]

        for (path, outcome) in evidence.traceResults {
            inspected.append(path)
            switch outcome {
            case .unreadable(let detail):
                findings.append(finding(
                    context: context,
                    path: path,
                    token: "unreadable",
                    message: "the declared trace could not be read: \(detail)",
                    locator: "traces"
                ))
            case .invalid(let detail):
                findings.append(finding(
                    context: context,
                    path: path,
                    token: "invalid",
                    message: "the declared trace is not usable evidence: \(detail)",
                    locator: "traces"
                ))
            case .verified(let verification):
                for scenario in verification.scenarios {
                    for defect in scenario.structuralDefects where defect.code != .producerDeclaredGap {
                        findings.append(finding(
                            context: context,
                            path: path,
                            token: "\(defect.code.rawValue)\u{0}\(defect.scenarioID)\u{0}\(defect.eventID ?? "")",
                            message: "\(defect.code.rawValue) in scenario '\(defect.scenarioID)': \(defect.detail)",
                            locator: defect.eventID.map { "\(defect.scenarioID)/\($0)" } ?? defect.scenarioID
                        ))
                    }
                    if scenario.outcome == .notApplicable {
                        findings.append(finding(
                            context: context,
                            path: path,
                            token: "unclaimed\u{0}\(scenario.scenarioID)",
                            message: "scenario '\(scenario.scenarioID)' is recorded and no contract in \(ExperienceSuite.defaultRelativePath) claims it, so its \(scenario.eventCount) events establish nothing",
                            locator: scenario.scenarioID,
                            severity: .low,
                            category: .configurationObservation
                        ))
                    }
                    if scenario.outcome == .noInvariantDeclared, let contractID = scenario.contractID {
                        findings.append(finding(
                            context: context,
                            path: ExperienceSuite.defaultRelativePath,
                            token: "empty-contract\u{0}\(contractID)",
                            message: "contract '\(contractID)' claims scenario '\(scenario.scenarioID)' and declares no invariant it could fail",
                            locator: "contracts/\(contractID)",
                            category: .policyViolation
                        ))
                    }
                }
                for contract in suite.contracts {
                    guard let required = contract.requiredDeclaredProvenance,
                          verification.declaredProvenance.strength < required.strength,
                          verification.scenarios.contains(where: { $0.contractID == contract.id }) else { continue }
                    findings.append(finding(
                        context: context,
                        path: path,
                        token: "provenance\u{0}\(contract.id)",
                        message: "contract '\(contract.id)' requires evidence declared '\(required.rawValue)' or stronger, and this trace declares '\(verification.declaredProvenance.rawValue)'",
                        locator: "declaredProvenance",
                        severity: .high,
                        category: .policyViolation
                    ))
                }
            }
        }

        guard findings.isEmpty else {
            return RuleResult(
                outcome: .findings,
                findings: findings,
                summary: "\(findings.count) problem(s) with the declared interaction evidence",
                inspectedPaths: inspected
            )
        }
        return .passed(
            "\(evidence.traceResults.count) declared trace(s) are present, parse, carry no structural defect and are claimed by a contract",
            inspected: inspected
        )
    }
}

/// The experience rules this module ships, composed by the CLI alongside the
/// universal and ecosystem rules.
public enum ExperienceSentinelRules {
    public static let all: [any SentinelRule] = [
        InteractionLifecycleRule(),
        InteractionEvidenceIntegrityRule(),
    ]
}
