import ApexCore
import Foundation

/// What kind of statement an observation about a native capability is.
///
/// The order matters, and it is the whole point of this type. A framework
/// import is a statement about a source file. A signed entitlement is a
/// statement about a product. A granted permission is a statement about one
/// user on one device at one moment. Collapsing them is the characteristic
/// error in this domain, so the ten levels are named separately and APEX says
/// which one it reached.
///
/// APEX reads files, offline, and runs nothing. Three levels are reachable that
/// way. The rest exist so that a report can name what is still unestablished
/// rather than leave a reader to assume it was covered.
public enum CapabilityEvidenceLevel: String, Codable, Sendable, CaseIterable {
    /// A framework import or API reference in source APEX read as text.
    case sourceDeclaration = "source_declaration"
    /// A key in a source `Info.plist`, an entitlements property list, a privacy
    /// manifest or an `AndroidManifest.xml` APEX parsed.
    case configurationDeclaration = "configuration_declaration"
    /// The owner declared the capability in `.apex/capabilities.json`. A
    /// statement of intent, not of fact.
    case declaredRequirement = "declared_requirement"
    /// What the build system resolved: a build setting, an xcconfig, a product
    /// flavour, a manifest placeholder, a merged manifest.
    case buildConfiguration = "build_configuration"
    /// What the built, signed product actually carries.
    case effectiveBuiltCapability = "effective_built_capability"
    /// What the device the product is installed on supports.
    case runtimeAvailability = "runtime_availability"
    /// What the user granted, which they may revoke at any time.
    case userAuthorization = "user_authorization"
    /// A recorded run on a real device or simulator exercising the integration.
    case nativeExecutionEvidence = "native_execution_evidence"
    /// The capability does not exist on the platform in question.
    case unsupported
    /// Nothing in scope said anything either way.
    case unknown

    /// True for the levels a read-only, offline file inspection can reach.
    ///
    /// Everything else needs a build system, a signing identity, a device or a
    /// person, and APEX has none of them.
    public var portablyEstablishable: Bool {
        switch self {
        case .sourceDeclaration, .configurationDeclaration, .declaredRequirement:
            return true
        case .buildConfiguration, .effectiveBuiltCapability, .runtimeAvailability,
             .userAuthorization, .nativeExecutionEvidence, .unsupported, .unknown:
            return false
        }
    }

    /// One sentence a report can print, saying what the level does and does not
    /// mean.
    public var describe: String {
        switch self {
        case .sourceDeclaration:
            return "a framework or API named in source text. It is not proof that the code path runs, succeeds, or is reached at all."
        case .configurationDeclaration:
            return "a key in a source configuration document. A build may override it, and a source document is not the one that ships."
        case .declaredRequirement:
            return "the owner's statement that the product needs this. It establishes intent, never implementation."
        case .buildConfiguration:
            return "what the build system resolved. APEX evaluates no build system, so it never reaches this level."
        case .effectiveBuiltCapability:
            return "what the signed product carries. APEX inspects no built product and never reaches this level."
        case .runtimeAvailability:
            return "what the device supports. APEX runs on no device and never reaches this level."
        case .userAuthorization:
            return "what one user granted, revocably. APEX asks nobody for anything and never reaches this level."
        case .nativeExecutionEvidence:
            return "a recorded run on a real device. APEX executes no native integration and never reaches this level."
        case .unsupported:
            return "the capability does not exist on this platform."
        case .unknown:
            return "nothing in scope said anything about it. Not an absence: an absence of evidence."
        }
    }
}

/// The platform a capability belongs to.
///
/// Deliberately not `Ecosystem`: Swift builds for Apple platforms and for
/// Linux, Kotlin builds for Android and for the JVM, and a capability belongs
/// to the platform rather than to the language that calls it.
public enum CapabilityPlatform: String, Codable, Sendable, CaseIterable {
    case apple
    case android

