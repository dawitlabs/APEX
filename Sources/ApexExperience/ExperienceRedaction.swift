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

    /// A printable token for an idempotency key.
    ///
    /// The key is the application's own, and products derive one from whatever
    /// they have to hand: an order reference, a device id, an account id and a
    /// timestamp. Comparing two keys is all the duplicate-side-effect
    /// invariant needs, so the value is never printed — only this token, with
    /// the same stability and the same limits as an owner token.
    public static func idempotencyToken(_ key: String?) -> String {
        guard let key, !key.isEmpty else { return "unkeyed" }
        let digest = FindingFingerprint.hash("apex.experience.idempotency\u{0}\(key)")
        return "key:\(String(digest.prefix(tokenLength)))"
    }

    /// Strips a trace of every owner identifier, for a document that leaves the
    /// machine. The scope is kept because it is a policy fact, not a person.
    public static func redacted(_ trace: InteractionTrace) -> InteractionTrace {
        var copy = trace
        var removedKeys = false
        copy.scenarios = trace.scenarios.map { scenario in
            var scenarioCopy = scenario
            scenarioCopy.events = scenario.events.map { event in
                var eventCopy = event
                if let owner = event.resourceOwner, owner.identifier != nil {
                    eventCopy.resourceOwner = ResourceOwner(scope: owner.scope, identifier: nil)
                }
                // An idempotency key is the producer's own, and a product that
                // derives one from a payment reference has put that reference
                // in the trace. It goes the same way as an owner identifier.
                if event.idempotencyKey != nil {
                    eventCopy.idempotencyKey = nil
                    removedKeys = true
                }
                return eventCopy
            }
            return scenarioCopy
        }
        copy.limitations.append(
            "Owner identifiers were removed from this trace. Ownership invariants cannot be evaluated against it: two events with no identifier are not evidence of one owner."
        )
        if removedKeys {
            copy.limitations.append(
                "Idempotency keys were removed from this trace. The duplicate-side-effect invariant cannot be evaluated against it: two completions with no key are not evidence of one side effect."
            )
        }
        return copy
    }
}
