import ApexCore
import ApexDiscovery
import ApexVerification
import Foundation

/// The Kotlin, JVM and Gradle adapter.
///
/// It owns every check that needs a Kotlin or JVM toolchain. Android and Kotlin
/// Multiplatform components are discovered and classified, and this adapter
/// states plainly which of their verification steps APEX does not yet perform
/// rather than offering a check that returns success without doing anything.
public struct KotlinAdapter: EcosystemAdapter {
    public let ecosystem = Ecosystem.kotlin

    public var checks: [CheckDescriptor] {
        [
            GradleWrapperCheck.descriptor,
            KotlinCompileCheck.descriptor,
            GradleChecks.compileDescriptor,
            GradleChecks.testDescriptor,
        ]
    }

    /// Reading the wrapper's configuration touches only files, and compiling
    /// the sources whose imports resolve from the standard library runs the
    /// compiler, not the project. The Gradle tasks are deliberately absent:
    /// they execute project-controlled build logic and have no default task.
    public let defaultCheckIDs = [GradleWrapperCheck.checkID, KotlinCompileCheck.checkID]

    public init() {}

    /// Claims Kotlin-ecosystem components only. A project root with no detected
    /// component is not claimed: without a Gradle build there is no Kotlin
    /// verification to perform, and saying so is more useful than a check that
    /// reports nothing.
    public func claims(_ component: ProjectComponent?) -> Bool {
        component?.ecosystem == .kotlin
    }

    public func run(checkID: String, context: CheckContext) async -> CheckEvidence {
        switch checkID {
        case GradleWrapperCheck.checkID:
            return GradleWrapperCheck().run(context: context)
        case KotlinCompileCheck.checkID:
            return await KotlinCompileCheck().run(context: context)
        case GradleChecks.compileCheckID:
            return await GradleChecks().runCompile(context: context)
        case GradleChecks.testCheckID:
            return await GradleChecks().runTest(context: context)
        default:
            return EvidenceBuilder(
                descriptor: CheckDescriptor(
                    id: checkID,
                    title: checkID,
                    ecosystem: .kotlin,
                    executesProjectCode: false,
                    synopsis: ""
                ),
                checkVersion: 0,
                context: context
            ).finish(
                outcome: .infrastructureError,
                summary: "The Kotlin adapter was asked for '\(checkID)', which it does not implement."
            )
        }
    }
}
