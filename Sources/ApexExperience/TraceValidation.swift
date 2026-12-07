import ApexCore
import Foundation

/// Bounds on an interaction trace.
///
/// A trace is untrusted input: it arrives from a CI artifact, a device run or
/// somebody's laptop. These limits are stated here rather than buried in a
/// parser, and every one of them is a rejection rather than a truncation: a
/// trace cut short to fit would be reported as a complete recording.
public struct TraceLimits: Codable, Sendable, Equatable {
    public var maximumFileBytes: Int
    public var maximumScenarios: Int
    public var maximumEventsPerScenario: Int
    public var maximumTotalEvents: Int
    public var maximumIdentifierLength: Int
    public var maximumClocksPerScenario: Int

    public init(
        maximumFileBytes: Int = 16 << 20,
        maximumScenarios: Int = 1_000,
        maximumEventsPerScenario: Int = 200_000,
        maximumTotalEvents: Int = 500_000,
        maximumIdentifierLength: Int = 256,
        maximumClocksPerScenario: Int = 16
    ) {
        self.maximumFileBytes = maximumFileBytes
        self.maximumScenarios = maximumScenarios
        self.maximumEventsPerScenario = maximumEventsPerScenario
        self.maximumTotalEvents = maximumTotalEvents
        self.maximumIdentifierLength = maximumIdentifierLength
        self.maximumClocksPerScenario = maximumClocksPerScenario
    }

    public init(from decoder: Decoder) throws {
        let fallback = TraceLimits.default
        let container = try decoder.container(keyedBy: CodingKeys.self)
        maximumFileBytes = try container.decodeIfPresent(Int.self, forKey: .maximumFileBytes)
            ?? fallback.maximumFileBytes
        maximumScenarios = try container.decodeIfPresent(Int.self, forKey: .maximumScenarios)
            ?? fallback.maximumScenarios
        maximumEventsPerScenario = try container.decodeIfPresent(Int.self, forKey: .maximumEventsPerScenario)
            ?? fallback.maximumEventsPerScenario
        maximumTotalEvents = try container.decodeIfPresent(Int.self, forKey: .maximumTotalEvents)
            ?? fallback.maximumTotalEvents
        maximumIdentifierLength = try container.decodeIfPresent(Int.self, forKey: .maximumIdentifierLength)
            ?? fallback.maximumIdentifierLength
        maximumClocksPerScenario = try container.decodeIfPresent(Int.self, forKey: .maximumClocksPerScenario)
            ?? fallback.maximumClocksPerScenario
    }

    public static let `default` = TraceLimits()

    public func validated() throws -> TraceLimits {
        let values = [
            ("maximumFileBytes", maximumFileBytes),
            ("maximumScenarios", maximumScenarios),
            ("maximumEventsPerScenario", maximumEventsPerScenario),
            ("maximumTotalEvents", maximumTotalEvents),
            ("maximumIdentifierLength", maximumIdentifierLength),
            ("maximumClocksPerScenario", maximumClocksPerScenario),
        ]
        for (name, value) in values where value <= 0 {
            throw ApexError.configurationInvalid(reason: "experience limit '\(name)' must be positive")
        }
        let ceiling = TraceLimits.default
        guard maximumFileBytes <= ceiling.maximumFileBytes else {
            throw ApexError.configurationInvalid(
                reason: "experience limit 'maximumFileBytes' may not exceed \(ceiling.maximumFileBytes); a project cannot raise APEX's own ceiling"
            )
        }
        guard maximumTotalEvents <= ceiling.maximumTotalEvents else {
            throw ApexError.configurationInvalid(
                reason: "experience limit 'maximumTotalEvents' may not exceed \(ceiling.maximumTotalEvents)"
            )
        }
        return self
    }
}

