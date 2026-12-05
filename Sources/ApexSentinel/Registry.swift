import Foundation

/// The rules that belong to no single ecosystem.
///
/// A static array, like the adapter registry
/// ([ADR 0008](../../Documentation/decisions/0008-static-adapter-registry.md)).
/// The ecosystem rules live in their ecosystem's target and are added to this
/// list by the CLI, which is the one place that knows about both.
public enum UniversalRules {
    public static let all: [any SentinelRule] = [
        ForbiddenImportRule(),
        LayerCycleRule(),
        GradleWrapperChecksumRule(),
        InsecureGradleDistributionRule(),
        InsecureRepositoryRule(),
        CredentialInURLRule(),
        MissingLockfileRule(),
        ExpiredSuppressionRule(),
        MissingVerificationRule(),
    ]
}
