import ApexCore
import ApexVerification
import Foundation
import Testing

/// Counting integrity. Every test here corresponds to a way a build system can
/// make a reader believe tests ran when they did not.
@Suite("Structured test evidence")
struct JUnitReportTests {
    private func directory(_ files: [String], into temporary: TemporaryDirectory) throws -> URL {
        let results = try temporary.makeDirectory("test-results")
        for file in files {
            let source = Repository.fixtures.appendingPathComponent("JUnitReports/\(file)")
            try FileManager.default.copyItem(at: source, to: results.appendingPathComponent(file))
        }
        return results
    }

    private func collect(
        _ files: [String],
        in temporary: TemporaryDirectory,
        runStartedAt: Date = Date(timeIntervalSince1970: 0)
    ) throws -> JUnitCollection {
        let results = try directory(files, into: temporary)
        return JUnitResults.collect(
            directories: [results],
            runStartedAt: runStartedAt,
            redactor: Redactor(projectRoot: temporary.url.path, homeDirectory: nil)
        )
    }

    @Test("Three executed cases are counted once each")
    func countsExecutedCases() throws {
        let temporary = try TemporaryDirectory()
        let collection = try collect(["valid-suite.xml"], in: temporary)
        #expect(collection.suites.count == 1)
        #expect(collection.executed == 3)
        #expect(collection.failed == 0)
        #expect(collection.skipped == 0)
    }

    @Test("A failure and an error both count as failed")
    func countsFailuresAndErrors() throws {
        let temporary = try TemporaryDirectory()
        let collection = try collect(["failing-suite.xml"], in: temporary)
        #expect(collection.executed == 4)
        #expect(collection.failed == 2, "one <failure> and one <error>")
        #expect(collection.failureDiagnostics.isEmpty == false)
    }

    @Test("A suite that declares zero tests is zero, and is not a pass")
    func zeroTests() throws {
        let temporary = try TemporaryDirectory()
        let collection = try collect(["zero-tests-suite.xml"], in: temporary)
        #expect(collection.executed == 0)
        #expect(collection.isEmpty == false, "the report was read; it reported nothing")
    }

    @Test("Skipped cases are not executed cases")
    func skippedIsNotExecuted() throws {
        let temporary = try TemporaryDirectory()
        let collection = try collect(["all-skipped-suite.xml"], in: temporary)
        #expect(collection.executed == 0, "three declared, three skipped, none executed")
        #expect(collection.skipped == 3)
        #expect(collection.limitations.contains { $0.contains("skipped") })
    }

    @Test("The same suite in a per-suite file and an aggregate roll-up is counted once")
    func noDoubleCounting() throws {
        let temporary = try TemporaryDirectory()
        let collection = try collect(["valid-suite.xml", "duplicate-aggregate.xml"], in: temporary)
        #expect(collection.executed == 3, "not 6")
        #expect(collection.duplicateSuites.isEmpty == false)
        #expect(collection.limitations.contains { $0.contains("appeared in both") })
    }

    @Test("A malformed report is rejected and named, not partially counted")
    func rejectsMalformed() throws {
        let temporary = try TemporaryDirectory()
        let collection = try collect(["valid-suite.xml", "malformed.xml"], in: temporary)
        #expect(collection.executed == 3, "only the readable report contributed")
        #expect(collection.rejectedFiles.count == 1)
        #expect(collection.rejectedFiles.first?.path.contains("malformed.xml") == true)
        #expect(collection.limitations.contains { $0.contains("malformed.xml was refused") })
    }

    @Test("A report that is not a test report is rejected")
    func rejectsOtherXML() throws {
        let temporary = try TemporaryDirectory()
        let collection = try collect(["not-a-test-report.xml"], in: temporary)
        #expect(collection.suites.isEmpty)
        #expect(collection.rejectedFiles.count == 1)
    }

    @Test("An external entity in a report is refused and the file is rejected")
    func rejectsExternalEntity() throws {
        let temporary = try TemporaryDirectory()
        let collection = try collect(["external-entity.xml"], in: temporary)
        #expect(collection.suites.isEmpty)
        #expect(collection.rejectedFiles.count == 1)
        #expect(collection.rejectedFiles.first?.reason.isEmpty == false)
    }