/// A structural problem with the trace itself, as distinct from a contract the
/// application broke.
///
/// These are defects in the evidence. A trace carrying any of them cannot
/// establish that the application behaved, which is why they are reported
/// separately and why they make a scenario inconclusive rather than failed.
public struct TraceDefect: Codable, Sendable, Equatable {
    public enum Code: String, Codable, Sendable, CaseIterable {
        case duplicateEventID = "duplicate_event_id"
        case undeclaredClock = "undeclared_clock"
        case negativeTimestamp = "negative_timestamp"
        /// Two events on one clock are out of order relative to the producer's
        /// own sequence numbers. Never silently sorted away.
        case orderingViolation = "ordering_violation"
        case missingInteractionID = "missing_interaction_id"
        case missingOperationID = "missing_operation_id"
        case missingResourceID = "missing_resource_id"
        case missingAuthorizationScope = "missing_authorization_scope"
        case identifierTooLong = "identifier_too_long"
        case emptyIdentifier = "empty_identifier"
        /// A duration-bearing invariant was asked of a wall-clock domain.
        case clockDoesNotSupportDurations = "clock_does_not_support_durations"
        case producerDeclaredGap = "producer_declared_gap"
        case negativeAttribute = "negative_attribute"
        case missingRecordID = "missing_record_id"
        /// An attempt number below 1, or a deadline before the clock's origin.
        case invalidReliabilityField = "invalid_reliability_field"
        case invalidNetworkField = "invalid_network_field"
        case duplicateClockDeclaration = "duplicate_clock_declaration"
    }

    public var code: Code
    public var scenarioID: String
    public var eventID: String?
    public var detail: String

    public init(code: Code, scenarioID: String, eventID: String? = nil, detail: String) {
        self.code = code
        self.scenarioID = scenarioID
        self.eventID = eventID
        self.detail = detail
    }
}

/// Structural validation of a decoded trace.
///
/// Fatal problems — an unsupported schema version, a size above the limits, a
/// non-decodable document — are thrown by `TraceImport` before this runs. What
/// is left is a trace that parsed but is internally inconsistent, and every
/// inconsistency here is reported rather than repaired.
public enum TraceValidator {
    public static func validate(_ trace: InteractionTrace, limits: TraceLimits = .default) -> [TraceDefect] {
        var defects: [TraceDefect] = []
        for scenario in trace.scenarios {
            defects += validate(scenario: scenario, limits: limits)
        }
        return defects
    }

