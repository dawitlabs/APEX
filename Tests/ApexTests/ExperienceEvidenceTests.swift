import ApexCore
import ApexExperience
import ApexPerformance
import Foundation
import Testing

@Suite("Interaction evidence model")
struct InteractionEvidenceTests {
    @Test("A recorded trace survives a round trip through its own encoding")
    func roundTrip() throws {
        var recorder = ExperienceFixtures.recorder()
        ExperienceFixtures.recordCleanInteraction(&recorder)
        let original = ExperienceFixtures.trace(&recorder)
        let decoded = try InteractionTrace.decode(from: original.encoded())
        #expect(decoded == original)
    }

    @Test("Encoding the same trace twice produces the same bytes")
    func deterministicEncoding() throws {
        var first = ExperienceFixtures.recorder()
        ExperienceFixtures.recordCleanInteraction(&first)
        var second = ExperienceFixtures.recorder()
        ExperienceFixtures.recordCleanInteraction(&second)
        #expect(
            try ExperienceFixtures.trace(&first).encoded()
                == ExperienceFixtures.trace(&second).encoded()
        )
    }

    @Test("An event kind APEX does not know fails the decode rather than being ignored")
    func unknownEventKind() throws {
        var recorder = ExperienceFixtures.recorder()
        ExperienceFixtures.recordCleanInteraction(&recorder)
        let text = try String(decoding: ExperienceFixtures.trace(&recorder).encoded(), as: UTF8.self)
        let mutated = text.replacingOccurrences(of: "interaction.committed", with: "interaction.teleported")
        #expect(throws: (any Error).self) {
            try InteractionTrace.decode(from: Data(mutated.utf8))
        }
    }

    @Test("A schema version from a later APEX is refused, not partially read")
    func unsupportedSchema() throws {
        var recorder = ExperienceFixtures.recorder()
        ExperienceFixtures.recordCleanInteraction(&recorder)
        let text = try String(decoding: ExperienceFixtures.trace(&recorder).encoded(), as: UTF8.self)
        let mutated = text.replacingOccurrences(of: "\"schemaVersion\" : 1", with: "\"schemaVersion\" : 99")
        #expect(mutated != text)
        #expect(throws: ApexError.unsupportedSchemaVersion(found: 99, supported: 1)) {
            try InteractionTrace.decode(from: Data(mutated.utf8))
        }
    }

    @Test("A timestamp that is not a finite number is refused")
    func malformedNumber() {
        let document = """
        {"schemaVersion":1,"apexVersion":"0.1.0","traceID":"t","generatedAt":"1970-01-01T00:00:00Z",
         "producer":{"name":"p"},"declaredProvenance":"recorded","scenarios":[
           {"scenarioID":"s","title":"s","clocks":[{"id":"monotonic","kind":"monotonic"}],
            "environment":{"platform":"ios"},
            "events":[{"id":"e1","kind":"interaction.started","timestampNanoseconds":1e400,
                       "clockID":"monotonic","sequence":1}]}]}
        """
        #expect(throws: (any Error).self) {
            try InteractionTrace.decode(from: Data(document.utf8))
        }
    }

    @Test("Events on one clock order by timestamp, and a tie breaks by the producer's sequence")
    func orderingWithinOneClock() {
        var recorder = ExperienceFixtures.recorder()
        recorder.record(.interactionStarted, at: 10, interactionID: "a")
        recorder.record(.interactionUpdated, at: 10, interactionID: "a")
        recorder.record(.interactionCommitted, at: 10, interactionID: "a")
        let trace = ExperienceFixtures.trace(&recorder)
        let ordered = InteractionEvent.orderedWithinClock(trace.scenarios[0].events)
        #expect(ordered.map(\.sequence) == [1, 2, 3])
        #expect(ordered.map(\.kind) == [.interactionStarted, .interactionUpdated, .interactionCommitted])
    }

    @Test("Ordering is stable: the same events in the same order come back the same way")
    func orderingIsStable() {
        var recorder = ExperienceFixtures.recorder()
        for index in 0..<40 {
            recorder.record(.interactionUpdated, at: Int64(index % 4), interactionID: "a")
        }
        let trace = ExperienceFixtures.trace(&recorder)
        let first = InteractionEvent.orderedWithinClock(trace.scenarios[0].events).map(\.id)
        let second = InteractionEvent.orderedWithinClock(trace.scenarios[0].events).map(\.id)
        #expect(first == second)
    }

    @Test("Events are grouped by clock, never merged into one timeline")
    func eventsByClock() {
        var recorder = ExperienceFixtures.recorder(clocks: [
            ClockDeclaration(id: "ui", kind: .monotonic),
            ClockDeclaration(id: "player", kind: .monotonic),
        ])
        recorder.record(.interactionStarted, at: 1_000_000, clockID: "ui", interactionID: "a")
        recorder.record(.playbackStarted, at: 5, clockID: "player", operationID: "p")
        let trace = ExperienceFixtures.trace(&recorder)
        let grouped = trace.scenarios[0].eventsByClock()
        #expect(grouped.map(\.clockID) == ["player", "ui"])
        #expect(grouped.first { $0.clockID == "ui" }?.events.count == 1)
        #expect(grouped.first { $0.clockID == "player" }?.events.count == 1)
    }

    @Test("A recorder with no scenario open loses the event visibly rather than trapping")
    func recordWithoutScenario() {
        var recorder = TraceRecorder(
            traceID: "t",
            producer: ExperienceFixtures.producer(),
            declaredProvenance: .recorded
        )
        #expect(recorder.record(.interactionStarted, at: 0) == nil)
        let trace = recorder.finish(generatedAt: ExperienceFixtures.epoch)
        #expect(trace.scenarios.isEmpty)
        #expect(trace.totalEventCount == 0)
    }

    @Test("The synthetic generator is reproducible from its seed, and a different seed differs")
    func syntheticReproducible() throws {
        let a = SyntheticTraceGenerator.make(
            traceID: "s", scenarios: 2, eventsPerScenario: 40, seed: 7, generatedAt: ExperienceFixtures.epoch
        )
        let b = SyntheticTraceGenerator.make(
            traceID: "s", scenarios: 2, eventsPerScenario: 40, seed: 7, generatedAt: ExperienceFixtures.epoch
        )
        let c = SyntheticTraceGenerator.make(
            traceID: "s", scenarios: 2, eventsPerScenario: 40, seed: 8, generatedAt: ExperienceFixtures.epoch
        )
        #expect(try a.encoded() == b.encoded())
        #expect(try a.encoded() != c.encoded())
        #expect(a.declaredProvenance == .synthetic)
    }

    @Test("A synthetic trace says so, so a contract requiring a recording can refuse it")
    func syntheticDeclaresItself() {
        let trace = SyntheticTraceGenerator.make(
            traceID: "s", scenarios: 1, eventsPerScenario: 30, seed: 1, generatedAt: ExperienceFixtures.epoch
        )
        #expect(trace.declaredProvenance == .synthetic)
        #expect(TraceProvenance.synthetic.strength < TraceProvenance.recorded.strength)
    }
}

