import ApexCore
import ApexDesign
import ApexSentinel
import Foundation
import Testing

@Suite("Screenshot evidence records")
struct DesignScreenshotEvidenceTests {
    @Test("A capture says how it was made, and no mechanism claims APEX rendered it")
    func mechanismsAreHonest() {
        #expect(CaptureMechanism.allCases.count == 4)
        #expect(!CaptureMechanism.synthetic.isRenderedInterface)
        for mechanism in CaptureMechanism.allCases where mechanism != .synthetic {
            #expect(mechanism.isRenderedInterface, Comment(rawValue: mechanism.rawValue))
        }
    }

    @Test("Two captures sharing one id are reported")
    func duplicateCaptureID() throws {
        let problems = DesignFixtures.evidence([
            DesignFixtures.capture(id: "same"),
            DesignFixtures.capture(id: "same", screen: "settings"),
        ]).validate()
        #expect(problems.count == 1)
        #expect(try #require(problems.first).message.contains("share this id"))
    }

    @Test("A valid record reports no problem, and the fixture's own records are valid")
    func validRecords() throws {
        #expect(DesignFixtures.evidence([DesignFixtures.capture()]).validate().isEmpty)
        let root = Repository.fixtures.appendingPathComponent("DesignSystemProject", isDirectory: true)
        for path in ["evidence/baseline.json", "evidence/candidate.json"] {
            let evidence = try ScreenshotEvidence.load(
                url: root.appendingPathComponent(path),
                relativePath: path
            )
            #expect(evidence.validate().isEmpty, Comment(rawValue: path))
            #expect(evidence.captures.count == 3)
            #expect(evidence.captures.allSatisfy { $0.mechanism == .synthetic })
            #expect(evidence.source == path)
        }
    }

    @Test("A digest that is not 64 hexadecimal characters is reported")
    func malformedDigest() throws {
        for digest in ["abc", String(repeating: "z", count: 64), String(repeating: "a", count: 63)] {
            let problems = DesignFixtures.evidence([DesignFixtures.capture(digest: digest)]).validate()
            #expect(problems.count == 1, Comment(rawValue: digest.prefix(8).description))
            #expect(try #require(problems.first).message.contains("SHA-256"))
        }
        #expect(DesignFixtures.evidence([DesignFixtures.capture(digest: nil)]).validate().isEmpty)
    }

    @Test("A viewport, density or text scale that cannot be true is reported")
    func implausibleEnvironment() {
        #expect(!DesignFixtures.evidence([DesignFixtures.capture(
            environment: DesignFixtures.environment(width: 0)
        )]).validate().isEmpty)
        #expect(!DesignFixtures.evidence([DesignFixtures.capture(
            environment: DesignFixtures.environment(density: 0)
        )]).validate().isEmpty)
        #expect(!DesignFixtures.evidence([DesignFixtures.capture(
            environment: DesignFixtures.environment(textScale: -1)
        )]).validate().isEmpty)
    }

    @Test("A capture with no build revision is reported: it cannot be traced to a build")
    func buildRevisionRequired() throws {
        var capture = DesignFixtures.capture()
        capture.buildRevision = "  "
        let problems = DesignFixtures.evidence([capture]).validate()
        #expect(try #require(problems.first).message.contains("build revision"))
    }

    @Test("A mask outside the declared viewport is reported, so a mask cannot hide the whole screen by accident")
    func maskBounds() throws {
        let capture = DesignFixtures.capture(masks: [
            MaskedRegion(reason: "clock", x: 300, y: 0, width: 200, height: 40),
        ])
        let problems = DesignFixtures.evidence([capture]).validate()
        #expect(try #require(problems.first).message.contains("outside"))

        let inside = DesignFixtures.capture(masks: [
            MaskedRegion(reason: "clock", x: 0, y: 0, width: 393, height: 40),
        ])
        #expect(DesignFixtures.evidence([inside]).validate().isEmpty)
    }

    @Test("An image path leaving the project root is reported")
    func pathSafety() throws {
        var capture = DesignFixtures.capture()
        capture.imagePath = "../../../etc/passwd"
        let problems = DesignFixtures.evidence([capture]).validate()
        #expect(try #require(problems.first).message.contains("leaves the project root"))

        #expect(throws: (any Error).self) { try DesignPath.requireInsideProject("/etc/passwd") }
        #expect(throws: (any Error).self) { try DesignPath.requireInsideProject("a/../../b") }
    }

    @Test("A schema version this build does not know stops validation rather than being read as version 1")
    func schemaVersion() throws {
        var evidence = DesignFixtures.evidence([DesignFixtures.capture(digest: "nonsense")])
        evidence.schemaVersion = 99
        let problems = evidence.validate()
        #expect(problems.count == 1)
        #expect(try #require(problems.first).message.contains("99"))
    }

    @Test("A record over the read limit is refused rather than loaded")
    func oversizedRecord() throws {
        let directory = try TemporaryDirectory()
        let encoder = JSONEncoder()
        let data = try encoder.encode(DesignFixtures.evidence([DesignFixtures.capture()]))
        let url = try directory.write(String(decoding: data, as: UTF8.self), to: "evidence.json")
        #expect(throws: (any Error).self) {
            _ = try ScreenshotEvidence.load(url: url, relativePath: "evidence.json", maximumBytes: 16)
        }
        #expect(throws: Never.self) {
            _ = try ScreenshotEvidence.load(url: url, relativePath: "evidence.json")
        }
    }

    @Test("A record that round-trips through JSON is the same record")
    func roundTrip() throws {
        let evidence = DesignFixtures.evidence([DesignFixtures.capture(masks: [
            MaskedRegion(reason: "clock", x: 0, y: 0, width: 100, height: 40),
        ])])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(evidence)
        let decoded = try JSONDecoder().decode(ScreenshotEvidence.self, from: data)
        #expect(decoded.captures == evidence.captures)
        #expect(try encoder.encode(decoded) == data)
    }
}

