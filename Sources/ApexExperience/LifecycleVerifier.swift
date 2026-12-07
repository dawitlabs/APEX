import ApexCore
import ApexPerformance
import Foundation

/// One invariant the application broke, at one place.
public struct ExperienceViolation: Codable, Sendable, Equatable {
    public var invariantID: String
    public var scenarioID: String
    public var severity: FindingSeverity
    /// What the violation is about: an interaction, an operation, or a resource
    /// owner token. Never a raw account identifier.
    public var subject: String
    public var detail: String
    /// The events that establish it, so a reader can find them in the trace.
    public var eventIDs: [String]
    public var limitations: [String]

    public init(
        invariantID: String,
        scenarioID: String,
        severity: FindingSeverity,
        subject: String,
        detail: String,
        eventIDs: [String] = [],
        limitations: [String] = []
    ) {
        self.invariantID = invariantID
        self.scenarioID = scenarioID
        self.severity = severity
        self.subject = subject
        self.detail = detail
        self.eventIDs = eventIDs
        self.limitations = limitations
    }

    /// Deterministic order, so two runs over one trace produce byte-identical
    /// reports: worst severity first, then invariant, subject and event ids.
    public static func ordered(_ violations: [ExperienceViolation]) -> [ExperienceViolation] {
        violations.sorted { lhs, rhs in
            if lhs.severity.rank != rhs.severity.rank { return lhs.severity.rank < rhs.severity.rank }
            if lhs.scenarioID != rhs.scenarioID { return lhs.scenarioID < rhs.scenarioID }
            if lhs.invariantID != rhs.invariantID { return lhs.invariantID < rhs.invariantID }
            if lhs.subject != rhs.subject { return lhs.subject < rhs.subject }
            return lhs.eventIDs.joined(separator: ",") < rhs.eventIDs.joined(separator: ",")
        }
    }
}

/// An invariant that was declared but could not be decided, and why.
///
/// This is the type that stops a missing event from reading as compliance.
public struct ExperienceInconclusive: Codable, Sendable, Equatable {
    public var invariantID: String
    public var scenarioID: String
    public var subject: String?
    public var reason: String

    public init(invariantID: String, scenarioID: String, subject: String? = nil, reason: String) {
        self.invariantID = invariantID
        self.scenarioID = scenarioID
        self.subject = subject
        self.reason = reason
    }
}

/// What verifying one scenario established.
public enum ScenarioOutcome: String, Codable, Sendable, CaseIterable {
    /// Every invariant the contract declared was evaluated, and all held.
    case verified
    /// At least one declared invariant was broken.
    case violations
    /// Every declared invariant was evaluated, but a missing event or a clock
    /// -domain split left at least one undecided. Not a pass.
    case inconclusive
    /// No contract applies to this scenario, so nothing was checked. Not a pass.
    case notApplicable = "not_applicable"
    /// A contract applies and declares no invariant, so it could not fail.
    case noInvariantDeclared = "no_invariant_declared"
    /// The trace itself is defective, so the events cannot establish behaviour.
    case evidenceDefective = "evidence_defective"

    /// Only `verified` is a positive result.
    public var establishesCompliance: Bool { self == .verified }

    /// Outcomes that must stop anybody describing the scenario as verified.
    public var withholdsAssurance: Bool { self != .verified }

    /// Outcomes that are an actual problem rather than an absence of evidence.
    public var isAdverse: Bool {
        self == .violations || self == .evidenceDefective
    }
}

public struct ScenarioVerification: Codable, Sendable, Equatable {
    public var scenarioID: String
    public var title: String
    public var contractID: String?
    public var outcome: ScenarioOutcome
    public var summary: String
    public var eventCount: Int
    public var clockIDs: [String]
    /// Invariant ids actually evaluated for this scenario. An invariant absent
    /// from this list established nothing.
    public var evaluatedInvariants: [String]
    public var violations: [ExperienceViolation]
    public var inconclusive: [ExperienceInconclusive]
    public var structuralDefects: [TraceDefect]
    public var measurements: [MetricObservation]
    /// Metric ids the contract required, whether or not they were produced.
    public var requiredMetrics: [String]
    public var missingRequiredMetrics: [String]
    public var limitations: [String]

    public init(
        scenarioID: String,
        title: String,
        contractID: String? = nil,
        outcome: ScenarioOutcome,
        summary: String,
        eventCount: Int,
        clockIDs: [String],
        evaluatedInvariants: [String] = [],
        violations: [ExperienceViolation] = [],
        inconclusive: [ExperienceInconclusive] = [],
        structuralDefects: [TraceDefect] = [],
        measurements: [MetricObservation] = [],
        requiredMetrics: [String] = [],
        missingRequiredMetrics: [String] = [],
        limitations: [String] = []
    ) {
        self.scenarioID = scenarioID
        self.title = title
        self.contractID = contractID
        self.outcome = outcome
        self.summary = summary
        self.eventCount = eventCount
        self.clockIDs = clockIDs
        self.evaluatedInvariants = evaluatedInvariants
        self.violations = violations
        self.inconclusive = inconclusive
        self.structuralDefects = structuralDefects
        self.measurements = measurements
        self.requiredMetrics = requiredMetrics
        self.missingRequiredMetrics = missingRequiredMetrics
        self.limitations = limitations
    }
}

/// What verifying one trace established.
public struct TraceVerification: Codable, Sendable, Equatable {
    public var traceID: String
    public var schemaVersion: Int
    public var producer: TraceProducer
    /// What APEX did with the document. Always `imported` for a trace read from
    /// a file, because APEX instruments nothing and records nothing itself.
    public var effectiveProvenance: TraceProvenance
    /// What the producer claimed. Reading a claim does not authenticate it.
    public var declaredProvenance: TraceProvenance
    public var projectName: String?
    public var suitePath: String?
    public var scenarios: [ScenarioVerification]
    public var limitations: [String]