    public static func parse(_ raw: String) throws -> CapabilityPlatform {
        guard let platform = CapabilityPlatform(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown platform '\(raw)'. Available: \(CapabilityPlatform.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return platform
    }

    public var title: String {
        switch self {
        case .apple: return "Apple platforms"
        case .android: return "Android"
        }
    }
}

/// One thing APEX can look for, and what finding it would establish.
///
/// A closed set. There is no regular expression and no scoring: a signal either
/// appears in a document APEX parsed or it does not, and the evidence level
/// says what its presence is a statement about.
public enum CapabilitySignalKind: String, Codable, Sendable, CaseIterable {
    /// A module imported by a Swift or Kotlin source file.
    case sourceImport = "source_import"
    /// A top-level key in a source `Info.plist`.
    case infoPlistKey = "info_plist_key"
    /// A key in an entitlements property list.
    case entitlementKey = "entitlement_key"
    /// A key in `PrivacyInfo.xcprivacy`.
    case privacyManifestKey = "privacy_manifest_key"
    /// A `uses-permission` name in `AndroidManifest.xml`.
    case manifestPermission = "manifest_permission"
    /// A `uses-feature` name in `AndroidManifest.xml`.
    case manifestFeature = "manifest_feature"
    /// An `intent-filter` action name anywhere in `AndroidManifest.xml`.
    case manifestIntentAction = "manifest_intent_action"

    public var title: String {
        switch self {
        case .sourceImport: return "source import"
        case .infoPlistKey: return "Info.plist key"
        case .entitlementKey: return "entitlement"
        case .privacyManifestKey: return "privacy manifest key"
        case .manifestPermission: return "manifest permission"
        case .manifestFeature: return "manifest feature"
        case .manifestIntentAction: return "intent filter action"
        }
    }

    /// The strongest thing this signal's presence can establish.
    public var level: CapabilityEvidenceLevel {
        switch self {
        case .sourceImport: return .sourceDeclaration
        case .infoPlistKey, .entitlementKey, .privacyManifestKey,
             .manifestPermission, .manifestFeature, .manifestIntentAction:
            return .configurationDeclaration
        }
    }
}

public struct CapabilitySignal: Codable, Sendable, Equatable {
    public var kind: CapabilitySignalKind
    /// Exactly as it appears in the document. No wildcard, no prefix match
    /// except the one `sourceImport` already has: an import of `A.B` carries
    /// `A` as a prefix, which `ImportStatement.prefixes` enumerates.
    public var value: String
    /// Members an array-valued key must contain at least one of before the
    /// signal counts. Empty means the key's presence is the signal.
    ///
    /// `UIBackgroundModes` carries a list, and the modes in it are unrelated
    /// capabilities: `processing` is deferred work, `remote-notification` is
    /// push and `audio` is neither. Matching the key alone reported push for an
    /// application that only declared background processing, which is an
    /// over-report, and under a `prohibited` policy it would have failed a gate
    /// for a capability the document does not declare.
    public var requiredArrayMembers: [String]

    public init(_ kind: CapabilitySignalKind, _ value: String, anyOf requiredArrayMembers: [String] = []) {
        self.kind = kind
        self.value = value
        self.requiredArrayMembers = requiredArrayMembers
    }

    /// Whether this signal is satisfied by the value the document carries.
    public func matches(value documentValue: PropertyList.Value?) -> Bool {
        guard !requiredArrayMembers.isEmpty else { return true }
        guard case .array(let members) = documentValue else { return false }
        return requiredArrayMembers.contains { members.contains(.string($0)) }
    }

    public var level: CapabilityEvidenceLevel { kind.level }
}

/// One capability in the catalogue: what it is for, what APEX can see of it,
/// and what it cannot.
///
/// Declared data rather than code, for the same reason a Sentinel rule's
/// descriptor is: `apex ecosystem list` prints this, so the documentation
/// cannot drift from what the detector looks for.
public struct CapabilityDescriptor: Codable, Sendable, Equatable {
    /// `<platform>.<capability>`, stable across releases.
    public var id: String
    public var platform: CapabilityPlatform
    public var title: String
    /// What a product uses it for, in one or two sentences.
    public var purpose: String
    public var signals: [CapabilitySignal]
    /// Entitlements the vendor requires, named as they appear in a property
    /// list. Empty where the capability needs none.
    public var requiredEntitlements: [String]
    /// Permissions or authorization prompts the vendor requires. Named, never
    /// inferred from the framework import.
    public var requiredPermissions: [String]
    /// How the integration goes wrong over time: staleness, duplication,
    /// ownership, cleanup.
    public var lifecycleRisks: [String]
    public var privacyRisks: [String]
    /// What somebody has to do, on a device, to establish that it works.
    public var verificationRequirements: [String]
    /// What reading files cannot establish about this capability. Copied onto
    /// every observation, so a reader cannot be handed the finding without it.
    public var cannotEstablish: [String]
    /// Where the platform requirements are published. APEX ships no OS version
    /// figure of its own: see `CapabilityCatalogue.versionLimitation`.
    public var references: [String]

    public init(
        id: String,
        platform: CapabilityPlatform,
        title: String,
        purpose: String,
        signals: [CapabilitySignal],
        requiredEntitlements: [String] = [],
        requiredPermissions: [String] = [],
        lifecycleRisks: [String] = [],
        privacyRisks: [String] = [],
        verificationRequirements: [String] = [],
        cannotEstablish: [String] = [],
        references: [String] = []
    ) {
        self.id = id
        self.platform = platform
        self.title = title
        self.purpose = purpose
        self.signals = signals
        self.requiredEntitlements = requiredEntitlements
        self.requiredPermissions = requiredPermissions
        self.lifecycleRisks = lifecycleRisks
        self.privacyRisks = privacyRisks
        self.verificationRequirements = verificationRequirements
        self.cannotEstablish = cannotEstablish
        self.references = references
    }

    /// The evidence levels any of this capability's signals could establish.
    public var reachableLevels: [CapabilityEvidenceLevel] {
        var seen: [CapabilityEvidenceLevel] = []
        for signal in signals where !seen.contains(signal.level) {
            seen.append(signal.level)
        }
        return seen
    }
}
