import Foundation

/// What APEX established about an artifact's bytes.
///
/// Six states, and only one of them is `matched`. Round 06 had two: a declared
/// SHA-256 was pattern-checked and never recomputed, so a digest that was well
/// formed and wrong was indistinguishable from one that was right. The states
/// exist so that the difference between "nobody declared a digest", "somebody
/// declared one and nothing checked it", "APEX computed one and had nothing to
/// compare it with" and "APEX computed one and it does not match" cannot be
/// rounded up into a single boolean.
public enum DigestState: String, Codable, Sendable, CaseIterable {
    /// No digest was declared and none was computed. Nothing is established.
    case absent
    /// A digest was declared and APEX did not compute one, so the declaration
    /// establishes nothing about the bytes.
    case declared
    /// APEX computed the digest and there was no declared value to compare it
    /// with. This identifies the bytes; it does not confirm anybody's claim.
    case computed
    /// APEX computed the digest and it equals the declared value.
    case matched
    /// APEX computed the digest and it does **not** equal the declared value.
    case mismatched
    /// APEX could not compute it: no hashing backend on this host, the file is
    /// unreadable, over the size bound, or the tool failed. Absence of a
    /// mismatch here is not evidence of a match.
    case unavailable

    /// Only `matched` establishes content identity against an expected digest.
    /// `computed` establishes the identity of the bytes and nothing about the
    /// claim, because there was no claim.
    public var establishesExpectedIdentity: Bool { self == .matched }

    /// States that must stop an artifact being described as verified.
    public var withholdsAssurance: Bool { self != .matched }
}

/// A SHA-256 observation about one file.
///
/// **A matching digest establishes content identity against an expected
/// digest. It does not establish publisher authenticity.** Whoever supplied
/// the expected value could have computed it over bytes they also supplied; a
/// match says the two are the same bytes, not that they are the right bytes or
/// that a particular organisation produced them. Authenticity needs a
/// signature over the digest by a key whose holder is known, and APEX collects
/// no keys and verifies no signatures.
public struct ArtifactDigest: Codable, Sendable, Equatable {
    /// Always `sha256` today. The field exists so a record stays readable if
    /// another algorithm is ever added, not because another is supported.
    public var algorithm: String
    public var state: DigestState
    /// The owner's claim, lowercased, as declared.
    public var declared: String?
    /// What APEX computed, lowercase hex.
    public var computed: String?
    /// The file's size when APEX read it.
    public var byteCount: Int?
    /// The tool that computed it, so the claim can be reproduced by hand.
    public var backend: String?
    /// Why the state is what it is. Always set for `unavailable` and
    /// `mismatched`.
    public var detail: String?

    public init(
        algorithm: String = "sha256",
        state: DigestState,
        declared: String? = nil,
        computed: String? = nil,
        byteCount: Int? = nil,
        backend: String? = nil,
        detail: String? = nil
    ) {
        self.algorithm = algorithm
        self.state = state
        self.declared = declared
        self.computed = computed
        self.byteCount = byteCount
        self.backend = backend
        self.detail = detail
    }

    public static func absent() -> ArtifactDigest {
        ArtifactDigest(state: .absent, detail: "no digest was declared and none was computed")
    }

    public static func declaredOnly(_ declared: String) -> ArtifactDigest {
        ArtifactDigest(
            state: .declared,
            declared: declared,
            detail: "a digest is declared and APEX did not compute one, so nothing about the bytes was checked"
        )
    }

    public static func unavailable(_ reason: String, declared: String? = nil) -> ArtifactDigest {
        ArtifactDigest(state: .unavailable, declared: declared, detail: reason)
    }

    /// 64 lowercase hex digits. A declaration that is not this shape is not a
    /// SHA-256 and is refused before anything is computed.
    public static func isWellFormed(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    /// The first 64-character hex run in a tool's output.
    ///
    /// `sha256sum` and `shasum -a 256` print `<hex>  <path>`, `openssl dgst
    /// -sha256 -r` prints `<hex> *<path>` and plain `openssl dgst -sha256`
    /// prints `SHA2-256(<path>)= <hex>`. One parse covers all four rather than
    /// three format-specific ones, and it cannot pick up a path: a path
    /// component would have to be exactly 64 hex characters long and separated
    /// by whitespace to be mistaken for a digest, and the hex token is taken in
    /// order, so the digest is found first in every format above.
    public static func parseDigest(from output: String) -> String? {
        for field in output.split(whereSeparator: { $0.isWhitespace }) {
            let token = field.hasPrefix("*") ? String(field.dropFirst()) : String(field)
            let lowered = token.lowercased()
            if isWellFormed(lowered) { return lowered }
        }
        return nil
    }
}

/// Computes an artifact's SHA-256 with a system tool.
///
/// ## Why a system tool
///
/// APEX ships no third-party dependency ([ADR 0002](Documentation/decisions/0002-no-third-party-dependencies.md)),
/// Foundation on Linux exposes no SHA-256, and CryptoKit exists only on Apple
/// platforms. Writing the compression function here would be implementing a
/// cryptographic primitive in a repository that has no way to validate it
/// against a vendor's test suite, so APEX calls a tool that already ships on
/// the host and reports `unavailable` where none does. Three are tried, in
/// order, and the one that answered is recorded.
///
/// ## What is bounded
///
/// The tool streams the file, so nothing is held in memory; APEX bounds the
/// *input* instead. A file over ``maximumByteCount`` is refused unread, the
/// invocation carries a timeout, and only the first bytes of the tool's own
/// output are captured. There is no shell: the executable and the path are
/// passed to `execve` as an array.
public struct ArtifactHasher: Sendable {
    /// Each candidate, with the arguments that make it print a parseable
    /// digest. `--` is not passed: `openssl dgst` does not accept it, and the
    /// path is always absolute, so it can never be read as an option.
    public struct Backend: Sendable, Equatable {
        public let executable: String
        public let arguments: [String]

