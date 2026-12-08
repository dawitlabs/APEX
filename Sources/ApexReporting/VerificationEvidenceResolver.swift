import ApexCore
import ApexDiscovery
import Foundation

extension VerificationEvidenceResolution {
    /// Resolves the latest verification run for one project, once, for every
    /// consumer that needs to know whether it has been verified.
    ///
    /// `try?` was the defect this replaces: it collapsed "nothing has been
    /// verified" and "the latest run could not be read" into the same `nil`,
    /// so making the evidence file unparseable produced the same answer as
    /// never having run `apex verify`.
    public static func resolve(
        store: EvidenceStore,
        projectName: String,
        treeRevision: String?,
        relativePath: (URL) -> String = { $0.lastPathComponent }
    ) -> VerificationEvidenceResolution {
        let latest: (record: RunRecord, url: URL)
        do {
            latest = try store.loadLatest()
        } catch let error as ApexError {
            switch error {
            case .noEvidence:
                return .absent
            default:
                return VerificationEvidenceResolution(
                    availability: .unreadable,
                    freshness: .absent,
                    bundle: nil,
                    reason: "the latest run could not be read: \(error.localizedDescription)"
                )
            }
        } catch {
            return VerificationEvidenceResolution(
                availability: .unreadable,
                freshness: .absent,
                bundle: nil,
                reason: "the latest run could not be read: \(error.localizedDescription)"
            )
        }

        let bundle = latest.record.evidence
        let path = relativePath(latest.url)
        guard bundle.projectName == projectName else {
            return VerificationEvidenceResolution(
                availability: .foreignProject,
                freshness: .absent,
                bundle: nil,
                path: path,
                reason: "run \(bundle.runID) records project '\(bundle.projectName)', not '\(projectName)'"
            )
        }

        return VerificationEvidenceResolution(
            availability: .available,
            freshness: freshness(
                ofRecorded: bundle.checks.compactMap(\.sourceRevision).first,
                againstTree: treeRevision,
                exists: true
            ),
            bundle: bundle,
            path: path
        )
    }
}
