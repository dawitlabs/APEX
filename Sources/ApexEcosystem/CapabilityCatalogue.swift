import ApexCore
import Foundation

/// The platform capability catalogues this build ships.
///
/// Both platforms live in one module on purpose. A capability descriptor is
/// data about a platform — a framework name, a property list key, a permission
/// string — and needs no compiler, no toolchain and no process, so putting the
/// Apple half behind the Swift adapter and the Android half behind the Kotlin
/// adapter would buy nothing and would make `apex ecosystem list` compose two
/// registries to print one table
/// ([ADR 0019](../../Documentation/decisions/0019-ecosystem-module-architecture.md)).
public enum CapabilityCatalogue {
    public static let all: [CapabilityDescriptor] =
        AppleCapabilities.all + AndroidCapabilities.all

    public static func descriptor(_ id: String) -> CapabilityDescriptor? {
        all.first { $0.id == id }
    }

    public static func descriptors(platform: CapabilityPlatform) -> [CapabilityDescriptor] {
        all.filter { $0.platform == platform }
    }

    public static var identifiers: Set<String> { Set(all.map(\.id)) }

    // MARK: limitations every descriptor inherits

    /// APEX ships no minimum OS version for any capability, and this is not an
    /// oversight.
    ///
    /// A version figure written from memory is the single most likely thing in
    /// a catalogue like this to be wrong, it goes stale every autumn, and a
    /// wrong one is worse than none: a reader would act on it. Every descriptor
    /// therefore carries the vendor's own page in `references` and no number
    /// here.
    public static let versionLimitation =
        "APEX states no minimum OS version, API level or SDK requirement for this capability. Those change with every platform release and a figure APEX has not read from the vendor's own documentation would be a guess. Read the reference."

    public static let importLimitation =
        "A framework named in source text is not evidence that the integration works. It is not evidence that the code path is reached, that the call succeeded, or that the feature is enabled in the shipped product."

    public static let sourcePlistLimitation =
        "A key in a source Info.plist is not the key in the Info.plist that ships. A build setting, an xcconfig, a build phase, or a plist merged in from a dependency can add, change or remove it, and APEX evaluates no build."

    public static let entitlementLimitation =
        "An entitlements property list in a repository is not the entitlement set of the signed application. Entitlements are granted by a provisioning profile and embedded at signing time; APEX inspects no profile, no certificate and no built product."

    public static let mergedManifestLimitation =
        "A source AndroidManifest.xml is not the merged manifest that ships. Gradle merges every library's manifest, applies build-type and flavour overlays and substitutes placeholders, and APEX evaluates no Gradle build."

    public static let authorizationLimitation =
        "Declaring a permission is not holding it. The user grants authorization at runtime and may revoke it at any time, and nothing APEX reads describes what any user granted."

    public static let nativeExecutionLimitation =
        "APEX has executed no Apple or Android code, started no simulator and touched no device. Nothing in this observation is evidence that the integration runs."
}
