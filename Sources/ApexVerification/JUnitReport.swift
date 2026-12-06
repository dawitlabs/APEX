import ApexCore
import Foundation

public enum JUnitCaseStatus: String, Sendable, Equatable {
    case passed
    case failed
    case error
    case skipped
}

public struct JUnitCaseResult: Sendable, Equatable {
    public var name: String
    public var className: String?
    public var status: JUnitCaseStatus
    public var message: String?

    public init(name: String, className: String?, status: JUnitCaseStatus, message: String?) {
        self.name = name
        self.className = className
        self.status = status
        self.message = message
    }

    public var identity: String {
        className.map { "\($0).\(name)" } ?? name
    }
}

/// One `<testsuite>`. Declared counts and counted cases are kept apart: a
/// report that states a total APEX cannot corroborate is reported as such
/// rather than reconciled silently.
public struct JUnitSuiteResult: Sendable, Equatable {
    public var name: String
    public var declaredTests: Int?
    public var declaredFailures: Int?
    public var declaredErrors: Int?
    public var declaredSkipped: Int?
    public var timestamp: String?
    public var cases: [JUnitCaseResult]
    /// Portable path of the file this suite was read from.
    public var sourcePath: String
    /// True when the suite came from a `<testsuites>` roll-up rather than its
    /// own file.
    public var fromAggregate: Bool

    public init(
        name: String,
        declaredTests: Int?,
        declaredFailures: Int?,
        declaredErrors: Int?,
        declaredSkipped: Int?,
        timestamp: String?,
        cases: [JUnitCaseResult],
        sourcePath: String,
        fromAggregate: Bool
    ) {
        self.name = name
        self.declaredTests = declaredTests
        self.declaredFailures = declaredFailures
        self.declaredErrors = declaredErrors
        self.declaredSkipped = declaredSkipped
        self.timestamp = timestamp
        self.cases = cases
        self.sourcePath = sourcePath
        self.fromAggregate = fromAggregate
    }

    /// Identity used to drop a suite that appears both on its own and inside an
    /// aggregate roll-up.
    public var identity: String {
        "\(name)|\(timestamp ?? "")|\(declaredTests.map(String.init) ?? "?")"
    }

    public var skippedCount: Int? {
        if let declared = declaredSkipped { return declared }
        guard !cases.isEmpty else { return nil }
        return cases.filter { $0.status == .skipped }.count
    }

    /// Cases that actually ran: the declared total minus the skipped ones.
    /// A skipped test is never counted as executed.
    public var executedCount: Int? {
        if let declared = declaredTests {
            return max(0, declared - (skippedCount ?? 0))
        }
        guard !cases.isEmpty else { return nil }
        return cases.filter { $0.status != .skipped }.count
    }

    public var failedCount: Int? {
        if let failures = declaredFailures, let errors = declaredErrors { return failures + errors }
        if let failures = declaredFailures { return failures }
        guard !cases.isEmpty else { return nil }
        return cases.filter { $0.status == .failed || $0.status == .error }.count
    }
}

/// Why a results file contributed nothing.
public struct JUnitRejection: Error, Sendable, Equatable {
    public var path: String
    public var reason: String

    public init(path: String, reason: String) {
        self.path = path
        self.reason = reason
    }
}

/// Everything found in a set of JUnit result directories, with the provenance
/// needed to decide whether it describes this run.
public struct JUnitCollection: Sendable, Equatable {
    public var suites: [JUnitSuiteResult]
    public var filesRead: [String]
    public var staleFiles: [JUnitRejection]
    public var rejectedFiles: [JUnitRejection]
    public var duplicateSuites: [String]
    public var searchedDirectories: [String]
    public var missingDirectories: [String]
    public var truncated: Bool

    public init(
        suites: [JUnitSuiteResult] = [],
        filesRead: [String] = [],
        staleFiles: [JUnitRejection] = [],
        rejectedFiles: [JUnitRejection] = [],
        duplicateSuites: [String] = [],
        searchedDirectories: [String] = [],
        missingDirectories: [String] = [],
        truncated: Bool = false
    ) {
        self.suites = suites
        self.filesRead = filesRead
        self.staleFiles = staleFiles
        self.rejectedFiles = rejectedFiles
        self.duplicateSuites = duplicateSuites
        self.searchedDirectories = searchedDirectories
        self.missingDirectories = missingDirectories
        self.truncated = truncated
    }

    public var isEmpty: Bool { suites.isEmpty }