    /// The acceptance criterion: a report left behind by yesterday's build must
    /// not be counted as today's evidence.
    @Test("A report older than the run is stale, and contributes nothing")
    func rejectsStaleReports() throws {
        let temporary = try TemporaryDirectory()
        let results = try directory(["valid-suite.xml"], into: temporary)
        let report = results.appendingPathComponent("valid-suite.xml")
        let runStartedAt = Date()
        try setModificationDate(runStartedAt.addingTimeInterval(-3600), of: report)

        let collection = JUnitResults.collect(
            directories: [results],
            runStartedAt: runStartedAt,
            redactor: Redactor(projectRoot: temporary.url.path, homeDirectory: nil)
        )
        #expect(collection.suites.isEmpty)
        #expect(collection.executed == nil, "no fresh report means unknown, not zero")
        #expect(collection.staleFiles.count == 1)
        #expect(collection.limitations.contains { $0.contains("older than the start of this run") })
    }

    @Test("A report written during the run is fresh")
    func acceptsFreshReports() throws {
        let temporary = try TemporaryDirectory()
        let results = try directory(["valid-suite.xml"], into: temporary)
        let report = results.appendingPathComponent("valid-suite.xml")
        let runStartedAt = Date().addingTimeInterval(-60)
        try setModificationDate(runStartedAt.addingTimeInterval(30), of: report)

        let collection = JUnitResults.collect(
            directories: [results],
            runStartedAt: runStartedAt,
            redactor: Redactor(projectRoot: temporary.url.path, homeDirectory: nil)
        )
        #expect(collection.executed == 3)
        #expect(collection.staleFiles.isEmpty)
    }

    @Test("A directory that does not exist is recorded, not treated as an empty pass")
    func missingDirectory() throws {
        let temporary = try TemporaryDirectory()
        let collection = JUnitResults.collect(
            directories: [temporary.url.appendingPathComponent("nowhere")],
            runStartedAt: Date(timeIntervalSince1970: 0),
            redactor: Redactor(projectRoot: temporary.url.path, homeDirectory: nil)
        )
        #expect(collection.suites.isEmpty)
        #expect(collection.executed == nil)
        #expect(collection.missingDirectories.count == 1)
        #expect(collection.limitations.contains { $0.contains("No results directory") })
    }

    @Test("A failure message is made portable and truncated before it is persisted")
    func redactsAndTruncatesFailureMessages() throws {
        let temporary = try TemporaryDirectory()
        let results = try temporary.makeDirectory("test-results")
        let longDetail = String(repeating: "detail ", count: 400)
        let report = """
        <?xml version="1.0" encoding="UTF-8"?>
        <testsuite name="com.example.Leaky" tests="1" failures="1" errors="0" skipped="0">
          <testcase name="leaks" classname="com.example.Leaky" time="0.01">
            <failure message="failed at \(temporary.url.path)/src/test/kotlin/LeakyTest.kt: \(longDetail)"/>
          </testcase>
        </testsuite>
        """
        try report.write(to: results.appendingPathComponent("leaky.xml"), atomically: true, encoding: .utf8)

        let collection = JUnitResults.collect(
            directories: [results],
            runStartedAt: Date(timeIntervalSince1970: 0),
            redactor: Redactor(projectRoot: temporary.url.path, homeDirectory: nil)
        )
        let diagnostic = try #require(collection.failureDiagnostics.first)
        #expect(diagnostic.message.contains(temporary.url.path) == false, "the absolute path must not be persisted")
        #expect(diagnostic.message.contains("<project>"))
        #expect(diagnostic.message.count <= 700, "a failure message is truncated before it is persisted")
    }

    @Test("Counts are reported as a framework entry naming where they came from")
    func countsNameTheirSource() throws {
        let temporary = try TemporaryDirectory()
        let collection = try collect(["valid-suite.xml"], in: temporary)
        let counts = collection.counts
        #expect(counts.frameworks.contains { $0.framework == "JUnitXML" })
        #expect(counts.executed == 3)
        #expect(counts.frameworks.first?.source.contains("1 suite in 1 JUnit XML file") == true)
    }
}