        public init(executable: String, arguments: [String]) {
            self.executable = executable
            self.arguments = arguments
        }
    }

    public static let backends: [Backend] = [
        Backend(executable: "sha256sum", arguments: []),
        Backend(executable: "shasum", arguments: ["-a", "256"]),
        Backend(executable: "openssl", arguments: ["dgst", "-sha256", "-r"]),
    ]

    private let runner: ProcessRunning
    private let workingDirectory: String
    /// 8 GiB. Larger than any application artifact anyone ships, and a bound
    /// rather than no bound.
    public let maximumByteCount: Int
    public let timeout: TimeInterval

    public init(
        runner: ProcessRunning,
        workingDirectory: String,
        maximumByteCount: Int = 8 << 30,
        timeout: TimeInterval = 300
    ) {
        self.runner = runner
        self.workingDirectory = workingDirectory
        self.maximumByteCount = maximumByteCount
        self.timeout = timeout
    }

    /// The first backend this host has, or nil. Resolved against PATH, so a
    /// report can name the tool that would run before anything runs.
    public static func availableBackend(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Backend? {
        backends.first { SystemProcessRunner.resolve(executable: $0.executable, environment: environment) != nil }
    }

    public static var unavailableReason: String {
        "no SHA-256 backend on this host: none of \(backends.map(\.executable).joined(separator: ", ")) is on PATH, so the artifact's bytes were not hashed and a declared digest establishes nothing"
    }

    /// Hashes the file at `url`, comparing against `declared` where given.
    ///
    /// Never throws for an environment problem: a missing tool, an unreadable
    /// file and a failed invocation all return `unavailable` with the reason,
    /// because a thrown error at this layer would be reported as APEX breaking
    /// rather than as evidence APEX could not collect.
    public func digest(of url: URL, declared: String? = nil) async -> ArtifactDigest {
        let declaredNormalized = declared?.lowercased()
        if let declaredNormalized, !ArtifactDigest.isWellFormed(declaredNormalized) {
            return .unavailable(
                "the declared digest is not 64 lowercase hex digits, so it is not a SHA-256 and nothing was compared against it",
                declared: declaredNormalized
            )
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return .unavailable("the artifact is not at this path, so its bytes were not hashed", declared: declaredNormalized)
        }
        guard !isDirectory.boolValue else {
            return .unavailable("the artifact is a directory, which has no single digest", declared: declaredNormalized)
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let byteCount = (attributes?[.size] as? NSNumber)?.intValue
        if let byteCount, byteCount > maximumByteCount {
            return .unavailable(
                "the artifact is \(byteCount) bytes, over the \(maximumByteCount)-byte hashing bound, and was not read",
                declared: declaredNormalized
            )
        }

        guard let backend = Self.availableBackend() else {
            return .unavailable(Self.unavailableReason, declared: declaredNormalized)
        }

        let result: ProcessResult
        do {
            result = try await runner.run(ProcessInvocation(
                executable: backend.executable,
                arguments: backend.arguments + [url.standardizedFileURL.path],
                workingDirectory: workingDirectory,
                timeout: timeout,
                maximumCapturedBytes: 4096
            ))
        } catch {
            return .unavailable(
                "\(backend.executable) could not be run: \(String(describing: error))",
                declared: declaredNormalized
            )
        }

        guard result.toolSucceeded else {
            let why = result.timedOut
                ? "timed out after \(Int(timeout))s"
                : "exited \(result.exitCode)"
            return ArtifactDigest(
                state: .unavailable,
                declared: declaredNormalized,
                byteCount: byteCount,
                backend: backend.executable,
                detail: "\(backend.executable) \(why), so the artifact was not hashed"
            )
        }
        guard let computed = ArtifactDigest.parseDigest(from: result.standardOutput.text) else {
            return ArtifactDigest(
                state: .unavailable,
                declared: declaredNormalized,
                byteCount: byteCount,
                backend: backend.executable,
                detail: "\(backend.executable) exited 0 but printed no SHA-256 APEX could read, so nothing was established"
            )
        }

        guard let declaredNormalized else {
            return ArtifactDigest(
                state: .computed,
                computed: computed,
                byteCount: byteCount,
                backend: backend.executable,
                detail: "no digest was declared, so this identifies the bytes and confirms no claim"
            )
        }
        let matched = computed == declaredNormalized
        return ArtifactDigest(
            state: matched ? .matched : .mismatched,
            declared: declaredNormalized,
            computed: computed,
            byteCount: byteCount,
            backend: backend.executable,
            detail: matched
                ? "the artifact's bytes hash to the declared digest, which establishes content identity and not publisher authenticity"
                : "the artifact's bytes hash to \(computed), not to the declared \(declaredNormalized): this is not the file the declaration describes"
        )
    }
}