    public init(
        traceID: String,
        schemaVersion: Int,
        producer: TraceProducer,
        effectiveProvenance: TraceProvenance,
        declaredProvenance: TraceProvenance,
        projectName: String? = nil,
        suitePath: String? = nil,
        scenarios: [ScenarioVerification],
        limitations: [String] = []
    ) {
        self.traceID = traceID
        self.schemaVersion = schemaVersion
        self.producer = producer
        self.effectiveProvenance = effectiveProvenance
        self.declaredProvenance = declaredProvenance
        self.projectName = projectName
        self.suitePath = suitePath
        self.scenarios = scenarios
        self.limitations = limitations
    }

    public var allViolations: [ExperienceViolation] {
        ExperienceViolation.ordered(scenarios.flatMap(\.violations))
    }

    public var totalEventCount: Int {
        scenarios.reduce(0) { $0 + $1.eventCount }
    }

    /// A verification where nothing was verified is not a success.
    ///
    /// `apex experience validate` exits 1 for a violation, for a defective
    /// trace, and for an inconclusive or unchecked scenario. The last of those
    /// is the point: a trace with no contract, or one missing the events its
    /// contract needs, must not look like a clean run.
    public var exitCode: ApexExitCode {
        if scenarios.isEmpty { return .usageError }
        if scenarios.contains(where: { $0.outcome.isAdverse }) { return .verificationFailed }
        if scenarios.contains(where: { $0.outcome.withholdsAssurance }) { return .verificationFailed }
        return .success
    }
}

/// Evaluates declared lifecycle contracts against a trace's events.
///
/// Every invariant is opt-in and every one of them names what it could not
/// decide. The two failure modes this is written against are reporting a pass
/// for a contract nobody declared, and reporting a pass because the event that
/// would have proved the defect was never recorded.
public enum LifecycleVerifier {
    public static func verify(
        trace: InteractionTrace,
        suite: ExperienceSuite,
        effectiveProvenance: TraceProvenance,
        projectName: String? = nil,
        suitePath: String? = ExperienceSuite.defaultRelativePath
    ) -> TraceVerification {
        let scenarios = trace.scenarios.map { scenario in
            verify(
                scenario: scenario,
                contract: suite.contract(forScenario: scenario.scenarioID, declared: scenario.contractID),
                limits: suite.limits,
                declaredProvenance: trace.declaredProvenance
            )
        }
        var limitations = trace.limitations
        limitations.append(
            "This trace establishes what it reports. APEX read a document: it did not record these events, did not run the application, and cannot tell whether the producer recorded everything that happened or recorded it truthfully."
        )
        if effectiveProvenance != trace.declaredProvenance {
            limitations.append(
                "The producer declared provenance '\(trace.declaredProvenance.rawValue)'. APEX read the document rather than recording it, so the effective provenance is '\(effectiveProvenance.rawValue)' and the claim is kept as declaredProvenance."
            )
        }
        return TraceVerification(
            traceID: trace.traceID,
            schemaVersion: trace.schemaVersion,
            producer: trace.producer,
            effectiveProvenance: effectiveProvenance,
            declaredProvenance: trace.declaredProvenance,
            projectName: projectName,
            suitePath: suitePath,
            scenarios: scenarios,
            limitations: limitations
        )
    }

    public static func verify(
        scenario: InteractionScenario,
        contract: ScenarioContract?,
        limits: TraceLimits,
        declaredProvenance: TraceProvenance
    ) -> ScenarioVerification {
        let index = ScenarioIndex(scenario: scenario)
        let defects = TraceValidator.validate(scenario: scenario, limits: limits)
        let measurements = ScenarioMeasurement.derive(scenario: scenario, contract: contract)
        let clockIDs = scenario.usedClockIDs

        guard let contract else {
            return ScenarioVerification(
                scenarioID: scenario.scenarioID,
                title: scenario.title,
                outcome: .notApplicable,
                summary: "no contract in \(ExperienceSuite.defaultRelativePath) matches this scenario, so no invariant was evaluated",
                eventCount: scenario.events.count,
                clockIDs: clockIDs,
                structuralDefects: defects,
                measurements: measurements,
                limitations: [
                    "A scenario with no contract establishes nothing about the application's lifecycle. It is reported as not applicable, never as a pass.",
                ]
            )
        }

        if contract.declaresNoInvariant {
            return ScenarioVerification(
                scenarioID: scenario.scenarioID,
                title: scenario.title,
                contractID: contract.id,
                outcome: .noInvariantDeclared,
                summary: "contract '\(contract.id)' declares no invariant, so it could not have failed",
                eventCount: scenario.events.count,
                clockIDs: clockIDs,
                structuralDefects: defects,
                measurements: measurements,
                limitations: [
                    "An empty contract would make every scenario compliant. It is reported rather than treated as a pass.",
                ]
            )
        }

        var state = Evaluation(scenarioID: scenario.scenarioID)
        evaluateEvidence(
            &state,
            contract: contract,
            declaredProvenance: declaredProvenance,
            measurements: measurements
        )
        evaluateInteractions(&state, index: index, contract: contract)
        evaluateOperations(&state, index: index, contract: contract)
        evaluateResources(&state, index: index, contract: contract)
        evaluateReliability(&state, index: index, contract: contract)
        evaluateNetwork(&state, index: index, contract: contract)
        evaluateHaptics(&state, index: index, contract: contract)
        evaluateMotion(&state, index: index, scenario: scenario, contract: contract)
        evaluateImages(&state, index: index, contract: contract)
        evaluatePlayback(&state, index: index, contract: contract)
        evaluateAuthorization(&state, index: index, contract: contract)

        let blockingDefects = defects.filter { $0.code != .producerDeclaredGap }
        let outcome: ScenarioOutcome
        let summary: String
        if !blockingDefects.isEmpty {
            outcome = .evidenceDefective
            summary = "the trace carries \(blockingDefects.count) structural defect(s), so its events cannot establish how the application behaved"
        } else if !state.violations.isEmpty {
            outcome = .violations
            summary = "\(state.violations.count) violation(s) of contract '\(contract.id)' across \(state.evaluated.count) evaluated invariant(s)"
        } else if !state.inconclusive.isEmpty {
            outcome = .inconclusive
            summary = "\(state.inconclusive.count) declared invariant(s) could not be decided from these events; \(state.evaluated.count) were evaluated"
        } else if state.evaluated.isEmpty {
            outcome = .noInvariantDeclared
            summary = "contract '\(contract.id)' applies but none of its invariants had anything in scope to evaluate"
        } else {
            outcome = .verified
            summary = "\(state.evaluated.count) invariant(s) of contract '\(contract.id)' evaluated and held"
        }

        var limitations: [String] = [
            "Every verdict is about events the application emitted. Nothing here establishes what a framework, an operating system, a display or an actuator did.",
        ]
        for gap in scenario.knownGaps {
            limitations.append("The producer declared a gap in this recording: \(gap)")
        }
        if clockIDs.count > 1 {
            limitations.append(
                "The scenario uses \(clockIDs.count) clock domains (\(clockIDs.joined(separator: ", "))). APEX orders events only inside a domain, so an invariant whose subject spans two of them is inconclusive rather than decided."
            )
        }

        return ScenarioVerification(
            scenarioID: scenario.scenarioID,
            title: scenario.title,
            contractID: contract.id,
            outcome: outcome,
            summary: summary,
            eventCount: scenario.events.count,
            clockIDs: clockIDs,
            evaluatedInvariants: state.evaluated.sorted(),
            violations: ExperienceViolation.ordered(state.violations),
            inconclusive: state.inconclusive,
            structuralDefects: defects,
            measurements: measurements,
            requiredMetrics: contract.requiredMetrics,
            missingRequiredMetrics: state.missingRequiredMetrics,
            limitations: limitations
        )
    }