    static func validate(scenario: InteractionScenario, limits: TraceLimits) -> [TraceDefect] {
        var defects: [TraceDefect] = []
        let id = scenario.scenarioID

        if id.isEmpty {
            defects.append(TraceDefect(code: .emptyIdentifier, scenarioID: id, detail: "a scenario has an empty id"))
        }
        if id.count > limits.maximumIdentifierLength {
            defects.append(TraceDefect(
                code: .identifierTooLong,
                scenarioID: id,
                detail: "scenario id is \(id.count) characters, over the \(limits.maximumIdentifierLength)-character limit"
            ))
        }

        var declaredClocks: Set<String> = []
        for clock in scenario.clocks where !declaredClocks.insert(clock.id).inserted {
            defects.append(TraceDefect(
                code: .duplicateClockDeclaration,
                scenarioID: id,
                detail: "clock '\(clock.id)' is declared more than once"
            ))
        }

        var seenEventIDs: Set<String> = []
        var lastBySequence: [String: InteractionEvent] = [:]

        for event in scenario.events {
            if !seenEventIDs.insert(event.id).inserted {
                defects.append(TraceDefect(
                    code: .duplicateEventID,
                    scenarioID: id,
                    eventID: event.id,
                    detail: "two events share the id '\(event.id)'"
                ))
            }
            if event.id.isEmpty {
                defects.append(TraceDefect(
                    code: .emptyIdentifier, scenarioID: id, detail: "an event has an empty id"
                ))
            }
            for (label, value) in identifiers(of: event) {
                if value.isEmpty {
                    defects.append(TraceDefect(
                        code: .emptyIdentifier,
                        scenarioID: id,
                        eventID: event.id,
                        detail: "\(label) is present but empty"
                    ))
                }
                if value.count > limits.maximumIdentifierLength {
                    defects.append(TraceDefect(
                        code: .identifierTooLong,
                        scenarioID: id,
                        eventID: event.id,
                        detail: "\(label) is \(value.count) characters, over the \(limits.maximumIdentifierLength)-character limit"
                    ))
                }
            }
            if !declaredClocks.contains(event.clockID) {
                defects.append(TraceDefect(
                    code: .undeclaredClock,
                    scenarioID: id,
                    eventID: event.id,
                    detail: "clock '\(event.clockID)' is not declared by the scenario, so nothing is known about whether it can go backwards"
                ))
            }
            if event.timestampNanoseconds < 0 {
                defects.append(TraceDefect(
                    code: .negativeTimestamp,
                    scenarioID: id,
                    eventID: event.id,
                    detail: "timestamp \(event.timestampNanoseconds) is negative"
                ))
            }
            if event.kind.requiresInteractionID, event.interactionID == nil {
                defects.append(TraceDefect(
                    code: .missingInteractionID,
                    scenarioID: id,
                    eventID: event.id,
                    detail: "\(event.kind.rawValue) carries no interactionID"
                ))
            }
            if event.kind.requiresOperationID, event.operationID == nil {
                defects.append(TraceDefect(
                    code: .missingOperationID,
                    scenarioID: id,
                    eventID: event.id,
                    detail: "\(event.kind.rawValue) carries no operationID"
                ))
            }
            if event.kind.requiresResourceID, event.resourceID == nil {
                defects.append(TraceDefect(
                    code: .missingResourceID,
                    scenarioID: id,
                    eventID: event.id,
                    detail: "\(event.kind.rawValue) carries no resourceID"
                ))
            }
            if event.kind.requiresAuthorizationScope, event.authorizationScope == nil {
                defects.append(TraceDefect(
                    code: .missingAuthorizationScope,
                    scenarioID: id,
                    eventID: event.id,
                    detail: "\(event.kind.rawValue) carries no authorizationScope"
                ))
            }
            if event.kind.requiresRecordID, event.recordID == nil {
                defects.append(TraceDefect(
                    code: .missingRecordID,
                    scenarioID: id,
                    eventID: event.id,
                    detail: "\(event.kind.rawValue) carries no recordID, so nothing establishes which record was written"
                ))
            }
            // An attempt counts from 1. Zero or a negative is a producer
            // defect, and it would otherwise make a retry budget look unspent.
            if let attempt = event.attempt, attempt < 1 {
                defects.append(TraceDefect(
                    code: .invalidReliabilityField,
                    scenarioID: id,
                    eventID: event.id,
                    detail: "attempt is \(attempt); attempts count from 1, and a number below it would make a retry budget read as unspent"
                ))
            }
            if let deadline = event.deadlineNanoseconds, deadline < 0 {
                defects.append(TraceDefect(
                    code: .invalidReliabilityField,
                    scenarioID: id,
                    eventID: event.id,
                    detail: "deadlineNanoseconds is \(deadline); a deadline is an instant on this event's clock, and no clock in this format has a negative origin"
                ))
            }
            // A retry that does not say which attempt it is cannot be held to
            // a maximum: the count would have to be inferred from repetitions,
            // and a trace truncated by a byte budget has fewer of those than
            // the producer emitted.
            if event.kind == .operationRetried, event.attempt == nil {
                defects.append(TraceDefect(
                    code: .invalidReliabilityField,
                    scenarioID: id,
                    eventID: event.id,
                    detail: "operation.retried carries no attempt, so the number of attempts cannot be read and a maximum cannot be enforced"
                ))
            }
            defects += networkFields(of: event, scenarioID: id)
            defects += negativeAttributes(of: event, scenarioID: id)

            // Ordering is checked against the producer's own sequence numbers,
            // within one clock domain. A later sequence with an earlier
            // timestamp on a monotonic clock is a contradiction in the trace.
            if let previous = lastBySequence[event.clockID], previous.sequence < event.sequence {
                let clockKind = scenario.clock(event.clockID)?.kind ?? .unspecified
                if clockKind.supportsDurations, event.timestampNanoseconds < previous.timestampNanoseconds {
                    defects.append(TraceDefect(
                        code: .orderingViolation,
                        scenarioID: id,
                        eventID: event.id,
                        detail: "sequence \(event.sequence) is timestamped \(event.timestampNanoseconds) on monotonic clock '\(event.clockID)', before sequence \(previous.sequence) at \(previous.timestampNanoseconds)"
                    ))
                }
            }
            if lastBySequence[event.clockID].map({ $0.sequence < event.sequence }) ?? true {
                lastBySequence[event.clockID] = event
            }
        }

        for gap in scenario.knownGaps {
            defects.append(TraceDefect(
                code: .producerDeclaredGap,
                scenarioID: id,
                detail: "the producer declared a gap in this recording: \(gap)"
            ))
        }
        return defects
    }

