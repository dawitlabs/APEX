import ApexCore
import Foundation

/// Keeps account and session identifiers out of portable reports.
///
/// A trace's `resourceOwner.identifier` is the application's own account or
/// session id. It is needed to decide whether ownership changed, and it has no
/// business in a report that gets attached to an issue, so it is compared in
/// memory and printed only as a stable token.
///
/// The token is FNV-1a over a namespace and the identifier. It is stable for
/// one identifier across runs and machines, which is what makes two
/// violations about the same account recognisably about the same account; it
/// is not a secret and it is not reversible by APEX, but a short hash of a
/// short identifier is guessable by anybody who can enumerate the inputs, so
/// it is a measure against accidental disclosure in a report, not a privacy
/// guarantee. Nothing here is a substitute for not putting personal data in a
/// trace in the first place.
public enum ExperienceRedaction {
    /// Length of the printed token. Twelve hex digits of a 64-bit hash: enough
    /// that two accounts in one trace do not collide in practice, short enough
    /// to read in a terminal.
    static let tokenLength = 12

    public static func ownerToken(scope: ResourceOwnerScope, identifier: String?) -> String {
        guard let identifier, !identifier.isEmpty else { return "\(scope.rawValue):unidentified" }
        let digest = FindingFingerprint.hash("apex.experience.owner\u{0}\(scope.rawValue)\u{0}\(identifier)")
        return "\(scope.rawValue):\(String(digest.prefix(tokenLength)))"
    }

    public static func ownerToken(_ owner: ResourceOwner?) -> String {
        guard let owner else { return "unowned" }
        return ownerToken(scope: owner.scope, identifier: owner.identifier)
    }

    /// Strips a trace of every owner identifier, for a document that leaves the
    /// machine. The scope is kept because it is a policy fact, not a person.
    public static func redacted(_ trace: InteractionTrace) -> InteractionTrace {
        var copy = trace
        copy.scenarios = trace.scenarios.map { scenario in
            var scenarioCopy = scenario
            scenarioCopy.events = scenario.events.map { event in
                guard let owner = event.resourceOwner, owner.identifier != nil else { return event }
                var eventCopy = event
                eventCopy.resourceOwner = ResourceOwner(scope: owner.scope, identifier: nil)
                return eventCopy
            }
            return scenarioCopy
        }
        copy.limitations.append(
            "Owner identifiers were removed from this trace. Ownership invariants cannot be evaluated against it: two events with no identifier are not evidence of one owner."
        )
        return copy
    }
}