    // MARK: evaluation state

    struct Evaluation {
        let scenarioID: String
        var violations: [ExperienceViolation] = []
        var inconclusive: [ExperienceInconclusive] = []
        var evaluated: Set<String> = []
        var missingRequiredMetrics: [String] = []

        mutating func evaluated(_ descriptor: InvariantDescriptor) {
            evaluated.insert(descriptor.id)
        }

        mutating func violate(
            _ descriptor: InvariantDescriptor,
            subject: String,
            detail: String,
            eventIDs: [String]
        ) {
            evaluated.insert(descriptor.id)
            violations.append(ExperienceViolation(
                invariantID: descriptor.id,
                scenarioID: scenarioID,
                severity: descriptor.defaultSeverity,
                subject: subject,
                detail: detail,
                eventIDs: eventIDs,
                limitations: descriptor.limitations
            ))
        }

        mutating func undecided(_ descriptor: InvariantDescriptor, subject: String?, reason: String) {
            inconclusive.append(ExperienceInconclusive(
                invariantID: descriptor.id,
                scenarioID: scenarioID,
                subject: subject,
                reason: reason
            ))
        }
    }

    // MARK: evidence

    private static func evaluateEvidence(
        _ state: inout Evaluation,
        contract: ScenarioContract,
        declaredProvenance: TraceProvenance,
        measurements: [MetricObservation]
    ) {
        if let required = contract.requiredDeclaredProvenance {
            let descriptor = InvariantCatalogue.provenanceInsufficient
            state.evaluated(descriptor)
            if declaredProvenance.strength < required.strength {
                state.violate(
                    descriptor,
                    subject: "trace",
                    detail: "the contract requires evidence declared '\(required.rawValue)' or stronger; the producer declared '\(declaredProvenance.rawValue)'",
                    eventIDs: []
                )
            }
        }

        guard !contract.requiredMetrics.isEmpty else { return }
        let descriptor = InvariantCatalogue.requiredMetricMissing
        state.evaluated(descriptor)
        for metricID in contract.requiredMetrics {
            let observation = measurements.first { $0.metricID == metricID }
            guard let observation, observation.provenance.carriesValue, observation.value != nil else {
                state.missingRequiredMetrics.append(metricID)
                let reason = observation?.detail ?? "the scenario produced no observation of it at all"
                state.violate(
                    descriptor,
                    subject: metricID,
                    detail: "required measurement '\(metricID)' is not available: \(reason)",
                    eventIDs: []
                )
                continue
            }
        }
    }

    // MARK: interactions

    private static func evaluateInteractions(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        contract: ScenarioContract
    ) {
        guard contract.requireInteractionTerminalEvent else { return }
        let missing = InvariantCatalogue.interactionTerminalMissing
        let duplicate = InvariantCatalogue.duplicateCommit
        let afterCancel = InvariantCatalogue.commitAfterCancellation
        state.evaluated(missing)
        state.evaluated(duplicate)
        state.evaluated(afterCancel)

        for group in index.interactions {
            guard group.first(.interactionStarted) != nil else { continue }
            let commits = group.all([.interactionCommitted])
            let cancels = group.all([.interactionCancelled])

            if commits.isEmpty, cancels.isEmpty {
                state.violate(
                    missing,
                    subject: group.subject,
                    detail: "interaction '\(group.subject)' started and the scenario records neither a commit nor a cancellation",
                    eventIDs: group.events.map(\.id)
                )
            }
            if commits.count > 1 {
                state.violate(
                    duplicate,
                    subject: group.subject,
                    detail: "interaction '\(group.subject)' recorded \(commits.count) commits",
                    eventIDs: commits.map(\.id)
                )
            }
            guard let firstCancel = cancels.first else { continue }
            guard group.isSingleClockDomain else {
                state.undecided(
                    afterCancel,
                    subject: group.subject,
                    reason: "the interaction's events span \(group.clockIDs.count) clock domains, so APEX cannot establish whether the commit came after the cancellation"
                )
                continue
            }
            let late = commits.filter { $0.timestampNanoseconds > firstCancel.timestampNanoseconds }
            guard let offender = late.first else { continue }
            state.violate(
                afterCancel,
                subject: group.subject,
                detail: "interaction '\(group.subject)' was cancelled and then committed",
                eventIDs: [firstCancel.id, offender.id]
            )
        }
    }