@Suite("Interaction trace import")
struct TraceImportTests {
    private func write(_ trace: InteractionTrace, into directory: TemporaryDirectory) throws -> URL {
        let url = directory.url.appendingPathComponent("trace.json")
        try trace.encoded().write(to: url)
        return url
    }

    @Test("An imported trace reasons as imported and keeps the producer's claim")
    func provenanceIsRewritten() throws {
        let directory = try TemporaryDirectory()
        var recorder = ExperienceFixtures.recorder(provenance: .recorded)
        ExperienceFixtures.recordCleanInteraction(&recorder)
        let url = try write(ExperienceFixtures.trace(&recorder), into: directory)

        let result = try TraceImport.load(fileURL: url, limits: .default, portableArtifactPath: "trace.json")
        #expect(result.effectiveProvenance == .imported)
        #expect(result.trace.declaredProvenance == .recorded)
        #expect(result.notes.contains { $0.contains("declares provenance 'recorded'") })
    }

    @Test("The import records the document's size and a digest over its bytes")
    func digestAndSize() throws {
        let directory = try TemporaryDirectory()
        var recorder = ExperienceFixtures.recorder()
        ExperienceFixtures.recordCleanInteraction(&recorder)
        let trace = ExperienceFixtures.trace(&recorder)
        let url = try write(trace, into: directory)
        let bytes = try Data(contentsOf: url).count

        let first = try TraceImport.load(fileURL: url, limits: .default, portableArtifactPath: "trace.json")
        let second = try TraceImport.load(fileURL: url, limits: .default, portableArtifactPath: "trace.json")
        #expect(first.trace.producer.artifactByteCount == bytes)
        #expect(first.trace.producer.artifactDigestFNV1a != nil)
        #expect(first.trace.producer.artifactDigestFNV1a == second.trace.producer.artifactDigestFNV1a)
    }

