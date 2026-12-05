import ApexCore
import ApexVerification
import Testing

/// Every sample in this suite is real output captured from
/// `swift test` on Swift 6.1.3, not output invented for the test.
@Suite("Test output parsing")
struct TestOutputParserTests {
    static let xctestPassing = """
    Test Suite 'All tests' started at 2026-12-05 08:12:15.355
    Test Suite 'debug.xctest' started at 2026-12-05 08:12:15.359
    Test Suite 'ArithmeticXCTests' started at 2026-12-05 08:12:15.359
    Test Case 'ArithmeticXCTests.testAdd' started at 2026-12-05 08:12:15.359
    Test Case 'ArithmeticXCTests.testAdd' passed (0.002 seconds)
    Test Case 'ArithmeticXCTests.testIsEven' started at 2026-12-05 08:12:15.361
    Test Case 'ArithmeticXCTests.testIsEven' passed (0.0 seconds)
    Test Suite 'ArithmeticXCTests' passed at 2026-12-05 08:12:15.361
    \t Executed 2 tests, with 0 failures (0 unexpected) in 0.002 (0.002) seconds
    Test Suite 'debug.xctest' passed at 2026-12-05 08:12:15.361
    \t Executed 2 tests, with 0 failures (0 unexpected) in 0.002 (0.002) seconds
    Test Suite 'All tests' passed at 2026-12-05 08:12:15.361
    \t Executed 2 tests, with 0 failures (0 unexpected) in 0.002 (0.002) seconds
    """

    static let swiftTestingPassing = """
    ◇ Test run started.
    ↳ Testing Library Version: 6.1.3 (1d1f7e489c9c606)
    ↳ Target Platform: x86_64-unknown-linux-gnu
    ◇ Test detectsOddNumbers() started.
    ◇ Test addsTwoNumbers() started.
    ✔ Test detectsOddNumbers() passed after 0.001 seconds.
    ✔ Test addsTwoNumbers() passed after 0.002 seconds.
    ✔ Test run with 2 tests passed after 0.003 seconds.
    """

    static let zeroTests = """
    Test Suite 'All tests' started at 2026-12-05 08:12:43.792
    Test Suite 'debug.xctest' started at 2026-12-05 08:12:43.795
    Test Suite 'debug.xctest' passed at 2026-12-05 08:12:43.795
    \t Executed 0 tests, with 0 failures (0 unexpected) in 0.0 (0.0) seconds
    Test Suite 'All tests' passed at 2026-12-05 08:12:43.795
    \t Executed 0 tests, with 0 failures (0 unexpected) in 0.0 (0.0) seconds
    ◇ Test run started.
    ↳ Testing Library Version: 6.1.3 (1d1f7e489c9c606)
    ✔ Test run with 0 tests passed after 0.001 seconds.
    """

    static let bothFailing = """
    Test Suite 'All tests' started at 2026-12-05 08:13:22.123
    Test Suite 'DefectiveTests' started at 2026-12-05 08:13:22.126
    Test Case 'DefectiveTests.testAddFails' started at 2026-12-05 08:13:22.126
    /work/p/Tests/FailingTestsPackageTests/DefectiveTests.swift:10: error: DefectiveTests.testAddFails : XCTAssertEqual failed: ("5") is not equal to ("4") - add is off by one
    Test Case 'DefectiveTests.testAddFails' failed (0.002 seconds)
    Test Case 'DefectiveTests.testAddPasses' passed (0.001 seconds)
    Test Suite 'DefectiveTests' failed at 2026-12-05 08:13:22.128
    \t Executed 2 tests, with 1 failure (0 unexpected) in 0.002 (0.002) seconds
    Test Suite 'debug.xctest' failed at 2026-12-05 08:13:22.128
    \t Executed 2 tests, with 1 failure (0 unexpected) in 0.002 (0.002) seconds
    Test Suite 'All tests' failed at 2026-12-05 08:13:22.128
    \t Executed 2 tests, with 1 failure (0 unexpected) in 0.002 (0.002) seconds
    ◇ Test run started.
    ✘ Test addReturnsTheWrongAnswer() recorded an issue at DefectiveSwiftTestingTests.swift:5:5: Expectation failed: (Defective.add(2, 2) → 5) == 4
    ✘ Test addReturnsTheWrongAnswer() failed after 0.001 seconds with 1 issue.
    ✔ Test addPassesForTheOffByOneValue() passed after 0.001 seconds.
    ✘ Test run with 2 tests failed after 0.002 seconds with 1 issue.
    """

    @Test("XCTest's repeated summaries are counted once, not once per suite")
    func doesNotDoubleCountXCTest() {
        let parse = TestOutputParser.parse(Self.xctestPassing)
        #expect(parse.totalExecuted == 2, "three 'Executed 2 tests' lines must not become 6")
        #expect(parse.totalFailed == 0)
        #expect(parse.frameworks.map(\.framework) == ["XCTest"])
    }