    // MARK: operations

    private static func evaluateOperations(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        contract: ScenarioContract
    ) {
        for group in index.operations {
            guard let operationContract = contract.operationContract(for: group.subject) else { continue }

            let reentry = InvariantCatalogue.terminalReentry
            state.evaluated(reentry)
            var terminalEvent: InteractionEvent?
            for event in group.events {
                // A retry reopens the operation, which is the one legitimate
                // way work continues after a terminal event: started, failed,
                // retried, completed is a successful retry and not a defect.
                if event.kind == .operationRetried {
                    terminalEvent = nil
                    continue
                }
                let reopens = event.kind == .operationStarted || event.kind == .operationSuperseded
                // A second terminal event of a *different* kind with no retry
                // between them is the same defect: a timeout followed by a
                // completion is an answer to work that was declared over. Two
                // completions are left to duplicateCompletion, which says so
                // more precisely.
                let contradicts = event.kind.isOperationTerminal && event.kind != terminalEvent?.kind
                if let terminal = terminalEvent, reopens || contradicts {
                    state.violate(
                        reentry,
                        subject: group.subject,
                        detail: "operation '\(group.subject)' reached \(terminal.kind.rawValue) and then recorded \(event.kind.rawValue), with no operation.retried between them",
                        eventIDs: [terminal.id, event.id]
                    )
                    break
                }
                if event.kind.isOperationTerminal, terminalEvent == nil { terminalEvent = event }
            }

            if operationContract.requireTerminalEvent {
                let missing = InvariantCatalogue.operationTerminalMissing
                state.evaluated(missing)
                let started = group.first(.operationStarted) != nil
                if started, terminalEvent == nil {
                    state.violate(
                        missing,
                        subject: group.subject,
                        detail: "operation '\(group.subject)' started and the scenario records no completion, failure or cancellation",
                        eventIDs: group.events.map(\.id)
                    )
                }
            }

            let completions = group.all([.operationCompleted])
            if !operationContract.allowDuplicateCompletion {
                let duplicate = InvariantCatalogue.duplicateCompletion
                state.evaluated(duplicate)
                if completions.count > 1 {
                    state.violate(
                        duplicate,
                        subject: group.subject,
                        detail: "operation '\(group.subject)' recorded \(completions.count) completions",
                        eventIDs: completions.map(\.id)
                    )
                }
            }

            if !operationContract.allowCompletionAfterCancellation {
                let descriptor = InvariantCatalogue.completionAfterCancellation
                state.evaluated(descriptor)
                // Either the operation was cancelled, or the interaction that
                // owns it was. A tap abandoned while its request is still in
                // flight is the commoner defect of the two, and the contract's
                // allowCompletionAfterCancellation does not distinguish them.
                let owningInteraction = group.events.compactMap(\.interactionID).first
                let interactionGroup = owningInteraction.flatMap { subject in
                    index.interactions.first { $0.subject == subject }
                }
                let cancellations = group.all([.operationCancelled])
                    + (interactionGroup?.all([.interactionCancelled]) ?? [])
                let earliest = cancellations.min { $0.timestampNanoseconds < $1.timestampNanoseconds }
                if let cancellation = earliest {
                    let domains = Set(group.clockIDs).union([cancellation.clockID])
                    if domains.count == 1 {
                        let late = completions.filter { $0.timestampNanoseconds > cancellation.timestampNanoseconds }
                        if let offender = late.first {
                            let what = cancellation.kind == .operationCancelled
                                ? "operation '\(group.subject)' was cancelled and then completed"
                                : "operation '\(group.subject)' completed after interaction '\(cancellation.interactionID ?? "?")' was cancelled"
                            state.violate(
                                descriptor,
                                subject: group.subject,
                                detail: what,
                                eventIDs: [cancellation.id, offender.id]
                            )
                        }
                    } else {
                        state.undecided(
                            descriptor,
                            subject: group.subject,
                            reason: "the completion and the cancellation span \(domains.count) clock domains, so APEX cannot establish whether the completion came after the cancellation"
                        )
                    }
                }
            }
        }

        let latestIntentContracts = contract.operations.filter { $0.ownership == .latestIntent }
        guard !latestIntentContracts.isEmpty else { return }
        let descriptor = InvariantCatalogue.staleGeneration
        state.evaluated(descriptor)
        for group in index.operations {
            guard let operationContract = contract.operationContract(for: group.subject),
                  operationContract.ownership == .latestIntent else { continue }
            let generations = group.events.compactMap(\.generation)
            if generations.isEmpty {
                state.undecided(
                    descriptor,
                    subject: group.subject,
                    reason: "the contract declares latest-intent ownership and no event for this operation carries a generation, so nothing can be established about which intent is newest"
                )
            }
        }
        for stale in staleCompletionEvents(index: index, contract: contract) {
            state.violate(
                descriptor,
                subject: stale.operationID,
                detail: stale.detail,
                eventIDs: stale.eventIDs
            )
        }
    }

    struct StaleCompletion: Sendable {
        var operationID: String
        var detail: String
        var eventIDs: [String]
    }

