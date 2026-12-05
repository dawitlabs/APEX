import Foundation

public enum ApexError: Error, CustomStringConvertible, Equatable {
    case invalidArgument(String)
    case unknownCommand(String)
    case pathNotFound(String)
    case notADirectory(String)
    case unreadable(path: String, reason: String)
    case configurationExists(String)
    case configurationMissing(String)
    case configurationInvalid(reason: String)
    case unsupportedSchemaVersion(found: Int, supported: Int)
    case executableNotFound(String)
    case processFailedToStart(executable: String, reason: String)
    case noEvidence(String)
    case evidenceUnreadable(path: String, reason: String)

    public var description: String {
        switch self {
        case .invalidArgument(let detail):
            return detail
        case .unknownCommand(let name):
            return "unknown command '\(name)'"
        case .pathNotFound(let path):
            return "path does not exist: \(path)"
        case .notADirectory(let path):
            return "not a directory: \(path)"
        case .unreadable(let path, let reason):
            return "cannot read \(path): \(reason)"
        case .configurationExists(let path):
            return "configuration already exists at \(path); use --force to replace it"
        case .configurationMissing(let path):
            return "no APEX configuration at \(path); run 'apex init' first"
        case .configurationInvalid(let reason):
            return "invalid configuration: \(reason)"
        case .unsupportedSchemaVersion(let found, let supported):
            return "configuration schemaVersion \(found) is not supported by APEX \(Apex.version) (supports \(supported))"
        case .executableNotFound(let name):
            return "executable not found on PATH: \(name)"
        case .processFailedToStart(let executable, let reason):
            return "could not start \(executable): \(reason)"
        case .noEvidence(let path):
            return "no verification evidence found in \(path); run 'apex verify' first"
        case .evidenceUnreadable(let path, let reason):
            return "cannot read evidence at \(path): \(reason)"
        }
    }

    /// The process exit code this failure maps to.
    public var exitCode: ApexExitCode {
        switch self {
        case .invalidArgument, .unknownCommand, .configurationExists, .configurationMissing,
             .configurationInvalid, .unsupportedSchemaVersion, .noEvidence:
            return .usageError
        case .pathNotFound, .notADirectory, .unreadable, .executableNotFound,
             .processFailedToStart, .evidenceUnreadable:
            return .infrastructureError
        }
    }
}
