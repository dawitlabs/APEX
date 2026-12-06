import ApexCore
import ApexDiscovery
import Foundation

public enum ReportFormat: String, Sendable, CaseIterable {
    case terminal
    case json
    case markdown

    public static func parse(_ raw: String) throws -> ReportFormat {
        guard let format = ReportFormat(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown report format '\(raw)'. Available: \(ReportFormat.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return format
    }
}

/// Derives the actions a reader can take from the outcomes actually recorded.
///
/// Nothing here is invented: every line is traceable to a check's outcome. The
/// check ids are plain strings on purpose, so reporting does not link the
/// adapters it describes and therefore cannot execute anything.
public enum Recommendations {
    static let remediations: [String: [CheckOutcome: String]] = [
        "swift.syntax": [
            .failed: "Fix the parse errors listed above; no later check can be trusted while sources do not parse.",
        ],
        "swift.typecheck": [
            .failed: "Fix the type errors listed above.",
            .inconclusive: "Nothing could be type-checked in an isolated context. Configure verification.swift.typecheckSourceGroups to state groups that compile together.",
        ],
        "swiftpm.manifest": [
            .notExecuted: "Run 'apex verify --checks swiftpm.manifest --allow-manifest' to read the package's declared targets.",
        ],
        "swiftpm.build": [
            .notExecuted: "Run 'apex verify --checks swiftpm.build --allow-build' to find out whether the package compiles.",
            .failed: "Fix the compiler errors listed above, or confirm the failing targets are not meant to build on this platform.",
        ],
        "swiftpm.test": [
            .notExecuted: "Run 'apex verify --checks swiftpm.test --allow-test' to execute the suite; no test evidence exists yet.",
            .inconclusive: "The test run produced no usable verdict. Read the diagnostics above before treating this suite as green.",
            .failed: "Fix the failing tests listed above.",
        ],
        "apple.sdk": [
            .unsupported: "Apple-platform targets are unverified here. Re-run APEX on macOS with Xcode to cover them.",
        ],
        "kotlin.gradle.wrapper": [
            .failed: "Fix the Gradle Wrapper configuration listed above: pin an https distribution and a distributionSha256Sum.",
        ],
        "kotlin.compile": [
            .unsupported: "No Kotlin toolchain is available here. Install kotlinc, or run APEX where one exists, to compile Kotlin sources.",
            .failed: "Fix the Kotlin compilation errors listed above.",
        ],
        "kotlin.gradle.compile": [
            .notExecuted: "Name the build's real compile task in verification.kotlin.gradleCompileTasks, then run 'apex verify --checks kotlin.gradle.compile --allow-build'.",
            .unsupported: "No Gradle is available here. Install Gradle, or authorize the project's wrapper, to run Gradle tasks.",
            .inconclusive: "Gradle did no work for the requested task. Check whether it was up to date, cached or source-free before treating this as a compilation.",
            .failed: "Fix the Gradle build errors listed above.",
        ],
        "kotlin.gradle.test": [
            .notExecuted: "Name the build's real test task in verification.kotlin.gradleTestTasks, then run 'apex verify --checks kotlin.gradle.test --allow-test'.",
            .unsupported: "No Gradle is available here, so no Kotlin test evidence exists.",
            .inconclusive: "No fresh JUnit XML proves tests ran. Read the task outcomes above before treating this suite as green.",
            .failed: "Fix the failing Kotlin tests listed above.",
        ],
    ]

    public static func derive(from record: RunRecord) -> [String] {
        var lines: [String] = []
        for check in record.evidence.checks {
            if let line = remediations[check.checkID]?[check.outcome] {
                lines.append(line)
            }
        }
        if record.evidence.checks.isEmpty {
            lines.append("No checks ran. Run 'apex verify' to collect evidence.")
        }
        if record.inventory?.truncated == true {
            lines.append("The inventory was truncated. Raise discovery.maximumFileCount or narrow discovery.sourceRoots.")
        }
        var seen: Set<String> = []
        return lines.filter { seen.insert($0).inserted }
    }
}

/// Plain-text and Markdown rendering. JSON rendering is separate and never
/// passes through any styling, so machine output cannot contain escape codes.
public struct ReportRenderer: Sendable {
    public struct Style: Sendable {
        public var color: Bool
        public var verbose: Bool

        public init(color: Bool, verbose: Bool = false) {
            self.color = color
            self.verbose = verbose
        }
    }

    private let style: Style

    public init(style: Style) {
        self.style = style
    }

    // MARK: Shared vocabulary

    public static func label(for outcome: CheckOutcome) -> String {
        switch outcome {
        case .passed: return "PASS"
        case .failed: return "FAIL"
        case .skipped: return "SKIP"
        case .unsupported: return "UNSUPPORTED"
        case .notExecuted: return "NOT RUN"
        case .inconclusive: return "INCONCLUSIVE"
        case .infrastructureError: return "ERROR"
        }
    }

    public static func label(for status: OverallStatus) -> String {
        switch status {
        case .passed: return "PASSED"
        case .failed: return "FAILED"
        case .inconclusive: return "INCONCLUSIVE"
        case .notExecuted: return "NO VERIFICATION RUN"
        }
    }

    /// Styling is applied to sanitized text: `TerminalLine.styled` runs the
    /// value through `SafeText.plain` before wrapping it in ANSI, and emits no
    /// ANSI at all when colour is off.
    private func colored(_ text: String, _ code: String) -> TerminalLine {
        TerminalLine.styled(text, code, color: style.color)
    }

    private func styled(_ outcome: CheckOutcome) -> TerminalLine {
        let text = Self.label(for: outcome)
        switch outcome {
        case .passed: return colored(text, "32")
        case .failed, .infrastructureError: return colored(text, "31")
        case .inconclusive: return colored(text, "33")
        case .skipped, .unsupported, .notExecuted: return colored(text, "90")
        }
    }

    // MARK: Terminal

    /// The outcome mix, appended to the status word. A run whose only passing
    /// check is one that reads a file is not the same as a verified project,
    /// and the status line must not let the two look alike.
    static func composition(_ evidence: EvidenceBundle) -> String {
        let counts = CheckOutcome.allCases.compactMap { outcome -> String? in
            let count = evidence.checks(withOutcome: outcome).count
            return count == 0 ? nil : "\(count) \(outcome.rawValue)"
        }
        guard counts.count > 1 else { return "" }
        let withheld = evidence.checks.filter { !$0.outcome.isPassing }.count
        return "  (\(counts.joined(separator: ", ")); \(withheld) established nothing)"
    }

    public func terminal(_ record: RunRecord) -> String {
        var lines: [TerminalLine] = []
        let evidence = record.evidence
        lines.append(colored("APEX \(evidence.apexVersion) — verification report", "1"))
        lines.append("Project:  \(evidence.projectName) (\(evidence.projectRoot))")
        lines.append("Host:     \(evidence.hostPlatform) \(evidence.hostArchitecture)")
        lines.append("Run:      \(evidence.runID) at \(ISO8601DateFormatter().string(from: evidence.generatedAt))")
        if let revision = evidence.checks.compactMap(\.sourceRevision).first {
            lines.append("Revision: \(revision)")
        }
        lines.append("Status:   \(statusText(evidence.overallStatus))\(Self.composition(evidence))")
        lines.append("")

        if let inventory = record.inventory {
            lines.append(colored("Project inventory", "1"))
            lines.append("  kinds:              \(inventory.detectedKinds.map(\.rawValue).joined(separator: ", "))")
            if !inventory.components.isEmpty {
                lines.append("  components:         \(inventory.components.count)")
                for component in inventory.components {
                    let ecosystem = component.ecosystem?.rawValue ?? "no adapter"
                    lines.append("    \(component.id.padded(to: 34)) \(component.classification.rawValue) (\(ecosystem), \(component.sourceCounts.total) sources)")
                }
            }
            lines.append("  production sources: \(inventory.productionSources.count)")
            lines.append("  test sources:       \(inventory.testSources.count)  (files, not tests)")
            lines.append("  unclassified:       \(inventory.unclassifiedSources.count)")
            lines.append("  manifests:          \(inventory.manifests.count)")
            if inventory.truncated { lines.append("  " + colored("inventory truncated", "33")) }
            lines.append("")
        }

        if let environment = record.environment {
            lines.append(colored("Environment capabilities", "1"))
            for capability in environment.capabilities {
                lines.append("  \(capability.state.rawValue.padded(to: 24)) \(capability.id)\(capability.detail.map { " — \($0)" } ?? "")")
            }
            lines.append("")
        }

        lines.append(colored("Checks", "1"))
        if evidence.checks.isEmpty {
            lines.append("  none recorded")
        }
        for check in evidence.checks {
            let scope = check.componentID.map { " [\($0)]" } ?? ""
            lines.append("  \(styled(check.outcome))  \(check.checkID)\(scope) — \(check.title)")
            lines.append("      \(check.summary)")
            if let files = check.files {
                lines.append("      files: \(files.discovered) discovered, \(files.attempted) attempted, \(files.passed) passed, \(files.failed) failed, \(files.skipped) skipped")
            }
            if let counts = check.testCounts {
                lines.append("      tests: \(counts.executed.map(String.init) ?? "unknown") executed, \(counts.failed.map(String.init) ?? "unknown") failed")
                for framework in counts.frameworks {
                    lines.append("             \(framework.framework): \(framework.executed.map(String.init) ?? "unknown") executed (\(framework.source))")
                }
                if let testFiles = counts.testFilesDiscovered {
                    lines.append("             \(testFiles) test source \(testFiles == 1 ? "file" : "files") discovered (files, not tests)")
                }
            }
            for command in check.commands where style.verbose {
                lines.append("      ran: \(command.executable) \(command.arguments.joined(separator: " ")) → exit \(command.exitCode.map(String.init) ?? "n/a")")
            }
            for diagnostic in check.errorDiagnostics.prefix(style.verbose ? 200 : 5) {
                lines.append("      \(colored("error", "31")) \(location(diagnostic)) \(diagnostic.message)")
            }
            let hidden = check.errorDiagnostics.count - (style.verbose ? 200 : 5)
            if hidden > 0 { lines.append("      … \(hidden) more errors (use --verbose)") }
            for limitation in check.limitations where style.verbose {
                lines.append("      limitation: \(limitation)")
            }
            lines.append("")
        }

        let recommendations = Recommendations.derive(from: record)
        if !recommendations.isEmpty {
            lines.append(colored("Recommendations", "1"))
            for recommendation in recommendations { lines.append("  - \(recommendation)") }
            lines.append("")
        }

        if !style.verbose {
            let limitationCount = evidence.checks.reduce(0) { $0 + $1.limitations.count }
            if limitationCount > 0 {
                lines.append("\(limitationCount) recorded limitations are hidden; run with --verbose or read the JSON report.")
            }
        }
        return lines.joinedDocument()
    }

    private func statusText(_ status: OverallStatus) -> TerminalLine {
        switch status {
        case .passed: return colored(Self.label(for: status), "32")
        case .failed: return colored(Self.label(for: status), "31")
        case .inconclusive: return colored(Self.label(for: status), "33")
        case .notExecuted: return colored(Self.label(for: status), "90")
        }
    }

    private func location(_ diagnostic: Diagnostic) -> String {
        guard let file = diagnostic.file else { return "" }
        if let line = diagnostic.line {
            return "\(file):\(line)\(diagnostic.column.map { ":\($0)" } ?? ""):"
        }
        return "\(file):"
    }

    // MARK: Markdown

    public func markdown(_ record: RunRecord) -> String {
        let evidence = record.evidence
        var lines: [MarkdownLine] = []
        lines.append("# APEX verification report")
        lines.append("")
        lines.append("| Field | Value |")
        lines.append("| --- | --- |")
        lines.append("| APEX version | \(evidence.apexVersion) |")
        lines.append("| Project | \(evidence.projectName) |")
        lines.append("| Project root | `\(evidence.projectRoot)` |")
        lines.append("| Host | \(evidence.hostPlatform) \(evidence.hostArchitecture) |")
        lines.append("| Run | `\(evidence.runID)` |")
        lines.append("| Generated | \(ISO8601DateFormatter().string(from: evidence.generatedAt)) |")
        lines.append("| Overall status | **\(Self.label(for: evidence.overallStatus))** |")
        lines.append("")

        if let inventory = record.inventory {
            lines.append("## Project inventory")
            lines.append("")
            lines.append("| Item | Count |")
            lines.append("| --- | --- |")
            lines.append("| Detected kinds | \(inventory.detectedKinds.map(\.rawValue).joined(separator: ", ")) |")
            lines.append("| Components | \(inventory.components.isEmpty ? "none" : inventory.components.map(\.id).joined(separator: ", ")) |")
            lines.append("| Sources by language | \(inventory.sourceCountsByLanguage.keys.sorted().map { "\($0): \(inventory.sourceCountsByLanguage[$0] ?? 0)" }.joined(separator: ", ")) |")
            lines.append("| Production sources | \(inventory.productionSources.count) |")
            lines.append("| Test sources (files) | \(inventory.testSources.count) |")
            lines.append("| Unclassified sources | \(inventory.unclassifiedSources.count) |")
            lines.append("| Manifests | \(inventory.manifests.count) |")
            lines.append("| Inventory truncated | \(inventory.truncated) |")
            lines.append("")
            if !inventory.notes.isEmpty {
                lines.append("Source classification notes:")
                lines.append("")
                for note in inventory.notes { lines.append("- \(note)") }
                lines.append("")
            }
        }

        if let environment = record.environment {
            lines.append("## Environment capabilities")
            lines.append("")
            lines.append("| Capability | State | Detail |")
            lines.append("| --- | --- | --- |")
            for capability in environment.capabilities {
                lines.append("| \(capability.id) | `\(capability.state.rawValue)` | \(capability.detail ?? "—") |")
            }
            lines.append("")
        }

        lines.append("## Checks")
        lines.append("")
        lines.append("| Check | Component | Outcome | Summary |")
        lines.append("| --- | --- | --- | --- |")
        if evidence.checks.isEmpty {
            lines.append("| — | — | — | no checks recorded |")
        }
        for check in evidence.checks {
            lines.append("| `\(check.checkID)` | `\(check.componentID ?? "project root")` | **\(Self.label(for: check.outcome))** | \(check.summary) |")
        }
        lines.append("")

        for check in evidence.checks {
            lines.append("### `\(check.checkID)` — \(check.title)")
            lines.append("")
            lines.append("- Outcome: **\(Self.label(for: check.outcome))**")
            lines.append("- Component: `\(check.componentID ?? "project root")`")
            lines.append("- Summary: \(check.summary)")
            lines.append("- Duration: \(String(format: "%.2f", check.durationSeconds))s")
            if let toolchain = check.toolchain {
                lines.append("- Toolchain: \(toolchain.versionDescription ?? toolchain.tool)\(toolchain.targetTriple.map { " (\($0))" } ?? "")")
            }
            if let files = check.files {
                lines.append("- Files: \(files.discovered) discovered, \(files.attempted) attempted, \(files.passed) passed, \(files.failed) failed, \(files.skipped) skipped")
            }
            if let counts = check.testCounts {
                lines.append("- Tests executed: \(counts.executed.map(String.init) ?? "unknown")")
                lines.append("- Tests failed: \(counts.failed.map(String.init) ?? "unknown")")
                for framework in counts.frameworks {
                    lines.append("  - \(framework.framework): \(framework.executed.map(String.init) ?? "unknown") executed, \(framework.failed.map(String.init) ?? "unknown") failed (source: \(framework.source))")
                }
                if let files = counts.testFilesDiscovered {
                    lines.append("  - \(files) files classified as test sources, which is not a test count")
                }
            }
            for command in check.commands {
                lines.append("- Command: `\(command.executable) \(command.arguments.joined(separator: " "))` → exit \(command.exitCode.map(String.init) ?? "n/a")\(command.timedOut ? " (timed out)" : "")")
            }
            if !check.errorDiagnostics.isEmpty {
                lines.append("")
                lines.append("Errors:")
                lines.append("")
                for diagnostic in check.errorDiagnostics.prefix(50) {
                    let place = diagnostic.file.map { file in
                        "`\(file)\(diagnostic.line.map { ":\($0)" } ?? "")`: "
                    } ?? ""
                    lines.append("- \(place)\(diagnostic.message)")
                }
            }
            if !check.limitations.isEmpty {
                lines.append("")
                lines.append("Limitations:")
                lines.append("")
                for limitation in check.limitations { lines.append("- \(limitation)") }
            }
            if !check.artifacts.isEmpty {
                lines.append("")
                lines.append("Artifacts:")
                lines.append("")
                for artifact in check.artifacts {
                    lines.append("- \(artifact.kind): `\(artifact.path)`\(artifact.byteCount.map { " (\($0) bytes)" } ?? "")")
                }
            }
            lines.append("")
        }

        let recommendations = Recommendations.derive(from: record)
        if !recommendations.isEmpty {
            lines.append("## Recommendations")
            lines.append("")
            for recommendation in recommendations { lines.append("- \(recommendation)") }
            lines.append("")
        }

        lines.append("## What this report does not claim")
        lines.append("")
        lines.append("- APEX reports no overall engineering score. The status above is decided by the worst outcome recorded, not by a ratio of passing checks.")
        lines.append("- A check recorded as `SKIP`, `NOT RUN` or `UNSUPPORTED` establishes nothing about the project.")
        lines.append("- Syntax parsing is not compilation, and a successful build is not a successful test run.")
        lines.append("")
        return lines.joinedDocument()
    }

    // MARK: JSON

    public func json(_ record: RunRecord) throws -> String {
        try ApexJSON.string(record)
    }

    public func render(_ record: RunRecord, as format: ReportFormat) throws -> String {
        switch format {
        case .terminal: return terminal(record)
        case .markdown: return markdown(record)
        case .json: return try json(record)
        }
    }
}