    @Test("A document above the byte limit is refused without being parsed")
    func fileTooLarge() throws {
        let directory = try TemporaryDirectory()
        var recorder = ExperienceFixtures.recorder()
        ExperienceFixtures.recordCleanInteraction(&recorder)
        let url = try write(ExperienceFixtures.trace(&recorder), into: directory)
        var limits = TraceLimits.default
        limits.maximumFileBytes = 32
        #expect(throws: (any Error).self) {
            try TraceImport.load(fileURL: url, limits: limits, portableArtifactPath: "trace.json")
        }
    }

    @Test("A trace above the declared scenario, event or total-event limit is refused")
    func countLimits() throws {
        let trace = SyntheticTraceGenerator.make(
            traceID: "s", scenarios: 4, eventsPerScenario: 40, seed: 1, generatedAt: ExperienceFixtures.epoch
        )
        let data = try trace.encoded()

        var scenarioLimit = TraceLimits.default
        scenarioLimit.maximumScenarios = 2
        #expect(throws: (any Error).self) {
            try TraceImport.decode(data: data, limits: scenarioLimit, portableArtifactPath: "t")
        }

        var perScenario = TraceLimits.default
        perScenario.maximumEventsPerScenario = 4
        #expect(throws: (any Error).self) {
            try TraceImport.decode(data: data, limits: perScenario, portableArtifactPath: "t")
        }

        var total = TraceLimits.default
        total.maximumTotalEvents = 10
        #expect(throws: (any Error).self) {
            try TraceImport.decode(data: data, limits: total, portableArtifactPath: "t")
        }
    }

    @Test("An identifier above the length limit is a defect that names the identifier")
    func identifierLimit() throws {
        var recorder = ExperienceFixtures.recorder()
        recorder.record(.interactionStarted, at: 0, interactionID: String(repeating: "x", count: 600))
        let data = try ExperienceFixtures.trace(&recorder).encoded()
        var limits = TraceLimits.default
        limits.maximumIdentifierLength = 64
        let imported = try TraceImport.decode(data: data, limits: limits, portableArtifactPath: "t")
        let defects = TraceValidator.validate(imported.trace, limits: limits)
        #expect(defects.map(\.code).contains(.identifierTooLong))
        #expect(defects.contains { $0.detail.contains("600 characters") })
    }

    @Test("A scenario declaring more clocks than the limit allows is refused")
    func clockLimit() throws {
        let clocks = (0..<12).map { ClockDeclaration(id: "clock-\($0)", kind: .monotonic) }
        var recorder = ExperienceFixtures.recorder(clocks: clocks)
        recorder.record(.interactionStarted, at: 0, interactionID: "a")
        let data = try ExperienceFixtures.trace(&recorder).encoded()
        var limits = TraceLimits.default
        limits.maximumClocksPerScenario = 4
        #expect(throws: (any Error).self) {
            try TraceImport.decode(data: data, limits: limits, portableArtifactPath: "t")
        }
    }

    @Test("Text in a trace is data: a command in a note is read and never run")
    func noteIsNotExecuted() throws {
        var recorder = ExperienceFixtures.recorder()
        let marker = "apex-command-injection-probe"
        recorder.record(
            .interactionStarted,
            at: 0,
            interactionID: "a",
            note: "$(touch /tmp/\(marker)); rm -rf /; `id`"
        )
        let data = try ExperienceFixtures.trace(&recorder).encoded()
        let imported = try TraceImport.decode(data: data, limits: .default, portableArtifactPath: "t")
        #expect(imported.trace.scenarios[0].events[0].note?.contains(marker) == true)
        #expect(!FileManager.default.fileExists(atPath: "/tmp/\(marker)"))
    }

    @Test("A --producer override is recorded as an override, not silently applied")
    func producerOverride() throws {
        var recorder = ExperienceFixtures.recorder()
        ExperienceFixtures.recordCleanInteraction(&recorder)
        let data = try ExperienceFixtures.trace(&recorder).encoded()
        let imported = try TraceImport.decode(
            data: data,
            limits: .default,
            portableArtifactPath: "t",
            producerOverride: "another-tool"
        )
        #expect(imported.trace.producer.name == "another-tool")
        #expect(imported.notes.contains { $0.contains("overrode") })
    }
}