    private static func identifiers(of event: InteractionEvent) -> [(String, String)] {
        var pairs: [(String, String)] = []
        if let value = event.interactionID { pairs.append(("interactionID", value)) }
        if let value = event.operationID { pairs.append(("operationID", value)) }
        if let value = event.resourceID { pairs.append(("resourceID", value)) }
        if let value = event.resourceOwner?.identifier { pairs.append(("resourceOwner.identifier", value)) }
        if let value = event.recordID { pairs.append(("recordID", value)) }
        if let value = event.idempotencyKey { pairs.append(("idempotencyKey", value)) }
        pairs.append(("clockID", event.clockID))
        return pairs
    }

    /// What a network event has to carry before an invariant may read it.
    ///
    /// A `request.sent` with no method names no request and a
    /// `response.received` with no status reports no response. Both are
    /// rejected here rather than left for an invariant to decide over a
    /// blank, because a missing field and a compliant request must not reach
    /// the same verdict. The shape is the same as the reliability fields
    /// above: the producer is told what it omitted, in its own vocabulary.
    private static func networkFields(of event: InteractionEvent, scenarioID: String) -> [TraceDefect] {
        let kind = event.kind
        guard kind.requiresNetworkAttributes else { return [] }
        var defects: [TraceDefect] = []

        func defect(_ detail: String) -> TraceDefect {
            TraceDefect(
                code: .invalidNetworkField,
                scenarioID: scenarioID,
                eventID: event.id,
                detail: detail
            )
        }

        guard let network = event.attributes?.network else {
            // Three kinds genuinely carry nothing but their identity: a
            // circuit opening and closing is about a destination the producer
            // has already named on the requests, and a queue flush is a
            // transition. Everything else must say what it did.
            switch kind {
            case .circuitOpened, .circuitClosed, .queueFlushed:
                return defects
            default:
                defects.append(defect(
                    "\(kind.rawValue) carries no attributes.network, so the event names no request, cache entry, stream or queue"
                ))
                return defects
            }
        }

        switch kind {
        case .requestSent:
            if network.method == nil {
                defects.append(defect("request.sent carries no method, so its retry safety cannot be read"))
            }
        case .responseReceived:
            guard let status = network.status else {
                defects.append(defect(
                    "response.received carries no status; an attempt that reached no response records no response.received at all rather than one with status zero"
                ))
                break
            }
            // Outside 100–599 is not an HTTP status. Recorded as a defect
            // rather than classified as `unrecognised`, because the class
            // enum exists to report an oddity a server sent, not to absorb a
            // producer writing a byte count into the wrong field.
            if status < 100 || status > 599 {
                defects.append(defect(
                    "response.received carries status \(status), which is outside the 100-599 range HTTP defines"
                ))
            }
        case .redirectFollowed:
            if network.redirectToScheme == nil {
                defects.append(defect(
                    "redirect.followed carries no redirectToScheme, so a downgrade to cleartext cannot be read"
                ))
            }
            if let depth = network.redirectDepth, depth < 1 {
                defects.append(defect(
                    "redirectDepth is \(depth); the first redirect followed is depth 1, and a lower number would make a chain read as shorter than it was"
                ))
            }
        case .cacheHit, .cacheMiss, .cacheRevalidated, .cacheStaleServed, .cacheStored:
            if network.cacheKeyDigest == nil {
                defects.append(defect(
                    "\(kind.rawValue) carries no cacheKeyDigest, so nothing establishes which entry it was and two users' entries cannot be told apart"
                ))
            }
        case .streamMessage, .streamResumed:
            if let offset = network.streamOffset, offset < 0 {
                defects.append(defect(
                    "streamOffset is \(offset); a position in a stream is not negative"
                ))
            }
        case .queueEnqueued, .queueDropped:
            if let depth = network.queueDepth, depth < 0 {
                defects.append(defect("queueDepth is \(depth), which is not a depth"))
            }
            if let capacity = network.queueCapacity, capacity < 1 {
                defects.append(defect(
                    "queueCapacity is \(capacity); a queue that can hold nothing would drop every entry, and a bound of zero is more likely an unset field"
                ))
            }
        default:
            break
        }

        for pair in [("requestBytes", network.requestBytes), ("responseBytes", network.responseBytes)] {
            guard let value = pair.1, value < 0 else { continue }
            defects.append(defect("\(pair.0) is \(value), which is not a byte count"))
        }
        let intervals: [(String, Int64?)] = [
            ("freshnessLifetimeNanoseconds", network.freshnessLifetimeNanoseconds),
            ("ageNanoseconds", network.ageNanoseconds),
            ("bandwidthEstimateBitsPerSecond", network.bandwidthEstimateBitsPerSecond),
        ]
        for pair in intervals {
            guard let value = pair.1, value < 0 else { continue }
            defects.append(defect("\(pair.0) is \(value), which cannot be negative"))
        }
        return defects
    }

