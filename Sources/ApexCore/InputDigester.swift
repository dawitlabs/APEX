import Foundation

/// Computes an ``InputIdentity`` over a stated set of files.
///
/// ## Why this spawns, and who may call it
///
/// For the same reason ``ArtifactHasher`` does: APEX ships no third-party
/// dependency, Foundation on Linux exposes no SHA-256, and implementing the
/// compression function in a repository with no vendor test suite to validate
/// it against would be worse than calling a tool the host already has. So this
/// lives in `ApexCore` beside the artifact hasher, and only the CLI calls it.
/// Neither the rule engine nor the certification gate can: they do not hold a
/// process runner, and the identity reaches them as a value
/// ([ADR 0027](Documentation/decisions/0027-evidence-trust-model.md)).
///
/// ## What the digest is, exactly
///
/// The canonical manifest is what `sha256sum` prints for the files, with the
/// paths **relative to the project root** and sorted, and the combined digest
/// is the SHA-256 of that manifest. Relative paths are what make the digest
/// reproducible on another machine; the shell equivalent is
///
/// ```sh
/// cd <project root> && printf '%s\0' <paths sorted> | xargs -0 sha256sum | sha256sum
/// ```
///
/// ## What is bounded
///
/// The file count, each file's size, the number of paths per invocation, and
/// the captured output. A bound that is reached is reported as
/// ``InputIdentity/truncated`` or in ``InputIdentity/refused``, never passed
/// over: an inventory that silently dropped a file would make a changed input
/// read as unchanged, which is the one thing this exists to stop.
public struct InputDigester: Sendable {
    /// Above this, the identity is a sample rather than a snapshot. Chosen to
    /// be larger than any single-component source tree APEX has met and still
    /// a bound.
    public static let maximumFileCount = 5000
    /// A source, configuration or lockfile input over 16 MiB is not one of
    /// those things. It is recorded as refused rather than hashed.
    public static let maximumFileByteCount = 16 << 20
    /// Paths per `sha256sum` invocation, well under every platform's ARG_MAX.
    public static let pathsPerInvocation = 400

    private let runner: ProcessRunning
    private let root: URL
    private let timeout: TimeInterval

    public init(runner: ProcessRunning, root: URL, timeout: TimeInterval = 120) {
        self.runner = runner
        self.root = root
        self.timeout = timeout
    }

    /// Hashes `relativePaths` and returns their identity.
    ///
    /// Never throws: a missing tool, an unreadable file and a failed
    /// invocation all come back as an identity with
    /// ``InputIdentity/unavailableReason`` set, because a thrown error here
    /// would read as APEX breaking rather than as evidence APEX could not
    /// collect.
    ///
    /// - Parameters:
    ///   - relativePaths: the input set, as the caller declared it. Sorted and
    ///     de-duplicated here, so the digest does not depend on call order.
    ///   - scope: how the caller would describe that set to a reader, so the
    ///     digest can be reproduced from the record.
    ///   - excluded: patterns deliberately left out, recorded so the gap is
    ///     stated.
    ///   - recordFileDigests: whether to keep the per-file map. A gate only
    ///     needs the combined digest; the map is what lets a mismatch name the
    ///     files that differ.
    public func identity(
        relativePaths: [String],
        scope: [String],
        excluded: [String] = [],
        recordFileDigests: Bool = true
    ) async -> InputIdentity {
        var identity = InputIdentity(scope: scope, excluded: excluded)
        let unique = Set(relativePaths).sorted()
        guard !unique.isEmpty else {
            identity.unavailableReason = "the declared input set is empty, so there was nothing to hash"
            return identity
        }
        guard let backend = ArtifactHasher.availableBackend() else {
            identity.unavailableReason = ArtifactHasher.unavailableReason
            return identity
        }

        var hashable: [String] = []
        var totalBytes = 0
        for relative in unique {
            let url = root.appendingPathComponent(relative)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                identity.refused.append("\(relative): no file at this path when the inputs were hashed")
                continue
            }
            guard !isDirectory.boolValue else {
                identity.refused.append("\(relative): a directory, which has no single digest")
                continue
            }
            let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
            guard size <= Self.maximumFileByteCount else {
                identity.refused.append("\(relative): \(size) bytes, over the \(Self.maximumFileByteCount)-byte input bound, and was not read")
                continue
            }
            if hashable.count == Self.maximumFileCount {
                identity.truncated = true
                break
            }
            hashable.append(relative)
            totalBytes += size
        }
        identity.fileCount = hashable.count
        identity.totalByteCount = totalBytes
        guard !hashable.isEmpty else {
            identity.unavailableReason = "none of the \(unique.count) declared inputs could be hashed; each reason is recorded"
            return identity
        }