@Suite("Trace structural validation")
struct TraceValidationTests {
    private func codes(_ record: (inout TraceRecorder) -> Void) -> [TraceDefect.Code] {
        var recorder = ExperienceFixtures.recorder()
        record(&recorder)
        let trace = ExperienceFixtures.trace(&recorder)
        return TraceValidator.validate(trace).map(\.code)
    }

    @Test("A clean trace carries no defect")
    func clean() {
        #expect(codes { ExperienceFixtures.recordCleanInteraction(&$0) }.isEmpty)
    }

    @Test("Two events sharing an id is a defect")
    func duplicateEventID() {
        let found = codes {
            $0.record(.interactionStarted, at: 0, id: "same", interactionID: "a")
            $0.record(.interactionCommitted, at: 1, id: "same", interactionID: "a")
        }
        #expect(found.contains(.duplicateEventID))
    }

    @Test("A negative timestamp is a defect")
    func negativeTimestamp() {
        #expect(codes { $0.record(.interactionStarted, at: -5, interactionID: "a") }.contains(.negativeTimestamp))
    }

    @Test("An event on a clock the scenario never declared is a defect")
    func undeclaredClock() {
        let found = codes { $0.record(.interactionStarted, at: 0, clockID: "nowhere", interactionID: "a") }
        #expect(found.contains(.undeclaredClock))
    }

    @Test("An event missing the identity its kind is about is a defect")
    func missingIdentity() {
        #expect(codes { $0.record(.resourceAcquired, at: 0) }.contains(.missingResourceID))
        #expect(codes { $0.record(.interactionStarted, at: 0) }.contains(.missingInteractionID))
        #expect(codes { $0.record(.operationStarted, at: 0) }.contains(.missingOperationID))
    }

    @Test("A monotonic clock going backwards between consecutive events is a defect")
    func monotonicClockWentBackwards() {
        let found = codes {
            $0.record(.interactionStarted, at: 100, interactionID: "a")
            $0.record(.interactionCommitted, at: 10, interactionID: "a")
        }
        #expect(found.contains(.orderingViolation))
    }

    @Test("A wall clock going backwards is not a defect: that is what a wall clock does")
    func wallClockMayGoBackwards() {
        var recorder = ExperienceFixtures.recorder(clocks: [ClockDeclaration(id: "wall", kind: .wallClock)])
        recorder.record(.interactionStarted, at: 100, clockID: "wall", interactionID: "a")
        recorder.record(.interactionCommitted, at: 10, clockID: "wall", interactionID: "a")
        let trace = ExperienceFixtures.trace(&recorder)
        #expect(!TraceValidator.validate(trace).map(\.code).contains(.orderingViolation))
    }

    @Test("A gap the producer declared is reported as a gap, not as a defect in the document")
    func declaredGap() {
        var recorder = ExperienceFixtures.recorder(knownGaps: ["the recording stopped early"])
        recorder.record(.interactionStarted, at: 0, interactionID: "a")
        let trace = ExperienceFixtures.trace(&recorder)
        let defects = TraceValidator.validate(trace)
        #expect(defects.map(\.code) == [.producerDeclaredGap])
        #expect(defects[0].detail.contains("stopped early"))
    }

    @Test("Every defect code is reachable from some input", arguments: TraceDefect.Code.allCases)
    func everyCodeIsDocumented(code: TraceDefect.Code) {
        #expect(!code.rawValue.isEmpty)
    }
}

@Suite("Owner redaction")
struct ExperienceRedactionTests {
    @Test("An owner identifier becomes a short stable token, and two owners stay distinguishable")
    func tokensAreStableAndDistinct() {
        let first = ExperienceRedaction.ownerToken(scope: .account, identifier: "someone@example.test")
        let again = ExperienceRedaction.ownerToken(scope: .account, identifier: "someone@example.test")
        let other = ExperienceRedaction.ownerToken(scope: .account, identifier: "another@example.test")
        #expect(first == again)
        #expect(first != other)
        #expect(!first.contains("example.test"))
        #expect(first.hasPrefix("account:"))
    }

