import Foundation

/// A validated project root plus the APEX paths derived from it.
public struct ProjectLocation: Sendable, Equatable {
    public let root: URL

    /// - Throws: `ApexError.pathNotFound` or `.notADirectory` when `path` is not a usable root.
    public init(path: String) throws {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw ApexError.pathNotFound(url.path)
        }
        guard isDirectory.boolValue else {
            throw ApexError.notADirectory(url.path)
        }
        self.root = url.resolvingSymlinksInPath().standardizedFileURL
    }

    public var apexDirectory: URL { root.appendingPathComponent(".apex", isDirectory: true) }
    public var configurationFile: URL { root.appendingPathComponent(ApexConfiguration.defaultRelativePath) }

    public func evidenceDirectory(for configuration: ApexConfiguration?) -> URL {
        let relative = configuration?.reporting.evidenceDirectory ?? ".apex/evidence"
        return root.appendingPathComponent(relative, isDirectory: true)
    }

    public var displayName: String {
        root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent
    }

    /// Reads the configuration, or returns `nil` when the project has not been initialized.
    public func loadConfiguration() throws -> ApexConfiguration? {
        guard FileManager.default.fileExists(atPath: configurationFile.path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: configurationFile)
        } catch {
            throw ApexError.unreadable(path: configurationFile.path, reason: error.localizedDescription)
        }
        return try ApexConfiguration.decode(from: data)
    }

    public func requireConfiguration() throws -> ApexConfiguration {
        guard let configuration = try loadConfiguration() else {
            throw ApexError.configurationMissing(configurationFile.path)
        }
        return configuration
    }
}
