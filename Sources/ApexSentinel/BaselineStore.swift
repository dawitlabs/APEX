import ApexCore
import Foundation

/// Reads and writes the baseline file.
///
/// The only writer is `apex baseline create`. `apex audit` reads it and never
/// touches it: an audit that added its own findings to the baseline would make
/// the gate permanently green and would look exactly like a tool that works.
///
/// It lives here rather than in the CLI because the agent layer reads a
/// baseline too, and a second copy of this type is how two readers come to
/// disagree about which findings a project has accepted.
public struct BaselineStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    public func load() throws -> SentinelBaseline? {
        guard exists else { return nil }
        return try SentinelBaseline.decode(from: try Data(contentsOf: url))
    }

    public func write(_ baseline: SentinelBaseline) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try baseline.encoded().write(to: url, options: .atomic)
    }
}