    /// Completions of a generation already superseded when they landed.
    ///
    /// Evaluated across the whole scenario on one clock domain at a time: the
    /// newest generation started anywhere in the scenario before the completion
    /// is what makes an older one stale, so this cannot be decided inside one
    /// operation group alone.
    static func staleCompletionEvents(
        index: ScenarioIndex,
        contract: ScenarioContract
    ) -> [StaleCompletion] {
        var results: [StaleCompletion] = []
        let starts = index.orderedEvents.filter { event in
            guard event.kind == .operationStarted, let id = event.operationID else { return false }
            guard let operationContract = contract.operationContract(for: id) else { return false }
            return operationContract.ownership == .latestIntent && event.generation != nil
        }
        guard !starts.isEmpty else { return [] }

        for event in index.orderedEvents {
            guard event.kind == .operationCompleted,
                  let operationID = event.operationID,
                  let generation = event.generation,
                  let operationContract = contract.operationContract(for: operationID),
                  operationContract.ownership == .latestIntent else { continue }
            let newer = starts.filter { start in
                start.clockID == event.clockID
                    && start.timestampNanoseconds <= event.timestampNanoseconds
                    && (start.generation ?? Int.min) > generation
            }
            guard let newest = newer.max(by: { ($0.generation ?? Int.min) < ($1.generation ?? Int.min) }) else {
                continue
            }
            results.append(StaleCompletion(
                operationID: operationID,
                detail: "operation '\(operationID)' completed at generation \(generation) after generation \(newest.generation ?? 0) had already started; the contract declares latest-intent ownership",
                eventIDs: [newest.id, event.id]
            ))
        }
        return results
    }

    // MARK: resources

    private static func evaluateResources(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        contract: ScenarioContract
    ) {
        for group in index.resources {
            guard let resourceContract = contract.resourceContract(for: group.subject) else { continue }

            if resourceContract.exclusive {
                let descriptor = InvariantCatalogue.exclusiveOverlap
                state.evaluated(descriptor)
                guard group.isSingleClockDomain else {
                    state.undecided(
                        descriptor,
                        subject: group.subject,
                        reason: "the resource's events span \(group.clockIDs.count) clock domains, so APEX cannot establish whether two holds overlapped"
                    )
                    continue
                }
                var holder: InteractionEvent?
                for event in group.events {
                    switch event.kind {
                    case .resourceAcquired:
                        if let existing = holder {
                            state.violate(
                                descriptor,
                                subject: group.subject,
                                detail: "resource '\(group.subject)' was acquired by \(ExperienceRedaction.ownerToken(event.resourceOwner)) while \(ExperienceRedaction.ownerToken(existing.resourceOwner)) still held it, and the contract declares it exclusive",
                                eventIDs: [existing.id, event.id]
                            )
                        }
                        holder = event
                    case .resourceReleased:
                        holder = nil
                    case .resourceTransferred:
                        holder = event
                    default:
                        continue
                    }
                }
            }

            if resourceContract.requireReleaseWithinScenario {
                let descriptor = InvariantCatalogue.releaseMissing
                state.evaluated(descriptor)
                let acquisitions = group.all([.resourceAcquired])
                let releases = group.all([.resourceReleased, .resourceTransferred])
                if !acquisitions.isEmpty, releases.count < acquisitions.count {
                    state.violate(
                        descriptor,
                        subject: group.subject,
                        detail: "resource '\(group.subject)' was acquired \(acquisitions.count) time(s) and released or transferred \(releases.count) time(s) inside the scenario",
                        eventIDs: acquisitions.map(\.id)
                    )
                }
            }

            guard let scope = resourceContract.ownerScope, scope == .account || scope == .session else { continue }
            let descriptor = InvariantCatalogue.ownerChangeWithoutTransfer
            state.evaluated(descriptor)
            let owned = group.events.filter { $0.resourceOwner != nil }
            let identified = owned.filter { $0.resourceOwner?.identifier != nil }
            if identified.count < owned.count || owned.isEmpty {
                state.undecided(
                    descriptor,
                    subject: group.subject,
                    reason: "\(owned.count - identified.count) of \(max(owned.count, 1)) owner-bearing event(s) carry no owner identifier. An absent identifier is not evidence that the resource was shared"
                )
                continue
            }
            guard group.isSingleClockDomain else {
                state.undecided(
                    descriptor,
                    subject: group.subject,
                    reason: "the resource's events span \(group.clockIDs.count) clock domains, so APEX cannot establish the order ownership changed in"
                )
                continue
            }
            var currentOwner: String?
            var previousEvent: InteractionEvent?
            for event in identified {
                let token = ExperienceRedaction.ownerToken(event.resourceOwner)
                if event.kind == .resourceTransferred {
                    currentOwner = token
                    previousEvent = event
                    continue
                }
                if let currentOwner, currentOwner != token {
                    state.violate(
                        descriptor,
                        subject: group.subject,
                        detail: "resource '\(group.subject)' is scoped to one \(scope.rawValue) and moved from \(currentOwner) to \(token) with no resource.transferred between",
                        eventIDs: [previousEvent?.id, event.id].compactMap { $0 }
                    )
                    break
                }
                currentOwner = token
                previousEvent = event
            }
        }
    }

    // MARK: haptics

