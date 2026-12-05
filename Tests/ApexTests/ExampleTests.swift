import Foundation
import Testing

/// Guards the documentation captures under `Examples/`.
///
/// `scripts/generate-examples.sh --check` is the real proof that they came out
/// of the binary, because it regenerates and diffs them. These tests are the
/// cheap half of that contract: they run without a toolchain and catch a
/// capture that was hand-edited, or normalized by an older rule set, by
/// looking for the volatile values normalization is there to remove.
@Suite("Documentation examples")
struct ExampleTests {
    static let directory = Repository.root.appendingPathComponent("Examples", isDirectory: true)

    /// Every file the generator writes, which is every entry of `GENERATED` in
    /// `scripts/generate-examples.sh`. `README.md` is prose and is not one.
    /// A capture missing from this list is a capture nothing here checks.
    static let generated = [
        "audit-baseline.txt", "audit-boundary.txt", "audit-sarif.json", "rules.txt",
        "doctor-linux.txt", "inspect-apex.txt", "inspect-mixed-repository.txt",
        "verify-apex.txt", "verify-kotlin-project.txt", "zero-test-detection.txt",
        "report-sample.md", "report-sample.json", "diff-coverage-loss.txt", "help.txt",
        "benchmarks.txt", "benchmark-metrics.txt",
    ]

    /// Each pattern is a value that differs between two identical runs. A match
    /// means the file is not reproducible, so it cannot be diffed in CI.
    static let volatilePatterns: [(name: String, pattern: String)] = [
        ("an ISO wall-clock timestamp", #"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}"#),
        ("an XCTest wall-clock timestamp", #"[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]+"#),
        ("a mktemp directory name", #"/tmp/tmp\.[A-Za-z0-9]{10}"#),
        ("a run identifier", #"run-[0-9]{8}T[0-9]{6}Z-[0-9A-Fa-f]{8}"#),
        ("a run UUID", #"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#),
        ("a per-run capture directory", #"logs/[0-9A-Fa-f]{8}(?![0-9A-Fa-f])"#),
        ("a per-run scratch directory", #"-[0-9A-F]{8}\b"#),
        ("a measured duration", #"[0-9]+\.[0-9]{2}s\b"#),
        ("a measured duration in seconds", #"after [0-9]+\.[0-9]+ seconds"#),
        ("a non-zero recorded duration", #""durationSeconds" : [0-9]+\.[0-9]"#),
        ("a captured-log byte size", #""(standardOutputBytes|standardErrorBytes|byteCount)" : [1-9]"#),
        ("a rendered byte size", #"\([1-9][0-9]* bytes\)"#),
        ("a git revision", #"\b[0-9a-f]{40}\b"#),
        ("a branch and abbreviated revision", #"git: +\S+ @ [0-9a-f]{7,}"#),
        ("SwiftPM build progress", #"(?m)^\[[0-9]+/[0-9]+\]"#),
    ]

    @Test("Every generated example is present", arguments: generated)
    func examplePresent(file: String) throws {
        let url = Self.directory.appendingPathComponent(file)
        #expect(FileManager.default.fileExists(atPath: url.path), "\(file) is missing; regenerate Examples/")
    }

    @Test("No example carries a value that changes between runs", arguments: generated)
    func noVolatileValues(file: String) throws {
        let text = try String(contentsOf: Self.directory.appendingPathComponent(file), encoding: .utf8)
        for (name, pattern) in Self.volatilePatterns {
            let regex = try NSRegularExpression(pattern: pattern)
            let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
            if let match, let range = Range(match.range, in: text) {
                Issue.record("\(file) still contains \(name): '\(text[range])'. Regenerate Examples/ so normalization is applied.")
            }
        }
    }

    /// The label the normalization has to carry, so a reader is never left to
    /// assume a placeholder was the real measured value.
    @Test("Each text capture says it was normalized and how to reproduce it")
    func normalizationIsLabelled() throws {
        for file in Self.generated where file.hasSuffix(".txt") {
            let text = try String(contentsOf: Self.directory.appendingPathComponent(file), encoding: .utf8)
            #expect(text.contains("Normalized for documentation"), "\(file) must say its volatile fields were replaced")
            #expect(text.contains("generate-examples.sh --check"), "\(file) must name the command that proves its origin")
            #expect(
                text.contains("exit codes") && text.contains("exactly as"),
                "\(file) must state what normalization left untouched"
            )
        }
    }

    /// Normalizing the run record must not break the format it documents.
    @Test("The sample run record is still valid JSON after normalization")
    func sampleRecordIsValidJSON() throws {
        let url = Self.directory.appendingPathComponent("report-sample.json")
        let object = try JSONSerialization.jsonObject(with: try Data(contentsOf: url))
        let record = try #require(object as? [String: Any])
        #expect(record["schemaVersion"] != nil)
        // The fields a reader, and the CI assertions, must still be able to read.
        let evidence = try #require(record["evidence"] as? [String: Any])
        let checks = try #require(evidence["checks"] as? [[String: Any]])
        #expect(checks.isEmpty == false)
        for check in checks {
            #expect(check["checkID"] as? String != nil)
            #expect(check["outcome"] as? String != nil)
        }
        #expect(evidence["apexVersion"] as? String != nil, "toolchain identity is never normalized away")
    }

    /// Normalization must not have swallowed the evidence the examples exist to
    /// show. These are the exact claims Examples/README.md makes about them.
    @Test("The claims the examples are kept for survive normalization")
    func semanticContentSurvives() throws {
        let zeroTests = try String(
            contentsOf: Self.directory.appendingPathComponent("zero-test-detection.txt"),
            encoding: .utf8
        )
        #expect(zeroTests.contains("Executed 0 tests"), "the raw swift test result must remain")
        #expect(zeroTests.contains("Test run with 0 tests passed"), "the Swift Testing result must remain")
        #expect(zeroTests.contains("Testing Library Version"), "toolchain identity is never normalized away")

        let doctor = try String(
            contentsOf: Self.directory.appendingPathComponent("doctor-linux.txt"),
            encoding: .utf8
        )
        #expect(doctor.contains("missing"), "capability states must remain")

        let diff = try String(
            contentsOf: Self.directory.appendingPathComponent("diff-coverage-loss.txt"),
            encoding: .utf8
        )
        #expect(diff.contains("REGRESSED"), "the verdict must remain")
    }
}