        // One invocation per chunk, each with the paths in sorted order, so the
        // concatenated output is the canonical manifest with no further sort.
        var manifest = ""
        var digests: [String: String] = [:]
        for start in stride(from: 0, to: hashable.count, by: Self.pathsPerInvocation) {
            let chunk = Array(hashable[start..<min(start + Self.pathsPerInvocation, hashable.count)])
            let result: ProcessResult
            do {
                result = try await runner.run(ProcessInvocation(
                    executable: backend.executable,
                    arguments: backend.arguments + chunk,
                    workingDirectory: root.standardizedFileURL.path,
                    timeout: timeout,
                    maximumCapturedBytes: 8 << 20
                ))
            } catch {
                identity.unavailableReason = "\(backend.executable) could not be run over the inputs: \(String(describing: error))"
                return InputIdentity(
                    fileCount: identity.fileCount, totalByteCount: identity.totalByteCount,
                    scope: scope, excluded: excluded, refused: identity.refused,
                    truncated: identity.truncated, unavailableReason: identity.unavailableReason
                )
            }
            guard result.toolSucceeded else {
                identity.unavailableReason = result.timedOut
                    ? "\(backend.executable) was still hashing the inputs after \(Int(timeout))s and was terminated"
                    : "\(backend.executable) exited \(result.exitCode) over the inputs, so no manifest was produced"
                identity.combinedDigest = nil
                return identity
            }
            // A truncated capture would produce a digest over part of the
            // manifest, which is a reproducible number for the wrong set.
            guard !result.standardOutput.truncated else {
                identity.unavailableReason = "\(backend.executable) printed more than the captured bound over \(chunk.count) inputs, so the manifest was incomplete and nothing was hashed"
                identity.combinedDigest = nil
                return identity
            }
            manifest += result.standardOutput.text
            if recordFileDigests {
                for line in result.standardOutput.text.split(separator: "\n") {
                    let fields = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                    guard fields.count == 2, ArtifactDigest.isWellFormed(String(fields[0]).lowercased()) else { continue }
                    let path = fields[1].drop { $0 == " " || $0 == "*" }
                    digests[String(path)] = String(fields[0]).lowercased()
                }
            }
        }
        identity.fileDigests = digests

        switch await digest(ofManifest: manifest) {
        case .success(let value):
            identity.combinedDigest = value
        case .failure(let reason):
            identity.unavailableReason = reason
        }
        return identity
    }

    private enum ManifestDigest {
        case success(String)
        case failure(String)
    }

    /// Hashes the manifest text by writing it where the hashing tool can read
    /// it. Nothing else in APEX hashes a string, and inventing an in-process
    /// SHA-256 for one call site is exactly the trade ADR 0002 refuses.
    private func digest(ofManifest manifest: String) async -> ManifestDigest {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("apex-inputs-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return .failure("a scratch directory for the input manifest could not be created: \(error.localizedDescription)")
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("manifest.txt")
        do {
            try Data(manifest.utf8).write(to: file, options: .atomic)
        } catch {
            return .failure("the input manifest could not be written for hashing: \(error.localizedDescription)")
        }
        let hasher = ArtifactHasher(runner: runner, workingDirectory: directory.path)
        let result = await hasher.digest(of: file)
        guard let computed = result.computed else {
            return .failure(result.detail ?? "the input manifest was not hashed")
        }
        return .success(computed)
    }
}
