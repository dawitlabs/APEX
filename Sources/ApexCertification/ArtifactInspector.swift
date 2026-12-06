import ApexCore
import Foundation

/// What a single `apex certify inspect` established.
public struct ArtifactInspection: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var apexVersion: String
    public var generatedAt: Date
    public var artifact: ArtifactEvidence
    public var signature: SignatureEvidence?
    public var runtimeComposition: RuntimeCompositionEvidence?
    /// Set where the artifact could not be inspected at all.
    public var refusal: String?

    public init(
        schemaVersion: Int = ArtifactInspection.currentSchemaVersion,
        apexVersion: String = Apex.version,
        generatedAt: Date,
        artifact: ArtifactEvidence,
        signature: SignatureEvidence? = nil,
        runtimeComposition: RuntimeCompositionEvidence? = nil,
        refusal: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.apexVersion = apexVersion
        self.generatedAt = generatedAt
        self.artifact = artifact
        self.signature = signature
        self.runtimeComposition = runtimeComposition
        self.refusal = refusal
    }

    /// Inspection reports; it does not judge. The one case that exits non-zero
    /// is an artifact whose metadata was refused, because then the command did
    /// not do what it was asked.
    public var exitCode: ApexExitCode {
        refusal == nil ? .success : .verificationFailed
    }
}

/// Dispatches to the right inspector, and refuses a hostile archive before
/// anything inside it is read.
///
/// The order is the point: the central directory is validated first, and an
/// archive with a traversing name, an absolute name, a symbolic link, a
/// duplicate entry, an implausible ratio or malformed metadata is reported and
/// **not** read further. Nothing is extracted in either case, so the refusal
/// is a statement about what a consumer should not do rather than a narrow
/// escape.
public enum ArtifactInspector {
    public static let noExecutionLimitation =
        "Nothing read out of this artifact was executed, and nothing was written anywhere. Inspection is reads at bounded offsets."

    public static func inspect(
        at url: URL,
        displayPath: String,
        digest: ArtifactDigest,
        declaredComposition: RuntimeComposition = .unspecified,
        approvedFrameworks: [String] = [],
        limits: ArchiveLimits = ArchiveLimits(),
        now: Date = Date()
    ) -> ArtifactInspection {
        let kind = ArtifactKind.infer(path: url.lastPathComponent)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        guard exists else {
            return ArtifactInspection(
                generatedAt: now,
                artifact: ArtifactEvidence(kind: kind, path: displayPath, digest: digest),
                refusal: "there is no file or directory at this path"
            )
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let byteCount = isDirectory.boolValue ? nil : (attributes?[.size] as? NSNumber)?.intValue

        let source: ArtifactSource
        if isDirectory.boolValue {
            switch ArtifactSource.scanDirectory(at: url) {
            case .success(let value): source = value
            case .failure(let reason):
                return ArtifactInspection(
                    generatedAt: now,
                    artifact: ArtifactEvidence(kind: kind, path: displayPath, digest: digest),
                    refusal: "the bundle directory was not inspected: \(reason.reason)"
                )
            }
        } else {
            let reader = ArchiveReader(limits: limits)
            let inventory = reader.inventory(at: url, displayPath: displayPath)
            if inventory.unreadable {
                return ArtifactInspection(
                    generatedAt: now,
                    artifact: ArtifactEvidence(
                        kind: kind, path: displayPath, byteCount: byteCount,
                        digest: digest, archive: inventory,
                        limitations: inventory.limitations
                    ),
                    refusal: inventory.findings.first.map { "\($0.defect.rawValue): \($0.detail)" }
                        ?? "the archive's metadata was not read"
                )
            }
            if inventory.refusesExtraction {
                // The inventory and every finding are reported in full; what
                // stops is reading the entries, because an archive that is
                // unsafe to extract is one whose entry names cannot be
                // trusted to mean what they say.
                let blocking = inventory.findings.filter { $0.defect.refusesExtraction }
                return ArtifactInspection(
                    generatedAt: now,
                    artifact: ArtifactEvidence(
                        kind: kind, path: displayPath, byteCount: byteCount,
                        digest: digest, archive: inventory,
                        observations: ["the archive's structure was read and its contents were not"],
                        limitations: inventory.limitations + [noExecutionLimitation]
                    ),
                    refusal: "\(blocking.count) archive defect(s) make this artifact unsafe to extract, so its entries were not read: "
                        + blocking.map { "\($0.defect.rawValue)\($0.entry.map { e in " at '\(e)'" } ?? "")" }
                            .sorted().joined(separator: "; ")
                )
            }
            source = .archive(url: url, inventory: inventory, reader: reader)
        }

        let inspected: (artifact: ArtifactEvidence, signature: SignatureEvidence)
        switch kind {
        case .ipa, .xcarchive, .applicationBundle:
            inspected = AppleArtifactInspector.inspect(
                kind: kind, source: source, displayPath: displayPath,
                byteCount: byteCount, digest: digest
            )
        case .apk, .androidAppBundle:
            inspected = AndroidArtifactInspector.inspect(
                kind: kind, source: source, url: url, displayPath: displayPath,
                byteCount: byteCount, digest: digest
            )
        case .machO, .elf, .other:
            return ArtifactInspection(
                generatedAt: now,
                artifact: ArtifactEvidence(
                    kind: kind, path: displayPath, byteCount: byteCount, digest: digest,
                    archive: source.archiveInventory,
                    observations: ["\(source.entryNames.count) entr\(source.entryNames.count == 1 ? "y" : "ies") in the archive"],
                    limitations: (source.archiveInventory?.limitations ?? []) + [noExecutionLimitation]
                ),
                refusal: "'\((displayPath as NSString).pathExtension)' is not an artifact form APEX inspects. Supported: .ipa, .xcarchive, .app, .apk, .aab"
            )
        }

        let composition = RuntimeCompositionDetector.evaluate(
            declared: declaredComposition,
            entryNames: source.entryNames,
            embeddedFrameworks: inspected.artifact.embeddedFrameworks,
            approvedFrameworks: approvedFrameworks
        )

        var artifact = inspected.artifact
        artifact.limitations.append(noExecutionLimitation)
        return ArtifactInspection(
            generatedAt: now,
            artifact: artifact,
            signature: inspected.signature,
            runtimeComposition: composition
        )
    }
}
