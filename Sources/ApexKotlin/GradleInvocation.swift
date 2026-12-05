import ApexCore
import ApexDiscovery
import ApexVerification
import Foundation

/// What Gradle reported about one task.
public enum GradleTaskState: String, Sendable, Equatable {
    /// Gradle ran the task's actions.
    case executed
    case upToDate = "up_to_date"
    case fromCache = "from_cache"
    case noSource = "no_source"
    case skipped
    case failed

    /// True only where Gradle actually did the task's work in this invocation.
    /// An up-to-date, cached, source-free or skipped task did not.
    public var didWork: Bool { self == .executed }
}

public struct GradleTaskRecord: Sendable, Equatable {
    public var path: String
    public var state: GradleTaskState

    public init(path: String, state: GradleTaskState) {
        self.path = path
        self.state = state
    }
}

/// Reads task outcomes out of Gradle's plain console output.
///
/// `BUILD SUCCESSFUL` says the build did not fail. It does not say a task ran:
/// Gradle prints it just the same when every task was up to date, served from
/// the build cache, or had no source at all. Those states are recorded
/// separately so no check can mistake them for work performed.
public enum GradleOutputParser {
    public static func parse(_ output: String) -> (tasks: [GradleTaskRecord], buildSucceeded: Bool?, buildFailed: Bool) {
        var tasks: [GradleTaskRecord] = []
        var succeeded: Bool?
        var failed = false

        for rawLine in output.split(separator: "\n") {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line == "BUILD SUCCESSFUL" || line.hasPrefix("BUILD SUCCESSFUL in ") {
                succeeded = true
                continue
            }
            if line == "BUILD FAILED" || line.hasPrefix("BUILD FAILED in ") {
                succeeded = false
                failed = true
                continue
            }
            guard line.hasPrefix("> Task ") else { continue }
            let remainder = String(line.dropFirst("> Task ".count)).trimmingCharacters(in: .whitespaces)
            let parts = remainder.split(separator: " ", maxSplits: 1).map(String.init)
            guard let path = parts.first else { continue }
            let marker = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces).uppercased() : ""
            let state: GradleTaskState
            switch marker {
            case "": state = .executed
            case "UP-TO-DATE": state = .upToDate
            case "FROM-CACHE": state = .fromCache
            case "NO-SOURCE": state = .noSource
            case "SKIPPED": state = .skipped
            case "FAILED": state = .failed
            default: state = .executed
            }
            tasks.append(GradleTaskRecord(path: path, state: state))
        }
        return (tasks, succeeded, failed)
    }
}

/// How APEX will invoke Gradle, resolved before any process starts.
public struct GradleRunner: Sendable {
    public enum Source: Sendable, Equatable {
        case hostInstallation
        case projectWrapper
    }

    public var executable: String
    public var source: Source
    public var buildRoot: URL
    public var gradleUserHome: String?

    public init(executable: String, source: Source, buildRoot: URL, gradleUserHome: String?) {
        self.executable = executable
        self.source = source
        self.buildRoot = buildRoot
        self.gradleUserHome = gradleUserHome
    }

    public enum Unavailable: Error, Sendable, Equatable {
        case noGradle
        case wrapperNotAuthorized(String)
        case wrapperMissing
    }