    /// `nil` where no suite stated or listed a usable total, so the count is
    /// unknown rather than zero.
    public var executed: Int? {
        let known = suites.compactMap(\.executedCount)
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    public var failed: Int? {
        let known = suites.compactMap(\.failedCount)
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    public var skipped: Int? {
        let known = suites.compactMap(\.skippedCount)
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    public var counts: TestCounts {
        TestCounts(
            executed: executed,
            failed: failed,
            frameworks: [FrameworkTestCounts(
                framework: "JUnitXML",
                executed: executed,
                failed: failed,
                source: "\(suites.count) suite\(suites.count == 1 ? "" : "s") in \(filesRead.count) JUnit XML file\(filesRead.count == 1 ? "" : "s")"
            )]
        )
    }

    public var failureDiagnostics: [Diagnostic] {
        suites.flatMap { suite in
            suite.cases
                .filter { $0.status == .failed || $0.status == .error }
                .map { testCase in
                    Diagnostic(
                        severity: .error,
                        file: suite.sourcePath,
                        message: "\(testCase.identity): \(testCase.message ?? "no message recorded")"
                    )
                }
        }
    }

    /// What a reader must not conclude from this collection.
    public var limitations: [String] {
        var lines: [String] = []
        if !staleFiles.isEmpty {
            lines.append("\(staleFiles.count) result file\(staleFiles.count == 1 ? " was" : "s were") older than the start of this run and were ignored: a report from an earlier run is not evidence that tests ran now.")
        }
        for rejection in rejectedFiles.prefix(10) {
            lines.append("\(rejection.path) was refused: \(rejection.reason)")
        }
        if !duplicateSuites.isEmpty {
            lines.append("\(duplicateSuites.count) suite\(duplicateSuites.count == 1 ? "" : "s") appeared in both a per-suite file and an aggregate roll-up and were counted once: \(duplicateSuites.prefix(5).joined(separator: ", ")).")
        }
        if let skipped, skipped > 0 {
            lines.append("\(skipped) test\(skipped == 1 ? " was" : "s were") skipped. Skipped tests are excluded from the executed count.")
        }
        if !missingDirectories.isEmpty {
            lines.append("No results directory at \(missingDirectories.joined(separator: ", ")).")
        }
        if truncated {
            lines.append("The result-file limit was reached, so the counts above are partial.")
        }
        if !suites.isEmpty {
            lines.append("Counts come from JUnit XML written by the build, parsed with external entities, DTDs and declared entities refused.")
        }
        return lines
    }
}

/// Reads JUnit XML results, and establishes whether they belong to this run.
///
/// Freshness is decided by file modification time against the moment the run
/// started. That is the only provenance a JUnit file offers: the format carries
/// no run identifier. Where it cannot be established, the caller classifies the
/// result as inconclusive rather than passing.
public enum JUnitResults {
    /// Modification times have second granularity on some filesystems, so a
    /// file written in the same second the run started is accepted.
    public static let freshnessTolerance: TimeInterval = 1

    public static func collect(
        directories: [URL],
        runStartedAt: Date,
        redactor: Redactor,
        limits: XMLReaderLimits = XMLReaderLimits(),
        maximumFiles: Int = 2000
    ) -> JUnitCollection {
        var collection = JUnitCollection()
        var seenSuites: Set<String> = []
        var files: [URL] = []

        for directory in directories {
            collection.searchedDirectories.append(redactor.portablePath(directory.path))
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                collection.missingDirectories.append(redactor.portablePath(directory.path))
                continue
            }
            guard let enumerator = FileManager.default.enumerator(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in enumerator {
                guard url.pathExtension.lowercased() == "xml" else { continue }
                files.append(url)
                if files.count >= maximumFiles {
                    collection.truncated = true
                    break
                }
            }
        }

        // Per-suite files first, so an aggregate roll-up is the duplicate.
        for url in files.sorted(by: { lhs, rhs in
            let lhsAggregate = lhs.lastPathComponent.lowercased().contains("testsuites")
            let rhsAggregate = rhs.lastPathComponent.lowercased().contains("testsuites")
            if lhsAggregate != rhsAggregate { return !lhsAggregate }
            return lhs.path < rhs.path
        }) {
            let portable = redactor.portablePath(url.path)
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil
            guard let modified else {
                collection.rejectedFiles.append(JUnitRejection(path: portable, reason: "its modification time could not be read, so it cannot be tied to this run"))
                continue
            }
            guard modified >= runStartedAt.addingTimeInterval(-freshnessTolerance) else {
                collection.staleFiles.append(JUnitRejection(
                    path: portable,
                    reason: "last written \(ISO8601DateFormatter().string(from: modified)), before this run started at \(ISO8601DateFormatter().string(from: runStartedAt))"
                ))
                continue
            }

            let root: XMLNode
            do {
                root = try XMLReader.parse(contentsOf: url, limits: limits)
            } catch let error as XMLReaderError {
                collection.rejectedFiles.append(JUnitRejection(path: portable, reason: error.description))
                continue
            } catch {
                collection.rejectedFiles.append(JUnitRejection(path: portable, reason: "unreadable: \(error.localizedDescription)"))
                continue
            }

            let suites: [JUnitSuiteResult]
            switch root.name {
            case "testsuite":
                suites = [suite(from: root, sourcePath: portable, fromAggregate: false, redactor: redactor)]
            case "testsuites":
                suites = root.children(named: "testsuite").map {
                    suite(from: $0, sourcePath: portable, fromAggregate: true, redactor: redactor)
                }
            default:
                collection.rejectedFiles.append(JUnitRejection(
                    path: portable,
                    reason: "root element is '\(root.name)'; APEX reads only JUnit <testsuite> and <testsuites> documents"
                ))
                continue
            }

            collection.filesRead.append(portable)
            for suite in suites {
                guard seenSuites.insert(suite.identity).inserted else {
                    collection.duplicateSuites.append(suite.name)
                    continue
                }
                collection.suites.append(suite)
            }
        }

        collection.suites.sort { $0.name < $1.name }
        collection.duplicateSuites = Array(Set(collection.duplicateSuites)).sorted()
        return collection
    }

    /// Reads one JUnit document the caller named explicitly.
    ///
    /// Distinct from ``collect(directories:runStartedAt:redactor:limits:maximumFiles:)``
    /// in the one way that matters: there is no freshness filter. `collect`
    /// searches directories and refuses a file written before the run started,
    /// because a file it stumbled on cannot be tied to the run. A file the
    /// caller named is a deliberate import, so it is read whatever its age and
    /// its age is judged by the release policy's own staleness bound instead.
    public static func read(
        file url: URL,
        redactor: Redactor,
        limits: XMLReaderLimits = XMLReaderLimits()
    ) -> Result<[JUnitSuiteResult], JUnitRejection> {
        let portable = redactor.portablePath(url.path)
        let root: XMLNode
        do {
            root = try XMLReader.parse(contentsOf: url, limits: limits)
        } catch let error as XMLReaderError {
            return .failure(JUnitRejection(path: portable, reason: error.description))
        } catch {
            return .failure(JUnitRejection(path: portable, reason: "unreadable: \(error.localizedDescription)"))
        }
        switch root.name {
        case "testsuite":
            return .success([suite(from: root, sourcePath: portable, fromAggregate: false, redactor: redactor)])
        case "testsuites":
            return .success(root.children(named: "testsuite").map {
                suite(from: $0, sourcePath: portable, fromAggregate: true, redactor: redactor)
            })
        default:
            return .failure(JUnitRejection(
                path: portable,
                reason: "root element is '\(root.name)'; APEX reads only JUnit <testsuite> and <testsuites> documents"
            ))
        }
    }

    static func suite(from node: XMLNode, sourcePath: String, fromAggregate: Bool, redactor: Redactor) -> JUnitSuiteResult {
        var cases: [JUnitCaseResult] = []
        for element in node.children(named: "testcase") {
            let status: JUnitCaseStatus
            var message: String?
            if let failure = element.children(named: "failure").first {
                status = .failed
                message = Self.message(from: failure, redactor: redactor)
            } else if let failure = element.children(named: "error").first {
                status = .error
                message = Self.message(from: failure, redactor: redactor)
            } else if element.children(named: "skipped").first != nil {
                status = .skipped
            } else {
                status = .passed
            }
            cases.append(JUnitCaseResult(
                name: element.attribute("name") ?? "(unnamed)",
                className: element.attribute("classname"),
                status: status,
                message: message
            ))
        }
        // Suites nested inside a suite contribute their own cases.
        for nested in node.children(named: "testsuite") {
            cases += Self.suite(from: nested, sourcePath: sourcePath, fromAggregate: fromAggregate, redactor: redactor).cases
        }
        return JUnitSuiteResult(
            name: node.attribute("name") ?? "(unnamed suite)",
            declaredTests: node.integer("tests"),
            declaredFailures: node.integer("failures"),
            declaredErrors: node.integer("errors"),
            declaredSkipped: node.integer("skipped"),
            timestamp: node.attribute("timestamp"),
            cases: cases,
            sourcePath: sourcePath,
            fromAggregate: fromAggregate
        )
    }

    /// A failure message can hold a stack trace with absolute paths, so it is
    /// made portable and truncated before it reaches persisted evidence.
    static func message(from node: XMLNode, redactor: Redactor, limit: Int = 500) -> String {
        let raw = [node.attribute("message"), node.attribute("type"), node.text.isEmpty ? nil : node.text]
            .compactMap { $0 }
            .joined(separator: " — ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let portable = redactor.portableText(raw)
        guard portable.count > limit else { return portable }
        return String(portable.prefix(limit)) + "… (truncated)"
    }
}
