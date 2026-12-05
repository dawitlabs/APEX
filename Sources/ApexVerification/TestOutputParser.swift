import ApexCore
import Foundation

/// What the parser could establish from a test runner's output.
public struct TestRunParse: Sendable, Equatable {
    public var frameworks: [FrameworkTestCounts]
    public var failures: [Diagnostic]
    public var limitations: [String]

    /// Total executed cases across frameworks. `nil` means no framework summary
    /// was recognized, so the count is unknown rather than zero.
    public var totalExecuted: Int? {
        let known = frameworks.compactMap(\.executed)
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    public var totalFailed: Int? {
        let known = frameworks.compactMap(\.failed)
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    public var recognizedAnyFramework: Bool { !frameworks.isEmpty }

    public var counts: TestCounts {
        TestCounts(executed: totalExecuted, failed: totalFailed, frameworks: frameworks)
    }
}

/// Parses `swift test` output for the XCTest and Swift Testing versions that
/// ship with the installed toolchain.
///
/// Two traps this parser is built around, both observed in real Swift 6.1.3 output:
///
/// 1. XCTest prints `Executed N tests` once per suite, once per bundle and once
///    for `All tests`. Summing every occurrence multiplies the real count, so
///    only the `All tests` summary is counted.
/// 2. A single `swift test` run reports XCTest and Swift Testing separately. Both
///    must be counted, and either may legitimately report zero while the other
///    has tests.
public enum TestOutputParser {
    public static let parserVersion = 1

    private static let xctestAllTestsMarker = "Test Suite 'All tests'"
    private static let swiftTestingRunMarker = "Test run with "

    public static func parse(_ output: String) -> TestRunParse {
        var frameworks: [FrameworkTestCounts] = []
        var failures: [Diagnostic] = []
        var limitations: [String] = []

        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        // XCTest: count only the summary that follows an `All tests` verdict line.
        var xctestExecuted: Int?
        var xctestFailed: Int?
        var xctestSummaryCount = 0
        var awaitingAllTestsSummary = false
        var caseLinesPassed = 0
        var caseLinesFailed = 0

        for line in lines {
            if line.contains(xctestAllTestsMarker),
               line.contains(" passed at ") || line.contains(" failed at ") {
                awaitingAllTestsSummary = true
                continue
            }
            if awaitingAllTestsSummary, let executed = integer(in: line, after: "Executed ") {
                xctestExecuted = (xctestExecuted ?? 0) + executed
                xctestFailed = (xctestFailed ?? 0) + (integer(in: line, after: "with ") ?? 0)
                xctestSummaryCount += 1
                awaitingAllTestsSummary = false
                continue
            }
            if line.hasPrefix("Test Case '") {
                if line.contains("' passed (") { caseLinesPassed += 1 }
                if line.contains("' failed (") { caseLinesFailed += 1 }
            }
            if let diagnostic = parseXCTestFailure(line) {
                failures.append(diagnostic)
            }
        }

        if xctestExecuted == nil, caseLinesPassed + caseLinesFailed > 0 {
            xctestExecuted = caseLinesPassed + caseLinesFailed
            xctestFailed = caseLinesFailed
            limitations.append("XCTest printed no 'All tests' summary; counts were derived from individual test-case lines.")
        }
        if let executed = xctestExecuted {
            frameworks.append(FrameworkTestCounts(
                framework: "XCTest",
                executed: executed,
                failed: xctestFailed,
                source: xctestSummaryCount > 0 ? "all-tests summary" : "test-case lines"
            ))
            if xctestSummaryCount > 1 {
                limitations.append("XCTest reported \(xctestSummaryCount) separate test bundles; their counts were added together.")
            }
        }

        // Swift Testing: one run summary per invocation, plus one line per failed test.
        var swiftTestingExecuted: Int?
        var swiftTestingIssues = 0
        var swiftTestingFailedTests = 0
        var swiftTestingRunSummaries = 0

        for line in lines {
            if let executed = integer(in: line, after: swiftTestingRunMarker) {
                swiftTestingExecuted = (swiftTestingExecuted ?? 0) + executed
                swiftTestingRunSummaries += 1
                if line.contains(" failed after ") {
                    swiftTestingIssues += integer(in: line, after: "seconds with ") ?? 0
                }
                continue
            }
            if line.contains("Test "), line.contains(" failed after "), !line.contains("Test run with ") {
                swiftTestingFailedTests += 1
                continue
            }
            if let diagnostic = parseSwiftTestingIssue(line) {
                failures.append(diagnostic)
            }
        }

        if let executed = swiftTestingExecuted {
            frameworks.append(FrameworkTestCounts(
                framework: "SwiftTesting",
                executed: executed,
                failed: swiftTestingFailedTests,
                source: "test-run summary"
            ))
            if swiftTestingIssues > swiftTestingFailedTests {
                limitations.append("Swift Testing recorded \(swiftTestingIssues) issues across \(swiftTestingFailedTests) failed tests; issues are not test cases.")
            }
            if swiftTestingRunSummaries > 1 {
                limitations.append("Swift Testing reported \(swiftTestingRunSummaries) separate runs; their counts were added together.")
            }
        }

        if frameworks.isEmpty {
            limitations.append("No XCTest or Swift Testing summary was recognized in the output, so the executed test count is unknown.")
        }

        return TestRunParse(
            frameworks: frameworks.sorted { $0.framework < $1.framework },
            failures: failures,
            limitations: limitations
        )
    }

    /// `/path/File.swift:10: error: Suite.test : XCTAssertEqual failed: ...`
    static func parseXCTestFailure(_ line: String) -> Diagnostic? {
        guard line.contains(": error: ") else { return nil }
        guard let errorRange = line.range(of: ": error: ") else { return nil }
        let locationPart = String(line[line.startIndex..<errorRange.lowerBound])
        let message = String(line[errorRange.upperBound...])
        let components = locationPart.split(separator: ":")
        guard components.count >= 2, let lineNumber = Int(components[components.count - 1]) else {
            return Diagnostic(severity: .error, message: message)
        }
        let file = components.dropLast().joined(separator: ":")
        return Diagnostic(severity: .error, file: file, line: lineNumber, message: message)
    }

    /// `✘ Test name() recorded an issue at File.swift:5:5: Expectation failed: ...`
    static func parseSwiftTestingIssue(_ line: String) -> Diagnostic? {
        guard let marker = line.range(of: " recorded an issue at ") else { return nil }
        let remainder = String(line[marker.upperBound...])
        guard let separator = remainder.range(of: ": ") else {
            return Diagnostic(severity: .error, message: remainder)
        }
        let location = String(remainder[remainder.startIndex..<separator.lowerBound])
        let message = String(remainder[separator.upperBound...])
        let parts = location.split(separator: ":")
        guard parts.count >= 2 else {
            return Diagnostic(severity: .error, message: message)
        }
        return Diagnostic(
            severity: .error,
            file: String(parts[0]),
            line: parts.count > 1 ? Int(parts[1]) : nil,
            column: parts.count > 2 ? Int(parts[2]) : nil,
            message: message
        )
    }

    /// First run of digits following `marker`, or nil when the marker is absent.
    static func integer(in line: String, after marker: String) -> Int? {
        guard let range = line.range(of: marker) else { return nil }
        var digits = ""
        for character in line[range.upperBound...] {
            if character.isNumber {
                digits.append(character)
            } else if digits.isEmpty {
                if character == " " { continue }
                return nil
            } else {
                break
            }
        }
        return digits.isEmpty ? nil : Int(digits)
    }
}