    private static func evaluateHaptics(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        contract: ScenarioContract
    ) {
        let policy = contract.haptics
        guard policy.isConfigured else { return }

        if policy.forbidDuplicatePerInteraction {
            let descriptor = InvariantCatalogue.hapticDuplicate
            state.evaluated(descriptor)
            for group in index.interactions {
                let emissions = group.all([.hapticEmitted])
                guard emissions.count > 1 else { continue }
                state.violate(
                    descriptor,
                    subject: group.subject,
                    detail: "interaction '\(group.subject)' emitted feedback \(emissions.count) times",
                    eventIDs: emissions.map(\.id)
                )
            }
        }

        if policy.forbidAfterCancellation {
            let descriptor = InvariantCatalogue.hapticAfterCancellation
            state.evaluated(descriptor)
            for group in index.interactions {
                guard let cancellation = group.first(.interactionCancelled) else { continue }
                guard group.isSingleClockDomain else {
                    state.undecided(
                        descriptor,
                        subject: group.subject,
                        reason: "the interaction's events span \(group.clockIDs.count) clock domains, so APEX cannot establish whether the feedback came after the cancellation"
                    )
                    continue
                }
                let late = group.all([.hapticEmitted]).filter {
                    $0.timestampNanoseconds > cancellation.timestampNanoseconds
                }
                guard let offender = late.first else { continue }
                state.violate(
                    descriptor,
                    subject: group.subject,
                    detail: "interaction '\(group.subject)' was cancelled and then emitted feedback",
                    eventIDs: [cancellation.id, offender.id]
                )
            }
        }

        guard policy.forbidAgainstUserPreference else { return }
        let descriptor = InvariantCatalogue.hapticAgainstPreference
        let emissions = index.orderedEvents.filter { $0.kind == .hapticEmitted }
        guard !emissions.isEmpty else { return }
        state.evaluated(descriptor)
        let withPreference = emissions.filter { $0.attributes?.hapticUserPreferenceEnabled != nil }
        if withPreference.count < emissions.count {
            state.undecided(
                descriptor,
                subject: nil,
                reason: "\(emissions.count - withPreference.count) of \(emissions.count) haptic.emitted event(s) do not record hapticUserPreferenceEnabled, so nothing is known about the preference at that moment"
            )
        }
        for event in withPreference where event.attributes?.hapticUserPreferenceEnabled == false {
            state.violate(
                descriptor,
                subject: event.interactionID ?? event.id,
                detail: "feedback was emitted with the event's own hapticUserPreferenceEnabled recorded as false",
                eventIDs: [event.id]
            )
        }
    }

    // MARK: authorization

    /// Every clause here answers the same question: was the application allowed
    /// to do this, on whose behalf, and was it still allowed at the moment it
    /// did it. The answer is drawn from events the application emitted about
    /// its own authorization state, so a satisfied clause establishes that the
    /// application's own account is internally consistent and nothing more.
    private static func evaluateAuthorization(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        contract: ScenarioContract
    ) {
        let policy = contract.authorization
        guard policy.isConfigured else { return }
        let scopes = index.authorizations
        guard !scopes.isEmpty else { return }

        if policy.requireGrantBeforeUse {
            let descriptor = InvariantCatalogue.authorizationUseWithoutGrant
            state.evaluated(descriptor)
            for group in scopes {
                let uses = group.all([.authorizationUsed])
                guard !uses.isEmpty else { continue }
                guard let grant = group.first(.authorizationGranted) else {
                    state.violate(
                        descriptor,
                        subject: group.subject,
                        detail: "'\(group.subject)' was used \(uses.count) time(s) and the scenario records no grant for it",
                        eventIDs: uses.map(\.id)
                    )
                    continue
                }
                guard group.isSingleClockDomain else {
                    state.undecided(
                        descriptor,
                        subject: group.subject,
                        reason: "the grant and the use of '\(group.subject)' span \(group.clockIDs.count) clock domains, so APEX cannot establish that the grant came first"
                    )
                    continue
                }
                let early = uses.filter { $0.timestampNanoseconds < grant.timestampNanoseconds }
                guard let offender = early.first else { continue }
                state.violate(
                    descriptor,
                    subject: group.subject,
                    detail: "'\(group.subject)' was used before the grant it depends on",
                    eventIDs: [offender.id, grant.id]
                )
            }
        }

        if policy.forbidUseAfterRevocation {
            let descriptor = InvariantCatalogue.authorizationUseAfterRevocation
            state.evaluated(descriptor)
            for group in scopes {
                guard let revocation = group.first(.authorizationRevoked) else { continue }
                guard group.isSingleClockDomain else {
                    state.undecided(
                        descriptor,
                        subject: group.subject,
                        reason: "the revocation and the use of '\(group.subject)' span \(group.clockIDs.count) clock domains, so APEX cannot establish which came first"
                    )
                    continue
                }
                let late = group.all([.authorizationUsed]).filter {
                    $0.timestampNanoseconds > revocation.timestampNanoseconds
                }
                // A grant after the revocation is a re-grant, and a use after
                // that one is authorized again. Only uses with no intervening
                // grant are violations.
                let regrant = group.all([.authorizationGranted]).filter {
                    $0.timestampNanoseconds > revocation.timestampNanoseconds
                }.map(\.timestampNanoseconds).min()
                let unauthorized = late.filter { use in
                    guard let regrant else { return true }
                    return use.timestampNanoseconds < regrant
                }
                guard let offender = unauthorized.first else { continue }
                state.violate(
                    descriptor,
                    subject: group.subject,
                    detail: "'\(group.subject)' was revoked and then used \(unauthorized.count) time(s) with no grant in between",
                    eventIDs: [revocation.id, offender.id]
                )
            }
        }

        guard policy.requireGrantOwnerMatch else { return }
        let descriptor = InvariantCatalogue.authorizationOwnerMismatch
        state.evaluated(descriptor)
        for group in scopes {
            let uses = group.all([.authorizationUsed])
            guard !uses.isEmpty else { continue }
            guard let grant = group.first(.authorizationGranted),
                  let grantedOwner = grant.resourceOwner,
                  let granted = grantedOwner.identifier
            else {
                state.undecided(
                    descriptor,
                    subject: group.subject,
                    reason: "no grant for '\(group.subject)' names an owner, so there is nothing to compare a use against"
                )
                continue
            }
            let unowned = uses.filter { $0.resourceOwner?.identifier == nil }
            if !unowned.isEmpty {
                state.undecided(
                    descriptor,
                    subject: group.subject,
                    reason: "\(unowned.count) of \(uses.count) use(s) of '\(group.subject)' name no owner, so nothing is known about whose authorization was spent"
                )
            }
            for use in uses where use.resourceOwner?.identifier != nil
                && use.resourceOwner?.identifier != granted {
                state.violate(
                    descriptor,
                    subject: group.subject,
                    detail: "'\(group.subject)' was granted to \(ExperienceRedaction.ownerToken(grantedOwner)) and used by \(ExperienceRedaction.ownerToken(use.resourceOwner))",
                    eventIDs: [grant.id, use.id]
                )
            }
        }
    }

