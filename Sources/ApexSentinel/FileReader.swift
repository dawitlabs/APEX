import ApexCore
import Foundation

/// Why a file could not be read. A rule that gets one of these has not
/// established the absence of a defect, and the engine records that.
public enum FileReadFailure: Error, Sendable, Equatable {
    case unreadable(String)
    case tooLarge(byteCount: Int, limit: Int)
    case notValidUTF8
    case outsideProject
}

public extension FileReadFailure {
    /// A sentence a report can print, naming the limit that was hit rather than
    /// saying only that something went wrong.
    var describe: String {
        switch self {
        case .unreadable(let path): return "could not be opened (\(path))"
        case .tooLarge(let byteCount, let limit):
            return byteCount > 0
                ? "is \(byteCount) bytes, over the \(limit)-byte read limit"
                : "was not read: the audit's total read budget of \(limit) bytes was exhausted"
        case .notValidUTF8: return "is not valid UTF-8"
        case .outsideProject: return "resolves outside the project root"
        }
    }
}

public struct FileReadLimits: Sendable {
    /// A rule reads configuration and source, not archives. An Android manifest
    /// over a megabyte is not a manifest anyone wrote.
    public var maximumBytes: Int
    /// Ceiling on the total read in one audit, so a repository of large files
    /// cannot make the engine read gigabytes.
    public var maximumTotalBytes: Int
    /// Ceiling on distinct files held in the cache at once.
    public var maximumCachedFiles: Int

    public init(maximumBytes: Int = 1_048_576, maximumTotalBytes: Int = 134_217_728, maximumCachedFiles: Int = 2_048) {
        self.maximumBytes = maximumBytes
        self.maximumTotalBytes = maximumTotalBytes
        self.maximumCachedFiles = maximumCachedFiles
    }
}

/// Reads project files once each, within bounds, and refuses to leave the
/// project root.
///
/// Read once because thirteen rules over one repository would otherwise read
/// `build.gradle.kts` thirteen times. Bounded because every byte here is input
/// the inspected project controls. Confined to the root because a symlink in the
/// project is project-controlled content too, and discovery already declined to
/// follow it.
public final class ProjectFileReader {
    public let root: URL
    public let limits: FileReadLimits

    private var cache: [String: Result<String, FileReadFailure>] = [:]
    private var totalBytesRead = 0
    private var budgetExhausted = false

    /// Files whose content was actually read from disk, for the resource report.
    public private(set) var filesRead = 0
    public private(set) var bytesRead = 0

    public init(root: URL, limits: FileReadLimits = FileReadLimits()) {
        self.root = root.standardizedFileURL
        self.limits = limits
    }

    /// `path` is relative to the project root.
    public func text(at path: String) -> Result<String, FileReadFailure> {
        if let cached = cache[path] { return cached }
        let result = load(path)
        if cache.count < limits.maximumCachedFiles {
            cache[path] = result
        }
        return result
    }

    public var exhaustedBudget: Bool { budgetExhausted }

    private func load(_ path: String) -> Result<String, FileReadFailure> {
        guard let url = resolve(path) else { return .failure(.outsideProject) }
        if budgetExhausted { return .failure(.tooLarge(byteCount: 0, limit: limits.maximumTotalBytes)) }

        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let size = attributes?[.size] as? Int, size > limits.maximumBytes {
            return .failure(.tooLarge(byteCount: size, limit: limits.maximumBytes))
        }

        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return .failure(.unreadable(path))
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: limits.maximumBytes) else {
            return .failure(.unreadable(path))
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return .failure(.notValidUTF8)
        }

        totalBytesRead += data.count
        bytesRead += data.count
        filesRead += 1
        if totalBytesRead > limits.maximumTotalBytes { budgetExhausted = true }
        return .success(text)
    }

    /// Rejects an absolute path, a `..` segment, and any path whose resolved
    /// location leaves the root. The last one is what stops a symlink pointing
    /// outside the project from being read through a relative path that looks
    /// harmless.
    public func resolve(_ path: String) -> URL? {
        guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return nil }
        let candidate = root.appendingPathComponent(path).standardizedFileURL
        let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
        let rootResolved = root.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.path == rootResolved.path || resolved.path.hasPrefix(rootResolved.path + "/") else {
            return nil
        }
        return candidate
    }

    public func exists(_ path: String) -> Bool {
        guard let url = resolve(path) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }
}