@Suite("Visual comparison")
struct DesignVisualComparisonTests {
    private func compare(
        baseline: [ScreenshotCapture],
        candidate: [ScreenshotCapture],
        pixel: Bool = false
    ) -> VisualComparisonReport {
        VisualComparer.compare(
            baseline: DesignFixtures.evidence(baseline, producer: "baseline"),
            candidate: DesignFixtures.evidence(candidate, producer: "candidate"),
            requirePixelComparison: pixel
        )
    }

    @Test("Two captures with the same digest are byte-identical, which is not a pass")
    func identicalDigests() throws {
        let report = compare(
            baseline: [DesignFixtures.capture()],
            candidate: [DesignFixtures.capture()]
        )
        #expect(report.comparisons.map(\.outcome) == [.identical])
        #expect(report.differing.isEmpty)
        #expect(report.exitCode == .success)
        let comparison = try #require(report.comparisons.first)
        #expect(comparison.summary.contains("identical"))
        #expect(comparison.limitations.contains { $0.contains("not evidence of good design") })
    }

    @Test("A changed digest is reported as a difference, explicitly not as a regression")
    func differingDigests() throws {
        let report = compare(
            baseline: [DesignFixtures.capture(digest: String(repeating: "a", count: 64))],
            candidate: [DesignFixtures.capture(digest: String(repeating: "b", count: 64))]
        )
        #expect(report.comparisons.map(\.outcome) == [.differs])
        #expect(report.differing.count == 1)
        // A difference does not fail the command: deciding is the reviewer's job.
        #expect(report.exitCode == .success)
        #expect(try #require(report.comparisons.first).summary.contains("APEX does not make it"))
    }

    @Test("A digest differing only in case is the same digest")
    func digestCaseInsensitive() {
        let report = compare(
            baseline: [DesignFixtures.capture(digest: String(repeating: "a", count: 64))],
            candidate: [DesignFixtures.capture(digest: String(repeating: "A", count: 64))]
        )
        #expect(report.comparisons.map(\.outcome) == [.identical])
    }

    @Test("A capture with no digest establishes nothing, and the record says so")
    func missingDigest() throws {
        let report = compare(
            baseline: [DesignFixtures.capture(digest: nil)],
            candidate: [DesignFixtures.capture()]
        )
        #expect(report.comparisons.map(\.outcome) == [.notComparedNoDigest])
        #expect(report.uncompared.count == 1)
        #expect(try #require(report.comparisons.first).limitations.contains { $0.contains("not a pass") })
        #expect(VisualComparisonOutcome.notComparedNoDigest.establishesEquality == false)
    }