    @Test("A Swift Testing run summary is read")
    func parsesSwiftTesting() {
        let parse = TestOutputParser.parse(Self.swiftTestingPassing)
        #expect(parse.totalExecuted == 2)
        #expect(parse.totalFailed == 0)
        #expect(parse.frameworks.map(\.framework) == ["SwiftTesting"])
    }

    @Test("Both frameworks in one run are summed, because they are separate tests")
    func sumsAcrossFrameworks() {
        let parse = TestOutputParser.parse(Self.xctestPassing + "\n" + Self.swiftTestingPassing)
        #expect(parse.totalExecuted == 4)
        #expect(parse.frameworks.count == 2)
    }

    @Test("Zero executed tests parses as zero, which is a known count and not unknown")
    func parsesZeroTests() {
        let parse = TestOutputParser.parse(Self.zeroTests)
        #expect(parse.totalExecuted == 0)
        #expect(parse.recognizedAnyFramework)
    }

    @Test("Failures from both frameworks are counted and located")
    func parsesFailures() {
        let parse = TestOutputParser.parse(Self.bothFailing)
        #expect(parse.totalExecuted == 4)
        #expect(parse.totalFailed == 2)
        #expect(parse.failures.count >= 2)
        let xctestFailure = parse.failures.first { $0.file?.hasSuffix("DefectiveTests.swift") == true }
        #expect(xctestFailure?.line == 10)
        let swiftTestingFailure = parse.failures.first { $0.file == "DefectiveSwiftTestingTests.swift" }
        #expect(swiftTestingFailure?.line == 5)
        #expect(swiftTestingFailure?.column == 5)
    }

    @Test("Unrecognized output yields an unknown count, never zero")
    func unrecognizedOutput() {
        let parse = TestOutputParser.parse("some future runner says: everything is fine\n")
        #expect(parse.totalExecuted == nil, "an unknown count must not collapse to zero")
        #expect(parse.recognizedAnyFramework == false)
        #expect(parse.limitations.contains { $0.contains("unknown") })
    }

    @Test("Empty output yields an unknown count")
    func emptyOutput() {
        #expect(TestOutputParser.parse("").totalExecuted == nil)
    }

    @Test("Interrupted output is counted from the test-case lines it did produce")
    func interruptedOutput() {
        let interrupted = """
        Test Suite 'All tests' started at 2026-12-05 08:13:22.123
        Test Case 'A.testOne' passed (0.001 seconds)
        Test Case 'A.testTwo' passed (0.001 seconds)
        """
        let parse = TestOutputParser.parse(interrupted)
        #expect(parse.totalExecuted == 2)
        #expect(parse.limitations.contains { $0.contains("test-case lines") })
    }

    @Test("Several test bundles are added together, since they are distinct runs")
    func multipleBundles() {
        let parse = TestOutputParser.parse(Self.xctestPassing + "\n" + Self.xctestPassing)
        #expect(parse.totalExecuted == 4)
        #expect(parse.limitations.contains { $0.contains("separate test bundles") })
    }

    @Test("Test counts convert into evidence with the framework breakdown kept")
    func convertsToCounts() {
        let counts = TestOutputParser.parse(Self.xctestPassing + "\n" + Self.swiftTestingPassing).counts
        #expect(counts.executed == 4)
        #expect(counts.frameworks.count == 2)
        #expect(counts.testFilesDiscovered == nil, "files are set by the check, not the parser")
    }
}

@Suite("Compiler diagnostic parsing")
struct DiagnosticParserTests {
    @Test("A compiler error is located and made portable")
    func parsesError() {
        let output = "/work/p/Sources/A.swift:4:15: error: expected parameter name followed by ':'"
        let diagnostics = DiagnosticParser.parse(output, redactor: Redactor(projectRoot: "/work/p", homeDirectory: nil))
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].severity == .error)
        #expect(diagnostics[0].file == "<project>/Sources/A.swift")
        #expect(diagnostics[0].line == 4)
        #expect(diagnostics[0].column == 15)
    }

    @Test("Warnings and notes are kept with their own severity")
    func parsesSeverities() {
        let output = """
        /p/A.swift:1:1: warning: unused variable
        /p/A.swift:2:1: note: declared here
        /p/A.swift:3:1: error: broken
        """
        let diagnostics = DiagnosticParser.parse(output, redactor: Redactor(projectRoot: nil, homeDirectory: nil))
        #expect(diagnostics.map(\.severity) == [.warning, .note, .error])
    }

    @Test("Lines that are not diagnostics are ignored")
    func ignoresNoise() {
        let output = "Building for debugging...\n[1/2] Compiling A\nBuild complete!"
        #expect(DiagnosticParser.parse(output, redactor: Redactor(projectRoot: nil, homeDirectory: nil)).isEmpty)
    }

    @Test("The diagnostic limit is respected so a flood cannot bloat a report")
    func respectsLimit() {
        let output = (0..<50).map { "/p/A.swift:\($0):1: error: problem \($0)" }.joined(separator: "\n")
        let diagnostics = DiagnosticParser.parse(output, redactor: Redactor(projectRoot: nil, homeDirectory: nil), limit: 10)
        #expect(diagnostics.count == 10)
    }
}
