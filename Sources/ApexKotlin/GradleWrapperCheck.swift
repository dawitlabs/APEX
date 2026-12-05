import ApexCore
import ApexDiscovery
import ApexVerification
import Foundation

/// Inspects a Gradle Wrapper without running it.
///
/// `gradlew` is a shell script that executes `gradle-wrapper.jar`, which
/// downloads and runs a Gradle distribution named in a properties file. All
/// three are content the inspected project controls. Running the wrapper to ask
/// its version would execute that content and, on a cold cache, fetch a
/// distribution over the network. So this check reads, and reports what it read.
public struct GradleWrapperCheck: Sendable {
    public static let checkID = "kotlin.gradle.wrapper"
    public static let checkVersion = 1

    public static let descriptor = CheckDescriptor(
        id: checkID,
        title: "Gradle Wrapper configuration",
        ecosystem: .kotlin,
        executesProjectCode: false,
        requiredCapabilities: [],
        synopsis: "Read the Gradle Wrapper's distribution URL and checksum configuration. Executes nothing."
    )

    public init() {}

    public func run(context: CheckContext) -> CheckEvidence {
        let builder = EvidenceBuilder(descriptor: Self.descriptor, checkVersion: Self.checkVersion, context: context)
        let limitations = [
            "The wrapper was read as a file and never executed, so its real Gradle version is not established here.",
            "A declared checksum is not a verified checksum: Gradle verifies it when it downloads, and APEX did not download anything.",
        ]

        let scope = context.component?.relativePath
        let wrappers = context.inventory.gradleWrappers.filter { wrapper in
            guard let scope, scope != "." else { return true }
            return wrapper.propertiesPath == scope || wrapper.propertiesPath.hasPrefix(scope + "/")
        }

        guard !wrappers.isEmpty else {
            let usesGradle = context.component?.buildSystems.contains(.gradle) ?? false
            return builder.finish(
                outcome: usesGradle ? .failed : .skipped,
                summary: usesGradle
                    ? "This Gradle component has no gradle/wrapper/gradle-wrapper.properties, so the Gradle version it builds with is not pinned anywhere in the repository."
                    : "No Gradle Wrapper was discovered in this scope.",
                limitations: limitations + (usesGradle
                    ? ["Without a wrapper, every machine builds with whatever Gradle it happens to have installed."]
                    : [])
            )
        }

        var findings: [Diagnostic] = []
        var details: [String] = []
        for wrapper in wrappers {
            guard let url = wrapper.distributionURL else {
                findings.append(Diagnostic(
                    severity: .error, file: wrapper.propertiesPath,
                    message: "no distributionUrl is declared, so the wrapper cannot resolve a Gradle distribution"
                ))
                continue
            }
            details.append("\(wrapper.propertiesPath): \(url)")
            if !url.hasPrefix("https://") {
                findings.append(Diagnostic(
                    severity: .error, file: wrapper.propertiesPath,
                    message: "distributionUrl is not https: '\(url)'. A distribution fetched over a plaintext channel can be replaced in transit."
                ))
            }
            if wrapper.distributionChecksum == nil {
                findings.append(Diagnostic(
                    severity: .warning, file: wrapper.propertiesPath,
                    message: "no distributionSha256Sum is declared, so Gradle will not verify the distribution it downloads"
                ))
            }
            if wrapper.jarPath == nil {
                findings.append(Diagnostic(
                    severity: .warning, file: wrapper.propertiesPath,
                    message: "no gradle-wrapper.jar is present beside this properties file"
                ))
            }
            if wrapper.scriptPaths.isEmpty {
                findings.append(Diagnostic(
                    severity: .note, file: wrapper.propertiesPath,
                    message: "no gradlew script was found for this wrapper"
                ))
            }
        }

        let errors = findings.filter { $0.severity == .error }
        let tally = FileTally(
            discovered: wrappers.count,
            attempted: wrappers.count,
            passed: wrappers.count - errors.count,
            failed: errors.count
        )
        if !errors.isEmpty {
            return builder.finish(
                outcome: .failed,
                summary: "\(errors.count) of \(wrappers.count) Gradle Wrapper configurations are unsafe to trust: \(errors.prefix(2).map(\.message).joined(separator: "; "))",
                files: tally,
                diagnostics: findings,
                limitations: limitations
            )
        }
        return builder.finish(
            outcome: .passed,
            summary: "\(wrappers.count) Gradle Wrapper configuration\(wrappers.count == 1 ? "" : "s") declare an https distribution: \(details.joined(separator: ", ")).",
            files: tally,
            diagnostics: findings,
            limitations: limitations
        )
    }
}
