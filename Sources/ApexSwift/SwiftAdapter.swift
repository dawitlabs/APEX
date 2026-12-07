import ApexCore
import ApexDiscovery
import ApexVerification
import Foundation

/// The Swift and Apple-platform adapter.
///
/// It owns the checks that need a Swift toolchain, and nothing else in APEX
/// knows how SwiftPM is invoked or what a `.xcodeproj` means.
public struct SwiftAdapter: EcosystemAdapter {
    public let ecosystem = Ecosystem.swift

    public var checks: [CheckDescriptor] {
        [
            SwiftSyntaxCheck.descriptor,
            SwiftTypeCheck.descriptor,
            SwiftConcurrencyCheck.descriptor,
            SwiftPMChecks.manifestDescriptor,
            SwiftPMChecks.buildDescriptor,
            SwiftPMChecks.testDescriptor,
            AppleSDKCheck.descriptor,
        ]
    }

    /// Parsing every discovered source needs no configuration and runs none
    /// of the project's own code. Type checking is left out of the default
    /// because it needs a compilation context the owner states.
    public let defaultCheckIDs = [SwiftSyntaxCheck.checkID]

    public init() {}

    /// Claims Swift-ecosystem components, and the bare project root: a
    /// directory of loose Swift files has no manifest and so no component, but
    /// its sources can still be parsed and type-checked.
    public func claims(_ component: ProjectComponent?) -> Bool {
        guard let component else { return true }
        return component.ecosystem == .swift
    }

    public func run(checkID: String, context: CheckContext) async -> CheckEvidence {
        switch checkID {
        case SwiftSyntaxCheck.checkID:
            return await SwiftSyntaxCheck().run(context: context)
        case SwiftTypeCheck.checkID:
            return await SwiftTypeCheck().run(context: context)
        case SwiftConcurrencyCheck.checkID:
            return await SwiftConcurrencyCheck().run(context: context)
        case SwiftPMChecks.manifestCheckID:
            return await SwiftPMChecks().runManifest(context: context)
        case SwiftPMChecks.buildCheckID:
            return await SwiftPMChecks().runBuild(context: context)
        case SwiftPMChecks.testCheckID:
            return await SwiftPMChecks().runTest(context: context)
        case AppleSDKCheck.checkID:
            return AppleSDKCheck().run(context: context)
        default:
            return EvidenceBuilder(
                descriptor: CheckDescriptor(
                    id: checkID,
                    title: checkID,
                    ecosystem: .swift,
                    executesProjectCode: false,
                    synopsis: ""
                ),
                checkVersion: 0,
                context: context
            ).finish(
                outcome: .infrastructureError,
                summary: "The Swift adapter was asked for '\(checkID)', which it does not implement."
            )
        }
    }
}
