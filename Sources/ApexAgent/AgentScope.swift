import ApexCore
import Foundation

/// Why a path was refused. Each case is a distinct attack, named so that a
/// test can assert the refusal happened for the right reason rather than
/// merely that something failed.
public enum ScopeRefusal: String, Codable, Sendable, CaseIterable {
    /// The argument named an absolute path outside the permitted root.
    case outsideRoot = "outside_root"
    /// The argument walked upwards with `..`.
    case parentTraversal = "parent_traversal"
    /// A component resolved, through a symbolic link, to a location outside
    /// the permitted root.
    case symbolicLinkEscape = "symbolic_link_escape"
    /// The argument was empty, or carried a byte no path may hold.
    case malformed = "malformed"
    /// The argument asked for an operation this scope does not grant.
    case notAuthorized = "not_authorized"

    public var explanation: String {
        switch self {
        case .outsideRoot: return "the path is outside the project root this server was started with"
        case .parentTraversal: return "the path leaves the project root with '..'"
        case .symbolicLinkEscape: return "a symbolic link in the path leads outside the project root"
        case .malformed: return "the path is empty or holds a byte no path may hold"
        case .notAuthorized: return "this server was not authorized to do that"
        }
    }
}

public struct ScopeError: Error, Sendable, Equatable, CustomStringConvertible {
    public let refusal: ScopeRefusal
    /// What was asked for, as given. Never the resolved location: a refusal
    /// message that printed where a link pointed would be the disclosure the
    /// refusal exists to prevent.
    public let requested: String

    public init(refusal: ScopeRefusal, requested: String) {
        self.refusal = refusal
        self.requested = requested
    }

    public var description: String {
        "refused '\(requested)': \(refusal.explanation)"
    }
}

/// Bounds on one request, so a malformed or hostile message cannot exhaust the
/// host. Every figure is a count of bytes or of items, never a timeout: this
/// module runs no process and opens no socket, so there is nothing to time out.
public struct AgentLimits: Sendable, Equatable {
    /// The largest protocol message the transport will read. A longer line is
    /// refused without being parsed.
    public var maximumRequestBytes: Int
    /// The largest file a tool will read when a tool argument names one.
    public var maximumReadBytes: Int
    /// The default ceiling on a generated context document.
    public var defaultContextBytes: Int
    /// The ceiling a caller may raise the context budget to.
    public var maximumContextBytes: Int
    /// How many tool calls one server process will answer before refusing more.
    /// A client that loops is a client holding this process open; the cap is
    /// high enough that no real session reaches it.
    public var maximumToolCalls: Int

    public static let `default` = AgentLimits(
        maximumRequestBytes: 1 << 20,
        maximumReadBytes: 8 << 20,
        defaultContextBytes: 16_000,
        maximumContextBytes: 512_000,
        maximumToolCalls: 10_000
    )

    public init(
        maximumRequestBytes: Int,
        maximumReadBytes: Int,
        defaultContextBytes: Int,
        maximumContextBytes: Int,
        maximumToolCalls: Int
    ) {
        self.maximumRequestBytes = maximumRequestBytes
        self.maximumReadBytes = maximumReadBytes
        self.defaultContextBytes = defaultContextBytes
        self.maximumContextBytes = maximumContextBytes
        self.maximumToolCalls = maximumToolCalls
    }
}

/// The one project this server may read, and the operations it may perform.
///
/// The root is established when the process starts, from the path its operator
/// named on the command line. Nothing a client sends can change it, widen it or
/// add a second one: a tool argument may name a path *within* the root, and
/// every such argument passes through `resolve`, which confines it
/// (ADR 0023).
///
/// `allowsExecution` is a field rather than an argument because a request
/// cannot carry authorization: a client sending `allowExecution: true` is a
/// model asserting it has permission, which is not the same as having it. The
/// only writer of this field is the process's own launch configuration, and in
/// this build nothing sets it to true — `ApexAgent` links neither
/// `ApexVerification` nor `ApexBenchmark`, so no module reachable from here can
/// build or test anything.
public struct AgentScope: Sendable {
    public let root: URL
    public let allowsExecution: Bool
    public let limits: AgentLimits

    public init(root: URL, allowsExecution: Bool = false, limits: AgentLimits = .default) throws {
        let location = try ProjectLocation(path: root.path)
        self.root = location.root.resolvingSymlinksInPath().standardizedFileURL
        self.allowsExecution = allowsExecution
        self.limits = limits
    }

    public var location: ProjectLocation {
        // The root was validated by ProjectLocation in the initializer, so this
        // cannot fail; a failure here would be a programming error, not a
        // condition a caller can handle.
        get throws { try ProjectLocation(path: root.path) }
    }

    /// Resolves a path a client named, or refuses it.
    ///
    /// The walk is component by component, resolving symbolic links at each
    /// step and re-checking containment, because a single resolution of the
    /// whole string answers nothing about a path whose leaf does not exist yet
    /// — and "does not exist yet" is exactly the state a hostile argument
    /// arrives in.
    public func resolve(_ requested: String) throws -> URL {
        guard !requested.isEmpty, !requested.contains("\0") else {
            throw ScopeError(refusal: .malformed, requested: requested)
        }

        let relative: String
        if requested.hasPrefix("/") {
            let candidate = URL(fileURLWithPath: requested).standardizedFileURL
            guard let suffix = Self.relativeComponents(of: candidate, under: root) else {
                throw ScopeError(refusal: .outsideRoot, requested: requested)
            }
            relative = suffix.joined(separator: "/")
        } else {
            relative = requested
        }

        var current = root
        for component in relative.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            if component == ".." {
                throw ScopeError(refusal: .parentTraversal, requested: requested)
            }
            current = current.appendingPathComponent(String(component))
            let resolved = current.resolvingSymlinksInPath().standardizedFileURL
            guard Self.relativeComponents(of: resolved, under: root) != nil else {
                throw ScopeError(refusal: .symbolicLinkEscape, requested: requested)
            }
            current = resolved
        }
        return current
    }

    /// Reads a file a client named, bounded by `limits.maximumReadBytes`.
    public func read(_ requested: String) throws -> Data {
        let url = try resolve(requested)
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let size = attributes?[.size] as? Int, size > limits.maximumReadBytes {
            throw ApexError.unreadable(
                path: relativePath(of: url),
                reason: "the file is \(size) bytes and this server reads at most \(limits.maximumReadBytes)"
            )
        }
        guard let data = FileManager.default.contents(atPath: url.path) else {
            throw ApexError.pathNotFound(relativePath(of: url))
        }
        return data
    }

    /// The path as a reader of the report should see it: relative to the root,
    /// so no report this server produces discloses where the project sits on
    /// the operator's filesystem.
    public func relativePath(of url: URL) -> String {
        Self.relativeComponents(of: url.standardizedFileURL, under: root)?.joined(separator: "/") ?? url.lastPathComponent
    }

    /// Component-wise containment. A string prefix test would accept
    /// `/srv/project-secrets` as inside `/srv/project`.
    static func relativeComponents(of candidate: URL, under root: URL) -> [String]? {
        let rootParts = root.standardizedFileURL.pathComponents
        let parts = candidate.standardizedFileURL.pathComponents
        guard parts.count >= rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else {
            return nil
        }
        return Array(parts.dropFirst(rootParts.count))
    }
}