    /// Counts and sizes cannot be negative. A negative one is a defect in the
    /// producer, not a small number, and it never reaches a metric.
    private static func negativeAttributes(of event: InteractionEvent, scenarioID: String) -> [TraceDefect] {
        guard let attributes = event.attributes else { return [] }
        let candidates: [(String, Int?)] = [
            ("requestedWidth", attributes.requestedWidth),
            ("requestedHeight", attributes.requestedHeight),
            ("sourceWidth", attributes.sourceWidth),
            ("sourceHeight", attributes.sourceHeight),
            ("decodedWidth", attributes.decodedWidth),
            ("decodedHeight", attributes.decodedHeight),
            ("decodedBytesMeasured", attributes.decodedBytesMeasured),
            ("decodedBytesEstimated", attributes.decodedBytesEstimated),
            ("cacheCostBytes", attributes.cacheCostBytes),
            ("encodedBytes", attributes.encodedBytes),
        ]
        var defects: [TraceDefect] = []
        for (name, value) in candidates {
            guard let value, value < 0 else { continue }
            defects.append(TraceDefect(
                code: .negativeAttribute,
                scenarioID: scenarioID,
                eventID: event.id,
                detail: "\(name) is \(value), which is impossible"
            ))
        }
        let intervals: [(String, Int64?)] = [
            ("expectedFrameIntervalNanoseconds", attributes.expectedFrameIntervalNanoseconds),
            ("frameDurationNanoseconds", attributes.frameDurationNanoseconds),
        ]
        for (name, value) in intervals {
            guard let value, value < 0 else { continue }
            defects.append(TraceDefect(
                code: .negativeAttribute,
                scenarioID: scenarioID,
                eventID: event.id,
                detail: "\(name) is \(value), which is impossible"
            ))
        }
        return defects
    }
}
