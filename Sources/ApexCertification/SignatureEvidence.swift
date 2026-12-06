import ApexCore
import Foundation

/// What APEX established about an artifact's signature.
///
/// Four states, and `present` is deliberately a long way from `verified`. A
/// `_CodeSignature` directory in a bundle, or a `META-INF/*.RSA` in an APK, is
/// a file. It says somebody ran a signing tool. It does not say the signature
/// is valid, that it covers the bytes that are there now, or who holds the key.
public enum SignatureState: String, Codable, Sendable, CaseIterable {
    /// No signature structure was found where one would be.
    case unsigned
    /// A signature structure is present and was not verified.
    case present
    /// A platform tool verified the signature cryptographically.
    case cryptographicallyVerified = "cryptographically_verified"
    /// Verification could not run here: no `codesign`, no `apksigner`, or the
    /// artifact's form does not permit it. Absence of a failure is not a pass.
    case verificationUnavailable = "verification_unavailable"

    public var establishesValidity: Bool { self == .cryptographicallyVerified }
}

/// Where a list of entitlements or permissions came from. The distinction
/// §11 of the certification brief exists for: a source `.entitlements` file is
/// what somebody asked for, and the signed artifact is what shipped.
public enum PermissionSource: String, Codable, Sendable, CaseIterable {
    /// Read out of the signed artifact: the embedded entitlements blob, or the
    /// packaged manifest.
    case signedArtifact = "signed_artifact"
    /// Read out of a source file in the repository. Not what shipped.
    case sourceFile = "source_file"
    /// Nothing was read.
    case notRead = "not_read"

    public var isAuthoritativeForShippedArtifact: Bool { self == .signedArtifact }

    public var limitation: String {
        switch self {
        case .signedArtifact:
            return "These were read from the artifact itself."
        case .sourceFile:
            return "These were read from a source file in the repository, which is what somebody asked the build for and not necessarily what the signed artifact carries."
        case .notRead:
            return "No entitlement or permission list was read, so this establishes nothing about what the artifact declares."
        }
    }
}

/// Whether the artifact may be distributed. Two values, because the honest
/// answer is almost always the first one.
public enum DistributionEligibility: String, Codable, Sendable, CaseIterable {
    /// APEX does not know. No store API was called, no profile was validated
    /// against a developer account, and no review rule was evaluated.
    case unknown
    /// A named, narrow set of checks passed, and the report says which. Never
    /// a statement that a store will accept the artifact.
    case establishedWithinLimitedScope = "established_within_limited_scope"
}

/// One embedded extension's own signature, handled independently of the host.
///
/// An app extension is signed separately and can be signed differently: a host
/// whose signature verifies says nothing about an extension's.
public struct EmbeddedSignature: Codable, Sendable, Equatable {
    public var path: String
    public var state: SignatureState
    public var signingIdentity: String?
    public var detail: String?

    public init(path: String, state: SignatureState, signingIdentity: String? = nil, detail: String? = nil) {
        self.path = path
        self.state = state
        self.signingIdentity = signingIdentity
        self.detail = detail
    }
}

/// Everything APEX established about signing, and the much longer list of
/// things it did not.
///
/// ## What APEX never does
///
/// It reads no private key, creates no certificate, changes no signing
/// setting, requests no store credential and uploads nothing. The whole module
/// is read-only with respect to signing material, and on a host with no
/// platform signing tool it reports `verificationUnavailable` rather than
/// inferring a verdict from the presence of files.
public struct SignatureEvidence: Codable, Sendable, Equatable {
    public var provenance: EvidenceProvenance
    public var state: SignatureState
    /// The identity a platform tool reported, where one ran. Never guessed
    /// from a certificate file in the repository.
    public var signingIdentity: String?
    /// The entitlements or permissions, and where they were read from.
    public var permissions: [String]
    public var permissionSource: PermissionSource
    /// A provisioning profile is present in the artifact.
    public var provisioningProfilePresent: Bool
    /// Its contents were read. A profile is a CMS envelope around a plist, and
    /// APEX reads it only where a platform tool decoded it.
    public var provisioningProfileInspected: Bool
    public var distributionEligibility: DistributionEligibility
    /// What the limited scope was, where eligibility was established.
    public var eligibilityScope: [String]
    public var embedded: [EmbeddedSignature]
    public var observations: [String]
    public var limitations: [String]

    public init(
        provenance: EvidenceProvenance,
        state: SignatureState,
        signingIdentity: String? = nil,
        permissions: [String] = [],
        permissionSource: PermissionSource = .notRead,
        provisioningProfilePresent: Bool = false,
        provisioningProfileInspected: Bool = false,
        distributionEligibility: DistributionEligibility = .unknown,
        eligibilityScope: [String] = [],
        embedded: [EmbeddedSignature] = [],
        observations: [String] = [],
        limitations: [String] = []
    ) {
        self.provenance = provenance
        self.state = state
        self.signingIdentity = signingIdentity
        self.permissions = permissions
        self.permissionSource = permissionSource
        self.provisioningProfilePresent = provisioningProfilePresent
        self.provisioningProfileInspected = provisioningProfileInspected
        self.distributionEligibility = distributionEligibility
        self.eligibilityScope = eligibilityScope
        self.embedded = embedded
        self.observations = observations
        self.limitations = limitations
    }

    public static let noKeyAccessLimitation =
        "APEX reads no private key, creates no certificate, changes no signing setting, requests no store credential and uploads nothing."

    public static let presenceIsNotValidityLimitation =
        "A signature structure in an artifact means a signing tool ran. It does not establish that the signature is valid, that it covers the bytes now present, or who holds the key."

    public static func unavailableOnThisHost(_ reason: String, present: Bool) -> SignatureEvidence {
        SignatureEvidence(
            provenance: .localExecution,
            state: present ? .verificationUnavailable : .unsigned,
            observations: present ? ["a signature structure is present in the artifact"] : [],
            limitations: [reason, noKeyAccessLimitation, presenceIsNotValidityLimitation]
        )
    }
}