    @Test("Each way two captures can be incompatible is detected, and every declared reason is reachable")
    func incompatibilities() throws {
        let baseline = DesignFixtures.capture()
        var componentCapture = DesignFixtures.capture()
        componentCapture.component = "card"
        let cases: [(ScreenshotCapture, IncompatibilityReason)] = [
            (DesignFixtures.capture(screen: "settings"), .differentScreen),
            (componentCapture, .differentComponent),
            (DesignFixtures.capture(state: "empty"), .differentState),
            (DesignFixtures.capture(environment: DesignFixtures.environment(platform: .android)), .differentPlatform),
            (DesignFixtures.capture(environment: DesignFixtures.environment(width: 430)), .differentViewport),
            (DesignFixtures.capture(environment: DesignFixtures.environment(density: 2)), .differentPixelDensity),
            (DesignFixtures.capture(environment: DesignFixtures.environment(appearance: .dark)), .differentAppearance),
            (DesignFixtures.capture(environment: DesignFixtures.environment(textScale: 1.5)), .differentTextScale),
            (DesignFixtures.capture(environment: DesignFixtures.environment(locale: "de-DE")), .differentLocale),
            (
                DesignFixtures.capture(environment: DesignFixtures.environment(direction: .rightToLeft)),
                .differentLayoutDirection
            ),
            (
                DesignFixtures.capture(masks: [MaskedRegion(reason: "clock", x: 0, y: 0, width: 10, height: 10)]),
                .differentMasks
            ),
            (DesignFixtures.capture(mechanism: .xcuiScreenshot), .syntheticAndRendered),
        ]
        var seen: Set<IncompatibilityReason> = []
        for (candidate, expected) in cases {
            let reasons = VisualComparer.incompatibilities(baseline, candidate)
            #expect(reasons.contains(expected), Comment(rawValue: expected.rawValue))
            #expect(!expected.explanation.isEmpty)
            seen.insert(expected)
        }
        #expect(seen == Set(IncompatibilityReason.allCases))
        #expect(VisualComparer.incompatibilities(baseline, baseline).isEmpty)
    }

    @Test("An incompatible pair fails the comparison and is never called a difference")
    func incompatiblePairIsNotADifference() throws {
        let report = compare(
            baseline: [DesignFixtures.capture(digest: String(repeating: "a", count: 64))],
            candidate: [DesignFixtures.capture(
                environment: DesignFixtures.environment(width: 430),
                digest: String(repeating: "b", count: 64)
            )]
        )
        let comparison = try #require(report.comparisons.first)
        #expect(comparison.outcome == .incompatible)
        #expect(comparison.reasons == [.differentViewport])
        #expect(report.differing.isEmpty)
        #expect(report.exitCode == .verificationFailed)
        #expect(comparison.limitations.contains { $0.contains("No image comparison was attempted") })
    }

    @Test("A capture only one side has is listed, not silently dropped")
    func unmatchedCaptures() {
        let report = compare(
            baseline: [DesignFixtures.capture(id: "a"), DesignFixtures.capture(id: "gone")],
            candidate: [DesignFixtures.capture(id: "a"), DesignFixtures.capture(id: "new")]
        )
        #expect(report.missingFromCandidate == ["gone"])
        #expect(report.addedInCandidate == ["new"])
        #expect(report.comparisons.count == 1)
    }

    @Test("Asking for a pixel comparison reports it unsupported rather than approximating one")
    func pixelComparisonUnsupported() throws {
        let report = compare(
            baseline: [DesignFixtures.capture(digest: String(repeating: "a", count: 64))],
            candidate: [DesignFixtures.capture(digest: String(repeating: "b", count: 64))],
            pixel: true
        )
        let comparison = try #require(report.comparisons.first)
        #expect(comparison.outcome == .pixelComparisonUnsupported)
        #expect(comparison.summary.contains("decodes no image"))
        #expect(report.differing.isEmpty)
    }

    @Test("A comparison is ordered by capture id and is the same every run")
    func deterministicOrder() {
        let captures = [
            DesignFixtures.capture(id: "c"),
            DesignFixtures.capture(id: "a"),
            DesignFixtures.capture(id: "b"),
        ]
        let first = compare(baseline: captures, candidate: captures)
        #expect(first.comparisons.map(\.baselineID) == ["a", "b", "c"])
        #expect(first == compare(baseline: captures, candidate: captures))
    }

