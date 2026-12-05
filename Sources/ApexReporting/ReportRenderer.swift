import ApexCore
import ApexDiscovery
import ApexVerification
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
/// Nothing here is invented: every line is traceable to a check's outcome.
public enum Recommendations {
    public static func derive(from record: RunRecord) -> [String] {
        var lines: [String] = []
        for check in record.evidence.checks {
            switch (check.checkID, check.outcome) {
            case (SwiftPMChecks.testCheckID, .notExecuted):
                lines.append("Run 'apex verify --checks swiftpm.test --allow-test' to execute the suite; no test evidence exists yet.")
            case (SwiftPMChecks.buildCheckID, .notExecuted):
                lines.append("Run 'apex verify --checks swiftpm.build --allow-build' to find out whether the package compiles.")
            case (SwiftPMChecks.manifestCheckID, .notExecuted):
                lines.append("Run 'apex verify --checks swiftpm.manifest --allow-manifest' to read the package's declared targets.")
            case (SwiftPMChecks.testCheckID, .inconclusive):
                lines.append("The test run produced no usable verdict. Read the diagnostics above before treating this suite as green.")
            case (SwiftSyntaxCheck.checkID, .failed):
                lines.append("Fix the parse errors listed above; no later check can be trusted while sources do not parse.")
            case (SwiftPMChecks.buildCheckID, .failed):
                lines.append("Fix the compiler errors listed above, or confirm the failing targets are not meant to build on this platform.")
            case (SwiftPMChecks.testCheckID, .failed):
                lines.append("Fix the failing tests listed above.")
            case (AppleSDKCheck.checkID, .unsupported):
                lines.append("Apple-platform targets are unverified here. Re-run APEX on macOS with Xcode to cover them.")
            default:
                continue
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

    private func colored(_ text: String, _ code: String) -> String {
        style.color ? "\u{001B}[\(code)m\(text)\u{001B}[0m" : text
    }

    private func styled(_ outcome: CheckOutcome) -> String {
        let text = Self.label(for: outcome)
        switch outcome {
        case .passed: return colored(text, "32")
        case .failed, .infrastructureError: return colored(text, "31")
        case .inconclusive: return colored(text, "33")
        case .skipped, .unsupported, .notExecuted: return colored(text, "90")
        }
    }

    // MARK: Terminal

    public func terminal(_ record: RunRecord) -> String {
        var lines: [String] = []
        let evidence = record.evidence
        lines.append(colored("APEX \(evidence.apexVersion) — verification report", "1"))
        lines.append("Project:  \(evidence.projectName) (\(evidence.projectRoot))")
        lines.append("Host:     \(evidence.hostPlatform) \(evidence.hostArchitecture)")
        lines.append("Run:      \(evidence.runID) at \(ISO8601DateFormatter().string(from: evidence.generatedAt))")
        if let revision = evidence.checks.compactMap(\.sourceRevision).first {
            lines.append("Revision: \(revision)")
        }
        lines.append("Status:   \(statusText(evidence.overallStatus))")
        lines.append("")

        if let inventory = record.inventory {
            lines.append(colored("Project inventory", "1"))
            lines.append("  kinds:              \(inventory.detectedKinds.map(\.rawValue).joined(separator: ", "))")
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
            lines.append("  \(styled(check.outcome))  \(check.checkID) — \(check.title)")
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
        return lines.joined(separator: "\n")
    }

    private func statusText(_ status: OverallStatus) -> String {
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
        var lines: [String] = []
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
        lines.append("| Check | Outcome | Summary |")
        lines.append("| --- | --- | --- |")
        if evidence.checks.isEmpty {
            lines.append("| — | — | no checks recorded |")
        }
        for check in evidence.checks {
            lines.append("| `\(check.checkID)` | **\(Self.label(for: check.outcome))** | \(check.summary) |")
        }
        lines.append("")

        for check in evidence.checks {
            lines.append("### `\(check.checkID)` — \(check.title)")
            lines.append("")
            lines.append("- Outcome: **\(Self.label(for: check.outcome))**")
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
        return lines.joined(separator: "\n")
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