    /// Resolves the Gradle to use.
    ///
    /// The project's own wrapper is refused by default. `gradlew` is a script
    /// that runs `gradle-wrapper.jar`, which fetches and executes a
    /// distribution the project names: trusting it is a decision the owner
    /// makes per project, not a default.
    public static func resolve(context: CheckContext) -> Result<GradleRunner, Unavailable> {
        let buildRoot = Self.buildRoot(context: context)
        let home = ProcessInfo.processInfo.environment["GRADLE_USER_HOME"]
        let policy = context.configuration.verification.kotlin

        if policy?.allowProjectWrapper == true {
            let script = buildRoot.appendingPathComponent("gradlew")
            guard FileManager.default.isExecutableFile(atPath: script.path) else {
                return .failure(.wrapperMissing)
            }
            return .success(GradleRunner(executable: script.path, source: .projectWrapper, buildRoot: buildRoot, gradleUserHome: home))
        }
        // The environment probe already resolved Gradle, and resolving it twice
        // invites the two answers to disagree.
        let probed = context.environment.capability("gradle")
        if let gradle = probed?.state.isExecutable == true ? probed?.path : nil {
            return .success(GradleRunner(executable: gradle, source: .hostInstallation, buildRoot: buildRoot, gradleUserHome: home))
        }
        if let gradle = SystemProcessRunner.resolve(executable: "gradle") {
            return .success(GradleRunner(executable: gradle, source: .hostInstallation, buildRoot: buildRoot, gradleUserHome: home))
        }
        let script = buildRoot.appendingPathComponent("gradlew")
        if FileManager.default.isExecutableFile(atPath: script.path) {
            return .failure(.wrapperNotAuthorized(context.redactor.portablePath(script.path)))
        }
        return .failure(.noGradle)
    }

    /// The directory holding the Gradle settings file that owns this component,
    /// since Gradle must be invoked from a build root.
    static func buildRoot(context: CheckContext) -> URL {
        let settingsDirectories = Set(
            context.inventory.manifests
                .map(\.path)
                .filter { path in
                    EcosystemSignatures.gradleSettingsNames.contains(URL(fileURLWithPath: path).lastPathComponent)
                }
                .map { path -> String in
                    guard let slash = path.lastIndex(of: "/") else { return "." }
                    return String(path[path.startIndex..<slash])
                }
        )
        var candidate = context.component?.relativePath ?? "."
        while true {
            if settingsDirectories.contains(candidate) {
                return candidate == "." ? context.location.root : context.location.root.appendingPathComponent(candidate, isDirectory: true)
            }
            guard candidate != "." else { break }
            guard let slash = candidate.lastIndex(of: "/") else {
                candidate = "."
                continue
            }
            candidate = String(candidate[candidate.startIndex..<slash])
        }
        return context.location.root
    }

    /// Arguments common to every Gradle invocation APEX makes.
    ///
    /// `--no-daemon` keeps Gradle from leaving a long-lived process behind. It
    /// does not guarantee that every descendant Gradle starts, such as a Kotlin
    /// compile daemon or a test JVM, is gone when the build returns.
    public func arguments(tasks: [String], offline: Bool) -> [String] {
        var arguments = tasks
        arguments += ["--no-daemon", "--console=plain", "--stacktrace"]
        if offline { arguments.append("--offline") }
        return arguments
    }

    public var description: String {
        switch source {
        case .hostInstallation: return "the host's gradle installation"
        case .projectWrapper: return "the project's own Gradle Wrapper, explicitly authorized"
        }
    }

    public var limitations: [String] {
        var lines = [
            "Gradle runs as an ordinary child process with the user's privileges. APEX's process runner is not a sandbox.",
            "--no-daemon stops Gradle keeping a daemon alive. It is not a guarantee that every descendant process, such as a Kotlin compile daemon or a test JVM, has exited when the build returns.",
        ]
        switch source {
        case .projectWrapper:
            lines.append("The project's Gradle Wrapper was executed. A wrapper script and its JAR are project-controlled code, and the distribution it runs is named by the project.")
        case .hostInstallation:
            lines.append("The host's Gradle was used, which may be a different version from the one the project's wrapper pins.")
        }
        if let gradleUserHome {
            lines.append("GRADLE_USER_HOME is \(gradleUserHome); the build read and wrote caches there.")
        } else {
            lines.append("GRADLE_USER_HOME is unset, so Gradle used ~/.gradle for its caches and any credentials stored there.")
        }
        lines.append("Gradle's --offline flag stops dependency resolution reaching a repository. It is not an operating-system network sandbox: build logic can still open a socket.")
        return lines
    }
}