    // MARK: motion

    private static func evaluateMotion(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        scenario: InteractionScenario,
        contract: ScenarioContract
    ) {
        let policy = contract.motion
        guard policy.isConfigured else { return }

        if policy.requireReducedMotionAlternative {
            let descriptor = InvariantCatalogue.reducedMotionAlternativeMissing
            let animations = index.orderedEvents.filter { $0.kind == .animationStarted }
            if !animations.isEmpty {
                let fromEvents = index.orderedEvents
                    .filter { $0.kind == .accessibilityPreferenceObserved }
                    .compactMap { $0.attributes?.reducedMotionEnabled }
                    .last
                let reducedMotion = fromEvents ?? scenario.environment.reducedMotionEnabled
                if let reducedMotion {
                    state.evaluated(descriptor)
                    if reducedMotion {
                        for group in index.interactions {
                            guard group.first(.animationStarted) != nil else { continue }
                            guard group.first(.accessibilityAlternativeOffered) == nil else { continue }
                            state.violate(
                                descriptor,
                                subject: group.subject,
                                detail: "interaction '\(group.subject)' started an animation with reduced motion recorded as enabled and no accessibility.alternative event",
                                eventIDs: group.all([.animationStarted]).map(\.id)
                            )
                        }
                    }
                } else {
                    state.undecided(
                        descriptor,
                        subject: nil,
                        reason: "neither the scenario's environment nor an accessibility.preference event records whether reduced motion was enabled"
                    )
                }
            }
        }

        guard policy.requireTerminalEvent else { return }
        let descriptor = InvariantCatalogue.animationTerminalMissing
        let subjects = index.operations.isEmpty ? index.interactions : index.operations + index.interactions
        var sawAnimation = false
        for group in subjects {
            let starts = group.count(.animationStarted)
            guard starts > 0 else { continue }
            sawAnimation = true
            let terminals = group.count(.animationCompleted)
                + group.count(.animationCancelled)
                + group.count(.animationInterrupted)
            guard terminals < starts else { continue }
            state.violate(
                descriptor,
                subject: group.subject,
                detail: "'\(group.subject)' recorded \(starts) animation start(s) and \(terminals) terminal animation event(s)",
                eventIDs: group.all([.animationStarted]).map(\.id)
            )
        }
        if sawAnimation { state.evaluated(descriptor) }
    }

    // MARK: images

    private static func evaluateImages(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        contract: ScenarioContract
    ) {
        let policy = contract.images
        guard policy.isConfigured else { return }

        if let ceiling = policy.maximumDecodedPixels {
            let descriptor = InvariantCatalogue.decodedAbovePolicy
            let decodes = index.orderedEvents.filter { $0.kind == .imageDecoded }
            if !decodes.isEmpty {
                state.evaluated(descriptor)
                let withDimensions = decodes.filter { $0.attributes?.decodedPixels != nil }
                if withDimensions.count < decodes.count {
                    state.undecided(
                        descriptor,
                        subject: nil,
                        reason: "\(decodes.count - withDimensions.count) of \(decodes.count) image.decoded event(s) do not carry both decoded dimensions"
                    )
                }
                for event in withDimensions {
                    guard let pixels = event.attributes?.decodedPixels, pixels > ceiling else { continue }
                    state.violate(
                        descriptor,
                        subject: event.operationID ?? event.interactionID ?? event.id,
                        detail: "a decode produced \(pixels) pixels, above the declared ceiling of \(ceiling)",
                        eventIDs: [event.id]
                    )
                }
            }
        }

        if let ceiling = policy.maximumAdmittedCacheCostBytes {
            let descriptor = InvariantCatalogue.cacheCostAbovePolicy
            let admissions = index.orderedEvents.filter { $0.kind == .imageCacheAdmitted }
            if !admissions.isEmpty {
                state.evaluated(descriptor)
                let withCost = admissions.filter { $0.attributes?.cacheCostBytes != nil }
                if withCost.count < admissions.count {
                    state.undecided(
                        descriptor,
                        subject: nil,
                        reason: "\(admissions.count - withCost.count) of \(admissions.count) image.cache.admitted event(s) do not carry cacheCostBytes"
                    )
                }
                for event in withCost {
                    guard let cost = event.attributes?.cacheCostBytes, cost > ceiling else { continue }
                    state.violate(
                        descriptor,
                        subject: event.operationID ?? event.interactionID ?? event.id,
                        detail: "an entry costing \(cost) bytes was admitted, above the declared ceiling of \(ceiling) bytes",
                        eventIDs: [event.id]
                    )
                }
            }
        }

        guard policy.forbidDecodeAboveRequestedSize else { return }
        let descriptor = InvariantCatalogue.decodeAboveRequestedSize
        let subjects = index.operations.isEmpty ? index.interactions : index.operations
        var sawDecode = false
        for group in subjects {
            guard let decode = group.first(.imageDecoded),
                  let decodedWidth = decode.attributes?.decodedWidth,
                  let decodedHeight = decode.attributes?.decodedHeight else { continue }
            sawDecode = true
            let request = group.first(.imageRequested)
            guard let requestedWidth = request?.attributes?.requestedWidth,
                  let requestedHeight = request?.attributes?.requestedHeight else {
                state.undecided(
                    descriptor,
                    subject: group.subject,
                    reason: "the image.requested event for '\(group.subject)' does not carry both requested dimensions"
                )
                continue
            }
            guard decodedWidth > requestedWidth, decodedHeight > requestedHeight else { continue }
            state.violate(
                descriptor,
                subject: group.subject,
                detail: "\(requestedWidth)x\(requestedHeight) was requested and \(decodedWidth)x\(decodedHeight) was decoded",
                eventIDs: [request?.id, decode.id].compactMap { $0 }
            )
        }
        if sawDecode { state.evaluated(descriptor) }
    }