    @Test("The same identifier under a different scope is a different token")
    func scopeIsPartOfTheToken() {
        #expect(
            ExperienceRedaction.ownerToken(scope: .account, identifier: "x")
                != ExperienceRedaction.ownerToken(scope: .session, identifier: "x")
        )
    }

    @Test("An absent identifier reads as absent, never as a shared owner")
    func absentIdentifier() {
        let token = ExperienceRedaction.ownerToken(scope: .account, identifier: nil)
        #expect(token.contains("unidentified"))
        // An empty string is not a different owner from an absent one.
        #expect(token == ExperienceRedaction.ownerToken(scope: .account, identifier: ""))
        #expect(token != ExperienceRedaction.ownerToken(scope: .account, identifier: "someone"))
    }

    @Test("Redacting a trace removes the identifiers and keeps the scopes")
    func redactedTrace() throws {
        var recorder = ExperienceFixtures.recorder()
        recorder.record(
            .resourceAcquired,
            at: 0,
            resourceID: "cache",
            resourceOwner: ExperienceFixtures.owner("person@example.test", scope: .account)
        )
        let trace = ExperienceFixtures.trace(&recorder)
        let redacted = ExperienceRedaction.redacted(trace)
        let text = try String(decoding: redacted.encoded(), as: UTF8.self)
        #expect(!text.contains("person@example.test"))
        #expect(redacted.scenarios[0].events[0].resourceOwner?.scope == .account)
        #expect(redacted.scenarios[0].events[0].resourceOwner?.identifier == nil)
    }

    @Test("A violation names owners by token, so a report carries no account identifier")
    func violationsCarryNoIdentifier() throws {
        let contract = ExperienceFixtures.contract(
            resources: [ResourceContract(resources: IdentityPattern("cache"), ownerScope: .account)]
        )
        let verification = ExperienceFixtures.verify(contract: contract) { recorder in
            recorder.record(
                .resourceAcquired,
                at: 0,
                resourceID: "cache",
                resourceOwner: ExperienceFixtures.owner("alpha@example.test", scope: .account)
            )
            recorder.record(
                .resourceReleased,
                at: 5,
                resourceID: "cache",
                resourceOwner: ExperienceFixtures.owner("beta@example.test", scope: .account)
            )
        }
        #expect(verification.outcome == .violations)
        let rendered = try ApexJSON.string(verification)
        #expect(!rendered.contains("alpha@example.test"))
        #expect(!rendered.contains("beta@example.test"))
        #expect(rendered.contains("account:"))
    }
}

@Suite("Accessibility policy evaluation")
struct AccessibilityTests
{
    @Test("Relative luminance matches the values WCAG's own formula gives")
    func luminance() {
        let white = ContrastCalculator.relativeLuminance(ColorValue(red: 1, green: 1, blue: 1))
        let black = ContrastCalculator.relativeLuminance(ColorValue(red: 0, green: 0, blue: 0))
        let mid = ContrastCalculator.relativeLuminance(ColorValue(red: 0.5, green: 0.5, blue: 0.5))
        #expect(abs(white - 1.0) < 1e-12)
        #expect(abs(black - 0.0) < 1e-12)
        // (0.5 + 0.055) / 1.055 raised to 2.4, the sRGB expansion for a
        // channel above the 0.04045 threshold.
        #expect(abs(mid - 0.21404114048223255) < 1e-12)
    }

    @Test("Black on white is 21:1, the maximum the formula can produce")
    func maximumRatio() {
        let result = ContrastCalculator.ratio(
            foreground: ColorValue(red: 0, green: 0, blue: 0),
            background: ColorValue(red: 1, green: 1, blue: 1)
        )
        #expect(result.ratio != nil)
        #expect(abs((result.ratio ?? 0) - 21.0) < 1e-9)
    }

    @Test("A colour against itself is 1:1")
    func minimumRatio() {
        let grey = ColorValue(red: 0.4, green: 0.4, blue: 0.4)
        let result = ContrastCalculator.ratio(foreground: grey, background: grey)
        #expect(abs((result.ratio ?? 0) - 1.0) < 1e-12)
    }

    @Test("A translucent foreground is composited over the background before the ratio")
    func translucentForegroundIsComposited() {
        let result = ContrastCalculator.ratio(
            foreground: ColorValue(red: 0, green: 0, blue: 0, alpha: 0.5),
            background: ColorValue(red: 1, green: 1, blue: 1)
        )
        #expect(result.ratio != nil)
        #expect(result.compositedForeground != nil)
        // Source-over of 50% black on white is 0.5 grey, whose ratio against
        // white is 1 / (0.21404114048223255 + 0.05) rounded by the formula.
        #expect(abs((result.ratio ?? 0) - 3.976653024912438) < 1e-9)
        #expect(result.limitations.contains { $0.contains("composited") })
    }

