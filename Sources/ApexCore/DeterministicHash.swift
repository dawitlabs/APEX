import Foundation

/// A finding identity that survives edits to the file around it.
///
/// Swift's `Hasher` is seeded per process and is documented as unstable across
/// runs, so it cannot be used: a baseline written on Monday has to match the
/// same finding on Tuesday, on another machine, under another Swift release.
/// This is FNV-1a 64-bit, which is deterministic, specified, and ten lines.
///
/// ## What the fingerprint is made of
///
/// The rule id, the component id, the project-relative path, and a token the
/// rule chooses to mean "the thing I found". Nothing else.
///
/// ## What is deliberately left out
///
/// **The line and column.** Inserting an import above a finding must not turn
/// it into a new finding; that would make a baseline useless on any file anyone
/// edits.
///
/// **The message.** Rule messages get rewritten for clarity, and a wording
/// change must not invalidate every accepted finding. This is also why a rule
/// id is never derived from its diagnostic text.
///
/// ## Stability limitations, stated rather than implied
///
/// - **Renaming a file moves the fingerprint.** Every finding in it is then
///   reported as new and the baseline entry as stale. That is the safe
///   direction: a rename surfaces findings rather than hiding them, and no
///   rename can make a new finding match an existing baseline entry.
/// - **Two identical findings in one file collapse.** Two forbidden imports of
///   the same module in one file share a token and therefore a fingerprint, so
///   accepting one accepts the other. Rules that can distinguish them put the
///   distinguishing part in the token.
/// - **FNV-1a is not a cryptographic hash.** It is not resistant to a
///   deliberately constructed collision. A collision would let a new finding be
///   read as baselined, so matching is done on the pair (`ruleID`,
///   `fingerprint`) and the rule id is hashed in as well; a collision therefore
///   has to occur between two findings of the same rule. At a thousand findings
///   for one rule the chance is about three in a hundred trillion.
/// - **Changing a rule's token changes every fingerprint it produced.** A rule
///   that does this raises `ruleVersion`, and the baseline reports the mismatch
///   instead of silently dropping the entries.
public enum FindingFingerprint {
    private static let offsetBasis: UInt64 = 0xcbf2_9ce4_8422_2325
    private static let prime: UInt64 = 0x100_0000_01b3

    /// FNV-1a over the UTF-8 bytes, rendered as 16 lowercase hex digits.
    public static func hash(_ text: String) -> String {
        var value = offsetBasis
        for byte in text.utf8 {
            value ^= UInt64(byte)
            value = value &* prime
        }
        return String(format: "%016lx", value)
    }

    /// The fields are joined with a NUL, which cannot appear in a path, a
    /// component id or a rule id, so no two different field sets can produce
    /// the same input string.
    public static func compute(
        ruleID: String,
        componentID: String?,
        path: String,
        token: String
    ) -> String {
        hash([ruleID, componentID ?? "", path, token].joined(separator: "\0"))
    }
}