    @Test("The shipped fixtures compare to one identical, one differing and one incompatible capture")
    func fixtureComparison() throws {
        let root = Repository.fixtures.appendingPathComponent("DesignSystemProject", isDirectory: true)
        func load(_ path: String) throws -> ScreenshotEvidence {
            try ScreenshotEvidence.load(url: root.appendingPathComponent(path), relativePath: path)
        }
        let report = VisualComparer.compare(
            baseline: try load("evidence/baseline.json"),
            candidate: try load("evidence/candidate.json")
        )
        #expect(report.comparisons.count == 3)
        #expect(report.comparisons.filter { $0.outcome == .identical }.count == 1)
        #expect(report.differing.count == 1)
        #expect(report.incompatible.count == 1)
        #expect(report.exitCode == .verificationFailed)
    }
}

@Suite("PNG headers")
struct DesignPNGHeaderTests {
    private func png(width: UInt32, height: UInt32, bitDepth: UInt8 = 8, colorType: UInt8 = 6) -> Data {
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        bytes += [0, 0, 0, 13]
        bytes += Array("IHDR".utf8)
        for value in [width, height] {
            bytes += [
                UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF),
                UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF),
            ]
        }
        // Bit depth, colour type, compression, filter, interlace, then the
        // chunk's CRC, which this reader does not check but the format places
        // inside the 33 bytes it reads.
        bytes += [bitDepth, colorType, 0, 0, 0]
        bytes += [0, 0, 0, 0]
        return Data(bytes)
    }

    @Test("A well-formed header is read")
    func readsHeader() throws {
        let header = try #require(PNGHeader.read(png(width: 1179, height: 2556)))
        #expect(header.width == 1179)
        #expect(header.height == 2556)
        #expect(header.bitDepth == 8)
        #expect(header.colorType == 6)
        #expect(PNGHeader.isWithinBounds(header))
    }

    @Test("Bytes that are not a PNG read as nothing, rather than as a corrupt file")
    func wrongSignature() {
        #expect(PNGHeader.read(Data([0xFF, 0xD8, 0xFF, 0xE0])) == nil)
        #expect(PNGHeader.read(Data()) == nil)
        var withoutIHDR = png(width: 10, height: 10)
        withoutIHDR.replaceSubrange(12..<16, with: Array("iTXt".utf8))
        #expect(PNGHeader.read(withoutIHDR) == nil)
    }

    @Test("A zero dimension reads as nothing, and an implausible one is out of bounds")
    func dimensionBounds() throws {
        #expect(PNGHeader.read(png(width: 0, height: 10)) == nil)
        #expect(PNGHeader.read(png(width: 10, height: 0)) == nil)
        let huge = try #require(PNGHeader.read(png(width: 60_000, height: 10)))
        #expect(!PNGHeader.isWithinBounds(huge))
    }

    @Test("A truncated file reads as nothing rather than past its end")
    func truncated() {
        let full = png(width: 10, height: 10)
        for length in [1, 8, 16, 24, 32] {
            #expect(PNGHeader.read(full.prefix(length)) == nil, Comment(rawValue: "\(length) bytes"))
        }
        #expect(PNGHeader.read(full) != nil)
    }
}

@Suite("Design review record")
struct DesignReviewTests {
    private func review(
        id: String = "review-1",
        reviewer: String = "a human reviewer",
        decision: ReviewVerdict = .approved,
        observations: [ReviewObservation] = []
    ) -> DesignReview {
        DesignReview(
            id: id,
            subject: "Ledger 1.0.0",
            reviewer: reviewer,
            reviewedAt: "2026-12-06",
            observations: observations,
            decision: decision
        )
    }

    @Test("Every dimension carries a question, and none of them asks for a score")
    func dimensionsAreQuestions() {
        #expect(ReviewDimension.allCases.count == 13)
        for dimension in ReviewDimension.allCases {
            #expect(!dimension.prompt.isEmpty, Comment(rawValue: dimension.rawValue))
            let prompt = dimension.prompt.lowercased()
            for word in ["score", "rating", "out of 10"] {
                #expect(!prompt.contains(word), Comment(rawValue: "\(dimension.rawValue): \(word)"))
            }
        }
    }