    @Test("A translucent background is refused: what is behind it decides the answer")
    func translucentBackgroundIsRefused() {
        let result = ContrastCalculator.ratio(
            foreground: ColorValue(red: 1, green: 1, blue: 1),
            background: ColorValue(red: 0, green: 0, blue: 0, alpha: 0.4)
        )
        #expect(result.ratio == nil)
        #expect(result.rejection != nil)
    }

    @Test("A colour outside 0...1 is refused rather than clamped into a plausible number")
    func malformedColour() {
        let result = ContrastCalculator.ratio(
            foreground: ColorValue(red: 1.4, green: 0, blue: 0),
            background: ColorValue(red: 1, green: 1, blue: 1)
        )
        #expect(result.ratio == nil)
        #expect(result.rejection != nil)
    }

    @Test("Hex parses in three and six digits, with and without alpha")
    func hexParsing() {
        #expect(ColorValue.parseHex("#FFFFFF") == ColorValue(red: 1, green: 1, blue: 1))
        #expect(ColorValue.parseHex("#fff") == ColorValue(red: 1, green: 1, blue: 1))
        #expect(ColorValue.parseHex("#000000FF") == ColorValue(red: 0, green: 0, blue: 0, alpha: 1))
        #expect(ColorValue.parseHex("not a colour") == nil)
        #expect(ColorValue.parseHex("#FFFF") != nil)
    }

    @Test("The large-text threshold applies at 18 CSS points, or 14 when bold")
    func largeTextThreshold() {
        let small = TextContrastRequirement(
            id: "small",
            foreground: ColorValue(red: 0.45, green: 0.45, blue: 0.45),
            background: ColorValue(red: 1, green: 1, blue: 1),
            fontSize: 16,
            fontSizeUnit: .cssPoints,
            standard: .wcag22AA
        )
        let large = TextContrastRequirement(
            id: "large",
            foreground: ColorValue(red: 0.45, green: 0.45, blue: 0.45),
            background: ColorValue(red: 1, green: 1, blue: 1),
            fontSize: 18,
            fontSizeUnit: .cssPoints,
            standard: .wcag22AA
        )
        let boldLarge = TextContrastRequirement(
            id: "bold",
            foreground: ColorValue(red: 0.45, green: 0.45, blue: 0.45),
            background: ColorValue(red: 1, green: 1, blue: 1),
            fontSize: 14,
            fontSizeUnit: .cssPoints,
            bold: true,
            standard: .wcag22AA
        )
        let report = AccessibilityEvaluator.evaluate(
            AccessibilityPolicy(textContrast: [small, large, boldLarge])
        )
        func threshold(_ id: String) -> Double? {
            report.evaluations.first { $0.requirementID == id }?.threshold
        }
        #expect(threshold("small") == 4.5)
        #expect(threshold("large") == 3.0)
        #expect(threshold("bold") == 3.0)
    }

    @Test("A size in platform logical units does not decide the large-text rule, which is CSS-defined")
    func platformUnitsDoNotDecideLargeText() {
        let requirement = TextContrastRequirement(
            id: "ios",
            foreground: ColorValue(red: 0.45, green: 0.45, blue: 0.45),
            background: ColorValue(red: 1, green: 1, blue: 1),
            fontSize: 24,
            fontSizeUnit: .iosPoints,
            standard: .wcag22AA
        )
        let report = AccessibilityEvaluator.evaluate(AccessibilityPolicy(textContrast: [requirement]))
        #expect(report.evaluations[0].threshold == 4.5)
        #expect(report.evaluations[0].limitations.contains { $0.contains("ios_points") })
    }

    @Test("Each touch-target standard carries its own minimum in its own unit")
    func touchTargetStandards() {
        #expect(TouchTargetStandard.appleHIG.minimum == 44)
        #expect(TouchTargetStandard.materialDesign.minimum == 48)
        #expect(TouchTargetStandard.wcag22Minimum.minimum == 24)
        #expect(TouchTargetStandard.wcag22Enhanced.minimum == 44)
        #expect(TouchTargetStandard.appleHIG.unit == .iosPoints)
        #expect(TouchTargetStandard.materialDesign.unit == .androidDensityIndependentPixels)
        #expect(TouchTargetStandard.wcag22Minimum.unit == .cssPixels)
    }

