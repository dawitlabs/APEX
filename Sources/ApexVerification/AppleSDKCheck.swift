import ApexCore
import ApexDiscovery
import Foundation

/// Reports, honestly, whether Apple-platform verification is possible here.
///
/// On Linux this is always `unsupported`: the host cannot resolve an Apple SDK.
/// That is a fact about the machine, never a defect in the inspected project,
/// and it is what a handoff to a macOS or device runner is built on.
public struct AppleSDKCheck: Sendable {
    public static let checkID = "apple.sdk"
    public static let checkVersion = 1

    private let redactor: Redactor

    public init(redactor: Redactor) {
        self.redactor = redactor
    }

    public func run(
        location: ProjectLocation,
        environment: EnvironmentReport,
        sourceRevision: String?
    ) -> CheckEvidence {
        let started = Date()

        func evidence(outcome: CheckOutcome, summary: String, limitations: [String]) -> CheckEvidence {
            CheckEvidence(
                checkID: Self.checkID,
                checkVersion: Self.checkVersion,
                title: "Apple SDK verification availability",
                outcome: outcome,
                summary: summary,
                startedAt: started,
                durationSeconds: Date().timeIntervalSince(started),
                workingDirectory: redactor.portablePath(location.root.path),
                sourceRevision: sourceRevision,
                limitations: limitations
            )
        }

        guard EnvironmentProbe.platformSupportsAppleSDK else {
            return evidence(
                outcome: .unsupported,
                summary: "Apple SDK verification is not available on \(environment.operatingSystem); it requires macOS with Xcode.",
                limitations: [
                    "No claim is made about whether this project compiles, links or runs against an Apple SDK.",
                    "Targets importing UIKit, SwiftUI, AppKit or other Apple frameworks remain unverified beyond syntax parsing.",
                    "This is a limitation of the host, not a finding about the project.",
                    "To verify these targets, run APEX on macOS with Xcode installed, or hand off to a macOS runner.",
                ]
            )
        }
        guard environment.appleVerificationAvailable else {
            return evidence(
                outcome: .unsupported,
                summary: "This host is macOS but a usable Apple SDK and xcodebuild were not both detected.",
                limitations: [
                    "xcodebuild state: \(environment.capability("xcodebuild")?.state.rawValue ?? "unknown").",
                    "Apple SDK state: \(environment.capability("apple.sdk")?.state.rawValue ?? "unknown").",
                    "Install Xcode and select it with xcode-select to enable Apple-platform verification.",
                ]
            )
        }
        return evidence(
            outcome: .skipped,
            summary: "An Apple SDK and xcodebuild are available, but APEX 0.1 implements no Apple-platform build or device checks yet.",
            limitations: [
                "Detection only. APEX 0.1 does not run xcodebuild, inspect binaries or certify physical devices.",
                "Apple-platform build, binary-inspection and device checks are planned modules; see Documentation/architecture/modules.md.",
            ]
        )
    }
}