    @Test("A review with no reviewer is refused: an unsigned judgement is not evidence")
    func reviewerRequired() throws {
        #expect(throws: (any Error).self) { try review(reviewer: " ").validated() }
    }

    @Test("A verdict with no observation behind it is refused")
    func observationRequired() throws {
        let record = review(observations: [ReviewObservation(
            dimension: .visualHierarchy,
            verdict: .changesRequired,
            observation: "   "
        )])
        #expect(throws: (any Error).self) { try record.validated() }
    }

    @Test("Two observations on one dimension are refused")
    func duplicateDimension() throws {
        let record = review(observations: [
            ReviewObservation(dimension: .visualHierarchy, verdict: .approved, observation: "Reads well."),
            ReviewObservation(dimension: .visualHierarchy, verdict: .changesRequired, observation: "Or not."),
        ])
        #expect(throws: (any Error).self) { try record.validated() }
    }

    @Test("A dimension nobody assessed is listed, and not_assessed does not count as assessed")
    func unassessedDimensions() throws {
        let record = review(observations: [
            ReviewObservation(dimension: .visualHierarchy, verdict: .approved, observation: "One primary action."),
            ReviewObservation(dimension: .motion, verdict: .notAssessed, observation: "No build to try."),
        ])
        _ = try record.validated()
        #expect(!record.unassessedDimensions.contains(.visualHierarchy))
        #expect(record.unassessedDimensions.contains(.motion))
        #expect(record.unassessedDimensions.count == ReviewDimension.allCases.count - 1)
    }

    @Test("The record carries no score, no total and no weighting of any kind")
    func noScore() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(review(observations: [
            ReviewObservation(dimension: .clarity, verdict: .approvedWithChanges, observation: "Nearly there."),
        ]))
        let text = try #require(String(data: data, encoding: .utf8)).lowercased()
        for word in ["score", "total", "weight", "rating", "points", "percent"] {
            #expect(!text.contains(word), Comment(rawValue: word))
        }
    }

    @Test("Two reviews compare as what changed, with no movement in a number")
    func comparison() throws {
        let before = review(id: "before", decision: .changesRequired, observations: [
            ReviewObservation(dimension: .visualHierarchy, verdict: .changesRequired, observation: "Two primary actions."),
            ReviewObservation(dimension: .density, verdict: .approved, observation: "Comfortable."),
        ])
        let after = review(id: "after", decision: .approved, observations: [
            ReviewObservation(dimension: .visualHierarchy, verdict: .approved, observation: "One primary action."),
            ReviewObservation(dimension: .density, verdict: .approved, observation: "Still comfortable."),
            ReviewObservation(dimension: .motion, verdict: .approved, observation: "Transitions are quick."),
        ])
        let comparison = ReviewComparison.compare(before: before, after: after)
        #expect(comparison.beforeID == "before")
        #expect(comparison.unchanged == [.density])
        let changed = comparison.changes.filter { $0.dimension == .visualHierarchy }
        #expect(changed.count == 1)
        #expect(try #require(changed.first).before == .changesRequired)
        #expect(try #require(changed.first).after == .approved)
        let added = comparison.changes.filter { $0.dimension == .motion }
        #expect(try #require(added.first).before == nil)
        #expect(comparison.limitations.contains { $0.contains("not measurements") })
    }

    @Test("A review requiring changes names them without failing anything by itself")
    func changesRequired() throws {
        let record = review(decision: .changesRequired, observations: [
            ReviewObservation(dimension: .clarity, verdict: .changesRequired, observation: "The empty state is unfinished."),
            ReviewObservation(dimension: .density, verdict: .approved, observation: "Comfortable."),
        ])
        _ = try record.validated()
        #expect(record.changesRequired.map(\.dimension) == [.clarity])
    }

    @Test("A review over the read limit, or of an unknown schema version, is refused")
    func loadBounds() throws {
        let directory = try TemporaryDirectory()
        let encoder = JSONEncoder()
        let url = try directory.write(
            String(decoding: try encoder.encode(review()), as: UTF8.self),
            to: "review.json"
        )
        #expect(throws: (any Error).self) { _ = try DesignReview.load(url: url, maximumBytes: 8) }
        #expect(throws: Never.self) { _ = try DesignReview.load(url: url) }

        var future = review()
        future.schemaVersion = 99
        #expect(throws: (any Error).self) { try future.validated() }
    }
}