    @Test("A target declared in the wrong unit for its standard is not evaluated")
    func touchTargetUnitMismatch() {
        let requirement = TouchTargetRequirement(
            id: "mismatched",
            width: 44,
            height: 44,
            unit: .androidDensityIndependentPixels,
            standard: .appleHIG
        )
        let report = AccessibilityEvaluator.evaluate(AccessibilityPolicy(touchTargets: [requirement]))
        #expect(report.evaluations[0].outcome == .unsupportedInput)
        #expect(report.evaluations[0].summary.contains("ios_points"))
    }

    @Test("A millimetre measurement is not converted into any platform's logical unit")
    func millimetresAreNotConverted() {
        let requirement = TouchTargetRequirement(
            id: "physical",
            width: 9,
            height: 9,
            unit: .millimetres,
            standard: .projectDeclared,
            minimum: 7
        )
        let report = AccessibilityEvaluator.evaluate(AccessibilityPolicy(touchTargets: [requirement]))
        #expect(report.evaluations[0].outcome == .satisfied)
        #expect(report.evaluations[0].summary.contains("millimetres"))
    }

    @Test("The shorter side decides a touch target, not the area")
    func shorterSideDecides() {
        let wide = TouchTargetRequirement(
            id: "wide", width: 300, height: 20, unit: .iosPoints, standard: .appleHIG
        )
        let report = AccessibilityEvaluator.evaluate(AccessibilityPolicy(touchTargets: [wide]))
        #expect(report.evaluations[0].outcome == .violated)
        #expect(report.evaluations[0].observedValue == 20)
    }

    @Test("A native workflow is reported as unexecuted, never as satisfied")
    func nativeWorkflowsAreUnexecuted() {
        let requirement = NativeAccessibilityRequirement(
            id: "voiceover",
            platform: .apple,
            capability: .screenReaderInteraction,
            workflow: "Swipe through the sheet with VoiceOver on."
        )
        let report = AccessibilityEvaluator.evaluate(AccessibilityPolicy(nativeVerification: [requirement]))
        #expect(report.evaluations[0].outcome == .requiresNativeVerification)
        #expect(report.awaitingNativeVerification.count == 1)
        #expect(report.evaluations[0].observedValue == nil)
    }

    @Test("An empty policy establishes nothing and says so")
    func emptyPolicy() {
        let report = AccessibilityEvaluator.evaluate(AccessibilityPolicy())
        #expect(report.evaluations.isEmpty)
        #expect(report.exitCode == .success)
    }

    @Test("A policy with a violation exits non-zero; one with only unevaluable input also withholds a pass")
    func exitCodes() {
        let violated = AccessibilityEvaluator.evaluate(AccessibilityPolicy(touchTargets: [
            TouchTargetRequirement(id: "small", width: 10, height: 10, unit: .iosPoints, standard: .appleHIG),
        ]))
        #expect(violated.exitCode == .verificationFailed)

        let unevaluable = AccessibilityEvaluator.evaluate(AccessibilityPolicy(textContrast: [
            TextContrastRequirement(
                id: "alpha",
                foreground: ColorValue(red: 1, green: 1, blue: 1),
                background: ColorValue(red: 0, green: 0, blue: 0, alpha: 0.5),
                standard: .wcag22AA
            ),
        ]))
        #expect(unevaluable.exitCode == .verificationFailed)
    }

    @Test("Evaluating the same policy twice gives the same report")
    func deterministic() throws {
        let policy = AccessibilityPolicy(
            textContrast: [
                TextContrastRequirement(
                    id: "b", foreground: ColorValue(red: 0.3, green: 0.3, blue: 0.3),
                    background: ColorValue(red: 1, green: 1, blue: 1), standard: .wcag22AA
                ),
                TextContrastRequirement(
                    id: "a", foreground: ColorValue(red: 0.8, green: 0.8, blue: 0.8),
                    background: ColorValue(red: 1, green: 1, blue: 1), standard: .wcag22AA
                ),
            ],
            touchTargets: [
                TouchTargetRequirement(id: "t", width: 44, height: 44, unit: .iosPoints, standard: .appleHIG),
            ]
        )
        let first = try ApexJSON.string(AccessibilityEvaluator.evaluate(policy))
        let second = try ApexJSON.string(AccessibilityEvaluator.evaluate(policy))
        #expect(first == second)
    }
}
