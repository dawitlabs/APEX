import Foundation

/// Whether the latest stored verification run is usable as evidence about the
/// project being audited, and if not, why not.
///
/// Four states, because collapsing them is how a rule comes to say "no
/// evidence exists" about a directory holding six runs. Only `available`
/// hands a bundle to a rule: an unreadable or foreign run fails closed, so an
/// attacker who corrupts the evidence file, or drops another project's run in
/// beside it, cannot thereby make a required check read as satisfied.
public enum VerificationEvidenceAvailability: String, Codable, Sendable, CaseIterable {
    /// A run was read and belongs to this project.
    case available
    /// The evidence directory holds no run at all.
    case absent
    /// A run file exists and could not be read or decoded.
    case unreadable
    /// A run was read and records a different project.
    case foreignProject
}

/// The latest verification run, resolved once per command and handed to every
/// consumer, so the CLI and the agent layer cannot disagree about whether a
/// project has been verified.
///
/// Before Round 13 each caller resolved this for itself and two of them
/// applied a freshness filter the others did not. Same tree, same binary, two
/// answers to "is this verified"; the agent layer's answer was the false
/// sentence "no evidence exists".
public struct VerificationEvidenceResolution: Sendable, Equatable {
    public let availability: VerificationEvidenceAvailability
    /// Whether the run describes the revision the tree is checked out at.
    /// `absent` whenever `availability` is not `available`.
    public let freshness: EvidenceFreshness
    /// The run itself, and only when it is `available`. A rule reads this.
    public let bundle: EvidenceBundle?
    /// Project-relative path of the file read, when one was read.
    public let path: String?
    /// Why the evidence is not available, in the words a report may print.
    public let reason: String?

    public init(
        availability: VerificationEvidenceAvailability,
        freshness: EvidenceFreshness,
        bundle: EvidenceBundle?,
        path: String? = nil,
        reason: String? = nil
    ) {
        self.availability = availability
        self.freshness = freshness
        self.bundle = bundle
        self.path = path
        self.reason = reason
    }

    /// Nothing has been resolved. The default, so a caller that forgets to
    /// resolve gets "nothing was established" rather than a silent pass.
    public static let absent = VerificationEvidenceResolution(
        availability: .absent,
        freshness: .absent,
        bundle: nil
    )

    /// A revision comparison, never a path: evidence in this repository's
    /// evidence directory describes the revision it was taken at and nothing
    /// else.
    public static func freshness(
        ofRecorded recorded: String?,
        againstTree tree: String?,
        exists: Bool
    ) -> EvidenceFreshness {
        guard exists else { return .absent }
        guard let recorded, let tree else { return .revisionUnknown }
        return recorded == tree ? .current : .staleRevision
    }
}
