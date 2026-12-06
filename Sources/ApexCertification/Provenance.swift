import ApexCore
import Foundation

/// What a release candidate's provenance fields do and do not establish.
///
/// The fields themselves live where they belong: the revision, branch,
/// dirty-tree flag and lockfile digests in ``SourceRevisionEvidence``; the
/// build system, configuration, target, toolchain and timings in
/// ``BuildEvidence``; the artifact's digest and size in ``ArtifactEvidence``;
/// and the verification time on the candidate. This type holds the catalogue
/// of lockfiles worth digesting and the four sentences that stop the record
/// being read as more than it is.
public enum Provenance {
    /// Dependency lockfiles whose digest is worth recording. A lockfile's
    /// digest changes when a dependency changes, which makes a dependency
    /// change visible without resolving anything or reaching a network.
    public static let lockfileNames = [
        "Package.resolved",
        "Podfile.lock",
        "Cartfile.resolved",
        "gradle.lockfile",
        "gradle/verification-metadata.xml",
        "yarn.lock",
        "package-lock.json",
        "pnpm-lock.yaml",
        "bun.lock",
        "Gemfile.lock",
    ]

    /// Where SwiftPM and CocoaPods keep a lockfile, relative to a component.
    public static func lockfileCandidates(componentPath: String) -> [String] {
        let prefix = componentPath.isEmpty || componentPath == "." ? "" : componentPath + "/"
        return lockfileNames.map { prefix + $0 }
    }

    public static let notReproducibleLimitation =
        "Recording a revision, a toolchain, a configuration and a digest does not make a build reproducible. Reproducibility means two independent builds of the same source produce byte-identical artifacts, which needs a deterministic toolchain, pinned dependencies, a fixed timestamp and a fixed build path. APEX records fields; it does not establish that property and does not claim it."

    public static let noSourceCorrespondenceLimitation =
        "An artifact digest recorded next to a revision does not prove the artifact was built from that revision. It proves somebody recorded the two together. The correspondence is established only where the build evidence itself names the artifact it produced, which is what the artifactCorrespondence requirement checks."

    public static let importedProvenanceLimitation =
        "Provenance a document supplied stays marked imported however complete it looks. A field is not evidence of the run that would have produced it."

    public static let attestationNotImplementedLimitation =
        "There is no in-toto statement, no SLSA provenance predicate and no Sigstore bundle here, and this round builds none. The fields recorded are the ones such a predicate would need — subject digest, builder identity, source revision, build configuration, dependency identities — so that emitting one later is a serialization rather than a redesign."

    public static let noPrivatePathsLimitation =
        "Absolute paths and credentials are kept out of the record: a build command is recorded as the identity of the command rather than its command line, and every artifact path is project-relative or a file name."

    public static let all = [
        notReproducibleLimitation,
        noSourceCorrespondenceLimitation,
        importedProvenanceLimitation,
        attestationNotImplementedLimitation,
        noPrivatePathsLimitation,
    ]

    /// A path safe to record: project-relative, no `..`, not absolute, and
    /// with no home directory in it. Used so a candidate written on one
    /// machine does not carry its author's filesystem layout.
    public static func recordablePath(_ path: String, root: URL) -> String {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path
        if standardized.hasPrefix(rootPath + "/") {
            return String(standardized.dropFirst(rootPath.count + 1))
        }
        // Outside the project: the file name alone, so no directory of
        // anybody's leaks into a document that gets attached to a pull request.
        return (standardized as NSString).lastPathComponent
    }
}
