import ApexCore
import Foundation

/// Reads and writes benchmark evidence under the project's performance
/// directory.
///
/// The accepted baseline is a separate file with exactly one writer:
/// `apex benchmark accept`. A benchmark run never touches it. A runner that
/// updated the baseline it is measured against would make every gate green and
/// would look identical to one that works.
public struct BenchmarkStore: Sendable {
    public static let defaultRelativeDirectory = ".apex/performance"
    public static let baselineFileName = "baseline.json"
    public static let runsDirectoryName = "runs"

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public init(projectRoot: URL, relativeDirectory: String = BenchmarkStore.defaultRelativeDirectory) {
        self.directory = projectRoot.appendingPathComponent(relativeDirectory, isDirectory: true)
    }

    public var runsDirectory: URL { directory.appendingPathComponent(Self.runsDirectoryName, isDirectory: true) }
    public var baselineURL: URL { directory.appendingPathComponent(Self.baselineFileName) }

    /// File names sort chronologically, so "latest" needs no index.
    public static func fileName(for run: BenchmarkRun) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let stamp = formatter.string(from: run.generatedAt)
        let suffix = run.runID.replacingOccurrences(of: "-", with: "").prefix(8)
        return "bench-\(stamp)-\(suffix).json"
    }

    @discardableResult
    public func save(_ run: BenchmarkRun) throws -> URL {
        try FileManager.default.createDirectory(at: runsDirectory, withIntermediateDirectories: true)
        let url = runsDirectory.appendingPathComponent(Self.fileName(for: run))
        try run.encoded().write(to: url, options: .atomic)
        return url
    }

    public func runFiles() -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(at: runsDirectory, includingPropertiesForKeys: nil)) ?? []
        return contents
            .filter { $0.lastPathComponent.hasPrefix("bench-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    public func load(at url: URL) throws -> BenchmarkRun {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ApexError.evidenceUnreadable(path: url.path, reason: error.localizedDescription)
        }
        do {
            return try BenchmarkRun.decode(from: data)
        } catch let error as ApexError {
            throw error
        } catch {
            throw ApexError.evidenceUnreadable(path: url.path, reason: String(describing: error))
        }
    }

    public func loadLatest() throws -> (run: BenchmarkRun, url: URL) {
        guard let url = runFiles().last else {
            throw ApexError.noEvidence(runsDirectory.path)
        }
        return (try load(at: url), url)
    }

    public func loadBaseline() throws -> BenchmarkRun? {
        guard FileManager.default.fileExists(atPath: baselineURL.path) else { return nil }
        return try load(at: baselineURL)
    }

    /// Writes the accepted baseline. Refuses to replace an existing one unless
    /// the caller passes `force`, so a baseline is never lost by accident.
    public func acceptBaseline(_ run: BenchmarkRun, force: Bool) throws -> URL {
        if FileManager.default.fileExists(atPath: baselineURL.path), !force {
            throw ApexError.configurationExists(baselineURL.path)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try run.encoded().write(to: baselineURL, options: .atomic)
        return baselineURL
    }
}