    // MARK: playback

    private static func evaluatePlayback(
        _ state: inout Evaluation,
        index: ScenarioIndex,
        contract: ScenarioContract
    ) {
        let policy = contract.playback
        guard policy.isConfigured else { return }
        let sessions = index.playbackSubjects

        if policy.exclusivePlayback, !sessions.isEmpty {
            let descriptor = InvariantCatalogue.playbackExclusiveOverlap
            state.evaluated(descriptor)
            let relevant: Set<InteractionEventKind> = [
                .playbackStarted, .playbackCompleted, .playbackItemReplaced,
            ]
            let domains = Set(index.orderedEvents.filter { relevant.contains($0.kind) }.map(\.clockID))
            if domains.count > 1 {
                state.undecided(
                    descriptor,
                    subject: nil,
                    reason: "playback events span \(domains.count) clock domains, so APEX cannot establish whether two sessions overlapped"
                )
            } else {
                var active: InteractionEvent?
                for event in index.orderedEvents where relevant.contains(event.kind) {
                    let subject = event.operationID ?? event.interactionID ?? event.id
                    if event.kind == .playbackStarted {
                        if let existing = active {
                            let existingSubject = existing.operationID ?? existing.interactionID ?? existing.id
                            if existingSubject != subject {
                                state.violate(
                                    descriptor,
                                    subject: subject,
                                    detail: "playback started for '\(subject)' while '\(existingSubject)' had started and neither completed nor been replaced",
                                    eventIDs: [existing.id, event.id]
                                )
                            }
                        }
                        active = event
                        continue
                    }
                    let activeSubject = active.flatMap { $0.operationID ?? $0.interactionID ?? $0.id }
                    if activeSubject == subject { active = nil }
                }
            }
        }

        if policy.forbidStaleReadiness {
            let descriptor = InvariantCatalogue.playbackStaleReadiness
            let requests = index.orderedEvents.filter { $0.kind == .playbackRequested }
            if !requests.isEmpty {
                let generations = requests.compactMap(\.generation)
                if generations.count < requests.count {
                    state.undecided(
                        descriptor,
                        subject: nil,
                        reason: "\(requests.count - generations.count) of \(requests.count) playback.requested event(s) carry no generation, so nothing is known about which request is newest"
                    )
                } else if let newest = generations.max() {
                    state.evaluated(descriptor)
                    for group in sessions {
                        guard let ready = group.first(.playbackReady),
                              let readyGeneration = ready.generation,
                              readyGeneration < newest else { continue }
                        guard group.isSingleClockDomain else {
                            state.undecided(
                                descriptor,
                                subject: group.subject,
                                reason: "the session's events span \(group.clockIDs.count) clock domains, so APEX cannot establish whether the start followed the stale readiness"
                            )
                            continue
                        }
                        let starts = group.all([.playbackStarted]).filter {
                            $0.timestampNanoseconds >= ready.timestampNanoseconds
                        }
                        guard let start = starts.first else { continue }
                        state.violate(
                            descriptor,
                            subject: group.subject,
                            detail: "a readiness callback at generation \(readyGeneration) started playback after generation \(newest) had been requested",
                            eventIDs: [ready.id, start.id]
                        )
                    }
                }
            }
        }

        guard policy.requireReleaseWhenHidden else { return }
        let descriptor = InvariantCatalogue.playbackRetainedWhileHidden
        let hidden = index.orderedEvents.first { event in
            event.kind == .visibilityChanged && (event.visibility == .hidden || event.visibility == .backgrounded)
        }
        guard let hidden else { return }
        guard !index.resources.isEmpty else {
            state.undecided(
                descriptor,
                subject: nil,
                reason: "the scenario records a visibility change to \(hidden.visibility?.rawValue ?? "hidden") and no resource events at all, so nothing is known about what was still held"
            )
            return
        }
        state.evaluated(descriptor)
        for group in index.resources {
            guard group.isSingleClockDomain, group.clockID == hidden.clockID else {
                state.undecided(
                    descriptor,
                    subject: group.subject,
                    reason: "the resource's events and the visibility change are not on one clock domain, so APEX cannot establish which came first"
                )
                continue
            }
            let acquisitions = group.all([.resourceAcquired]).filter {
                $0.timestampNanoseconds <= hidden.timestampNanoseconds
            }
            guard !acquisitions.isEmpty else { continue }
            let releases = group.all([.resourceReleased, .resourceTransferred]).filter {
                $0.timestampNanoseconds >= hidden.timestampNanoseconds
            }
            guard releases.isEmpty else { continue }
            state.violate(
                descriptor,
                subject: group.subject,
                detail: "resource '\(group.subject)' was acquired before the view became \(hidden.visibility?.rawValue ?? "hidden") and the scenario records no release afterwards",
                eventIDs: [hidden.id] + acquisitions.map(\.id)
            )
        }
    }
}
