import ApexCore
import ApexDesign
import ApexExperience
import ApexSentinel
import Foundation
import Testing

@Suite("Design audit outcomes")
struct DesignAuditOutcomeTests {
    @Test("A check with nothing declared reports not_applicable, never a pass")
    func nothingDeclared() throws {
        let report = try DesignFixtures.auditor(DesignFixtures.system()).audit()
        let expected: [DesignCheckID] = [
            .brandProtection, .colorContrast, .typographyContracts, .spacingRhythm,
            .touchTargets, .iconRegistry, .componentStates, .flowGraphs, .motionPolicy,
            .visualEvidence,
        ]
        for check in expected {
            #expect(report.outcome(check) == .notApplicable, "\(check.rawValue)")
        }
        #expect(report.defects.isEmpty)
        // not_applicable does not establish absence, which is the whole point.
        #expect(RuleOutcome.notApplicable.establishesAbsence == false)
    }

    @Test("A check the invocation did not select reports skipped, with no observations")
    func unselectedCheck() throws {
        let report = try DesignFixtures.auditor(DesignFixtures.system()).audit(checks: [.tokenResolution])
        #expect(report.outcome(.tokenResolution) == .passed)
        #expect(report.outcome(.colorContrast) == .skipped)
        #expect(report.evaluation(.colorContrast)?.observations.isEmpty == true)
    }

    @Test("Every check is reported, in one fixed order, whatever was selected")
    func everyCheckReported() throws {
        let report = try DesignFixtures.auditor(DesignFixtures.system()).audit(checks: [.tokenResolution])
        #expect(report.evaluations.map(\.check) == DesignCheckID.allCases)
    }

    @Test("A declared evidence record that was not loaded is not_executed, and never a pass")
    func declaredEvidenceNotLoaded() throws {
        let document = DesignFixtures.system(visualEvidence: ["evidence/baseline.json"])
        let report = try DesignFixtures.auditor(document).audit(checks: [.visualEvidence])
        let evaluation = try #require(report.evaluation(.visualEvidence))
        #expect(evaluation.outcome == .notExecuted)
        #expect(evaluation.outcome != .passed)
        #expect(evaluation.outcome.isIncomplete)
        #expect(evaluation.outcome.establishesAbsence == false)
        #expect(report.incomplete.contains { $0.check == .visualEvidence })
        #expect(evaluation.limitations.contains { $0.contains("not a pass") })

        // Loaded, and then it is examined for real.
        let loaded = try DesignFixtures.auditor(
            document,
            evidence: [DesignFixtures.evidence([DesignFixtures.capture()])]
        ).audit(checks: [.visualEvidence])
        #expect(loaded.outcome(.visualEvidence) == .passed)
    }

    @Test("A defect fails the command and an observation does not")
    func exitCodeDiscipline() throws {
        let clean = try DesignFixtures.auditor(DesignFixtures.system()).audit()
        #expect(clean.exitCode == .success)

        let withDefect = try DesignFixtures.auditor(DesignFixtures.system(
            colorPairs: [DesignColorPair(
                id: "absent",
                foregroundToken: "color.nowhere",
                backgroundToken: "color.paper"
            )]
        )).audit()
        #expect(withDefect.exitCode == .verificationFailed)

        // size.body is 17pt against a 4pt step: off the grid, same unit, so an
        // observation and nothing more. A wider prefix would also pick up
        // size.android, whose dp cannot be compared with a pt step at all.
        let withObservation = try DesignFixtures.auditor(DesignFixtures.system(
            layout: LayoutPolicy(rhythms: [SpacingRhythm(
                step: DimensionValue(value: 4, unit: .points),
                tokenPrefix: "size.body"
            )])
        )).audit()
        #expect(!withObservation.observations.isEmpty)
        #expect(withObservation.exitCode == .success)
    }
}

@Suite("Design colour policy")
struct DesignColorPolicyTests {
    private func contrastReport(
        foreground: String,
        background: String,
        purpose: ColorPairPurpose = .text,
        standard: ContrastStandard = .wcag22AA
    ) throws -> DesignEvaluation {
        let document = DesignFixtures.system(colorPairs: [DesignColorPair(
            id: "pair",
            foregroundToken: foreground,
            backgroundToken: background,
            purpose: purpose,
            standard: standard
        )])
        let report = try DesignFixtures.auditor(document).audit(checks: [.colorContrast])
        return try #require(report.evaluation(.colorContrast))
    }

    @Test("A declared pair that clears its standard passes, and the ratio comes from ApexExperience")
    func satisfiedPair() throws {
        let evaluation = try contrastReport(foreground: "color.ink", background: "color.paper")
        #expect(evaluation.outcome == .passed)
        #expect(evaluation.defects.isEmpty)
        // The same calculator, called directly, agrees.
        let computed = ContrastCalculator.ratio(
            foreground: try #require(ColorValue.parseHex("#101114")),
            background: try #require(ColorValue.parseHex("#FFFFFF"))
        )
        #expect(try #require(computed.ratio) > 4.5)
    }

    @Test("A pair below its standard is a defect, with the ratio and the standard named")
    func violatedPair() throws {
        let evaluation = try contrastReport(
            foreground: "color.paper",
            background: "color.paper"
        )
        let defect = try #require(evaluation.defects.first)
        #expect(defect.message.contains("below"))
        #expect(try #require(defect.evidence).contains("WCAG 2.2 SC 1.4.3"))
    }

    @Test("A non-text pair is judged against SC 1.4.11, not against the text threshold")
    func nonTextThreshold() throws {
        // #767C87 on white is about 4.2:1: below 4.5 for text, above 3 for
        // non-text. The purpose decides, which is why it is declared.
        let tokens = """
        {"color": {"$type": "color", "border": {"$value": "#767C87"}, "paper": {"$value": "#FFFFFF"}}}
        """
        func evaluate(_ purpose: ColorPairPurpose, _ standard: ContrastStandard) throws -> DesignEvaluation {
            let document = DesignFixtures.system(colorPairs: [DesignColorPair(
                id: "pair",
                foregroundToken: "color.border",
                backgroundToken: "color.paper",
                purpose: purpose,
                standard: standard
            )])
            let report = try DesignFixtures.auditor(document, tokens: tokens).audit(checks: [.colorContrast])
            return try #require(report.evaluation(.colorContrast))
        }
        #expect(try evaluate(.text, .wcag22AA).outcome == .findings)
        #expect(try evaluate(.nonText, .wcag22NonText).outcome == .passed)
    }

    @Test("A pair naming a token that is not a colour is a defect, not an unevaluated pass")
    func wrongTokenType() throws {
        let evaluation = try contrastReport(foreground: "size.body", background: "color.paper")
        #expect(evaluation.outcome == .findings)
        #expect(try #require(evaluation.defects.first).message.contains("not a resolved colour token"))
    }

    @Test("A pair whose tokens do not resolve is never passed: nothing was computed and both are named")
    func nothingEvaluatedIsNotAPass() throws {
        let evaluation = try contrastReport(foreground: "color.nope", background: "color.nope2")
        #expect(evaluation.outcome == .findings)
        #expect(evaluation.outcome != .passed)
        #expect(evaluation.inspectedCount == 0)
        #expect(evaluation.defects.count == 1)
    }

    @Test("A translucent background is refused: what is behind it decides the answer")
    func translucentBackground() throws {
        let evaluation = try contrastReport(foreground: "color.ink", background: "color.translucent")
        let defect = try #require(evaluation.defects.first)
        #expect(defect.message.contains("alpha") || defect.message.contains("not evaluable") || defect.message.contains("could not"))
    }

    @Test("A pair is evaluated once per theme it names, and an undeclared theme is a defect")
    func themedPairs() throws {
        let theme = DesignTheme(
            id: "dark",
            appearance: .dark,
            overrides: ["color.paper": .string("#14161A")]
        )
        let document = DesignFixtures.system(
            themes: [theme],
            colorPairs: [
                DesignColorPair(
                    id: "in-dark",
                    foregroundToken: "color.ink",
                    backgroundToken: "color.paper",
                    themes: ["dark"]
                ),
                DesignColorPair(
                    id: "in-nothing",
                    foregroundToken: "color.ink",
                    backgroundToken: "color.paper",
                    themes: ["midnight"]
                ),
            ]
        )
        let report = try DesignFixtures.auditor(document).audit(checks: [.colorContrast])
        let defects = report.defects(.colorContrast)
        // Dark ink on a dark surface fails, and the undeclared theme is named.
        #expect(defects.contains { $0.subject == "in-dark@dark" })
        #expect(defects.contains { $0.subject == "in-nothing@midnight" && $0.message.contains("does not declare") })
    }

    @Test("APEX pairs no tokens by itself: a palette with no declared pair is not_applicable")
    func noImplicitPairing() throws {
        let report = try DesignFixtures.auditor(DesignFixtures.system()).audit(checks: [.colorContrast])
        #expect(report.outcome(.colorContrast) == .notApplicable)
        #expect(try #require(report.evaluation(.colorContrast)).summary.contains("never appear together"))
    }
}

@Suite("Design typography, layout and unit policy")
struct DesignStructuralPolicyTests {
    @Test("A typography contract requiring points rejects a token sized in sp")
    func requiredUnit() throws {
        let document = DesignFixtures.system(typography: [TypographyContract(
            id: "body",
            token: "type.body",
            platform: .android,
            requiredFontSizeUnit: .scaledPixels
        )])
        let report = try DesignFixtures.auditor(document).audit(checks: [.typographyContracts])
        let defect = try #require(report.defects(.typographyContracts).first)
        #expect(defect.message.contains("sp"))
        #expect(defect.message.contains("pt"))
    }

    @Test("A line height outside the contract's own bounds is a defect in both directions")
    func lineHeightBounds() throws {
        func evaluate(minimum: Double?, maximum: Double?) throws -> [DesignObservation] {
            let document = DesignFixtures.system(typography: [TypographyContract(
                id: "body",
                token: "type.body",
                platform: .apple,
                minimumLineHeight: minimum,
                maximumLineHeight: maximum
            )])
            return try DesignFixtures.auditor(document).audit(checks: [.typographyContracts]).defects(.typographyContracts)
        }
        #expect(try evaluate(minimum: 1.6, maximum: nil).count == 1)
        #expect(try evaluate(minimum: nil, maximum: 1.2).count == 1)
        #expect(try evaluate(minimum: 1.3, maximum: 1.5).isEmpty)
    }

    @Test("An Android role declared to scale with the user's text size must be in sp")
    func androidScaling() throws {
        let document = DesignFixtures.system(
            platforms: [.android],
            typography: [TypographyContract(
                id: "body",
                token: "type.body",
                platform: .android,
                scalesWithUserTextSize: true
            )]
        )
        let report = try DesignFixtures.auditor(document).audit(checks: [.typographyContracts])
        #expect(try #require(report.defects(.typographyContracts).first).message.contains("only sp scales"))
    }

    @Test("Dynamic Type on Apple is reported as unestablishable, not as satisfied")
    func appleDynamicType() throws {
        let document = DesignFixtures.system(typography: [TypographyContract(
            id: "body",
            token: "type.body",
            platform: .apple,
            scalesWithUserTextSize: true
        )])
        let report = try DesignFixtures.auditor(document).audit(checks: [.typographyContracts])
        let evaluation = try #require(report.evaluation(.typographyContracts))
        #expect(evaluation.defects.isEmpty)
        let note = try #require(evaluation.observations.first)
        #expect(note.kind == .observation)
        #expect(note.message.contains("Dynamic Type"))
    }

    @Test("An Apple contract using an Android unit is an incompatible-unit defect")
    func platformUnitMismatch() throws {
        let tokens = """
        {
          "size": {"$type": "dimension", "dp": {"$value": {"value": 16, "unit": "dp"}},
                   "zero": {"$value": {"value": 0, "unit": "dp"}}},
          "family": {"$type": "fontFamily", "text": {"$value": "Inter"}},
          "weight": {"$type": "fontWeight", "regular": {"$value": 400}},
          "type": {"$type": "typography", "body": {"$value": {
            "fontFamily": "{family.text}", "fontSize": "{size.dp}", "fontWeight": "{weight.regular}",
            "letterSpacing": "{size.zero}", "lineHeight": 1.4}}}
        }
        """
        let document = DesignFixtures.system(
            platforms: [.apple],
            typography: [TypographyContract(id: "body", token: "type.body", platform: .apple)]
        )
        let report = try DesignFixtures.auditor(document, tokens: tokens).audit(checks: [.platformUnits])
        let defects = report.defects(.platformUnits)
        #expect(defects.count == 2)
        #expect(try #require(defects.first).message.contains("Android"))
    }

    @Test("A spacing token off the declared grid is an observation; a unit mismatch is a defect")
    func rhythm() throws {
        let document = DesignFixtures.system(layout: LayoutPolicy(rhythms: [SpacingRhythm(
            step: DimensionValue(value: 4, unit: .points),
            tokenPrefix: "size."
        )]))
        let report = try DesignFixtures.auditor(document).audit(checks: [.spacingRhythm])
        let evaluation = try #require(report.evaluation(.spacingRhythm))
        // size.body is 17pt, off a 4pt grid: an observation.
        #expect(evaluation.observations.contains { $0.kind == .observation && $0.subject == "size.body" })
        // size.android is in dp, which cannot be compared with a pt step.
        #expect(evaluation.defects.contains { $0.subject == "size.android" })
    }

    @Test("A token named in allowedExceptions is not reported at all")
    func allowedException() throws {
        let document = DesignFixtures.system(layout: LayoutPolicy(rhythms: [SpacingRhythm(
            step: DimensionValue(value: 4, unit: .points),
            tokenPrefix: "size.body",
            allowedExceptions: ["size.body"]
        )]))
        let report = try DesignFixtures.auditor(document).audit(checks: [.spacingRhythm])
        #expect(try #require(report.evaluation(.spacingRhythm)).observations.isEmpty)
    }

    @Test("A required inset token that does not resolve is a defect")
    func missingInsetToken() throws {
        let document = DesignFixtures.system(layout: LayoutPolicy(requiredInsetTokens: ["size.absent"]))
        let report = try DesignFixtures.auditor(document).audit(checks: [.spacingRhythm])
        #expect(try #require(report.defects(.spacingRhythm).first).subject == "size.absent")
    }

    @Test("A touch target below its standard's minimum is a defect; one in a unit no standard uses is not evaluable")
    func touchTargets() throws {
        let small = DesignFixtures.system(layout: LayoutPolicy(touchTargets: [TouchTargetDeclaration(
            id: "tiny",
            widthToken: "size.small",
            heightToken: "size.small",
            standard: .appleHIG
        )]))
        let report = try DesignFixtures.auditor(small).audit(checks: [.touchTargets])
        #expect(try #require(report.defects(.touchTargets).first).message.contains("44"))

        let scaled = DesignFixtures.system(layout: LayoutPolicy(touchTargets: [TouchTargetDeclaration(
            id: "scaled",
            widthToken: "size.scaled",
            heightToken: "size.scaled",
            standard: .appleHIG
        )]))
        let scaledReport = try DesignFixtures.auditor(scaled).audit(checks: [.touchTargets])
        let defect = try #require(scaledReport.defects(.touchTargets).first)
        #expect(defect.message.contains("sp"))
        #expect(defect.message.contains("not a unit any touch-target standard"))
    }

    @Test("A protected brand token that no longer resolves is a defect; a theme changing one is an observation")
    func brandTokens() throws {
        let missing = DesignFixtures.system(brand: BrandIdentity(name: "Test", protectedTokens: ["color.gone"]))
        #expect(try DesignFixtures.auditor(missing).audit(checks: [.brandProtection]).defects(.brandProtection).count == 1)

        let overridden = DesignFixtures.system(
            brand: BrandIdentity(name: "Test", protectedTokens: ["color.ink"]),
            themes: [DesignTheme(id: "dark", overrides: ["color.ink": .string("#FFFFFF")])]
        )
        let report = try DesignFixtures.auditor(overridden).audit(checks: [.brandProtection])
        #expect(report.defects(.brandProtection).isEmpty)
        let note = try #require(report.evaluation(.brandProtection)?.observations.first)
        #expect(note.kind == .observation)
        #expect(try #require(note.evidence).contains("#FFFFFF"))
    }
}

@Suite("Design component, icon, flow and motion contracts")
struct DesignContractTests {
    @Test("Only the states a contract requires are checked")
    func requiredStatesOnly() throws {
        let document = DesignFixtures.system(components: [ComponentContract(
            id: "card",
            kind: "card",
            requiredStates: [.default],
            states: [ComponentStateDeclaration(state: .default, tokens: ["background": "color.paper"])]
        )])
        let report = try DesignFixtures.auditor(document).audit(checks: [.componentStates])
        #expect(report.outcome(.componentStates) == .passed)
        #expect(try #require(report.evaluation(.componentStates)).inspectedCount == 1)
    }

    @Test("A required state with no declaration is a defect naming the state")
    func missingRequiredState() throws {
        let document = DesignFixtures.system(components: [ComponentContract(
            id: "button",
            kind: "button",
            requiredStates: [.default, .pressed, .disabled],
            states: [ComponentStateDeclaration(state: .default, tokens: ["background": "color.paper"])]
        )])
        let report = try DesignFixtures.auditor(document).audit(checks: [.componentStates])
        let messages = report.defects(.componentStates).map(\.message)
        #expect(messages.contains { $0.contains("'pressed'") })
        #expect(messages.contains { $0.contains("'disabled'") })
    }

    @Test("A state slot naming a token that does not resolve is a defect at the slot")
    func unresolvedStateToken() throws {
        let document = DesignFixtures.system(components: [ComponentContract(
            id: "button",
            kind: "button",
            requiredStates: [.default],
            states: [ComponentStateDeclaration(state: .default, tokens: ["background": "color.nowhere"])]
        )])
        let report = try DesignFixtures.auditor(document).audit(checks: [.componentStates])
        #expect(try #require(report.defects(.componentStates).first).subject == "button/default/background")
    }

    @Test("A motion slot naming something that is not a duration is a defect")
    func wrongMotionTokenType() throws {
        let document = DesignFixtures.system(components: [ComponentContract(
            id: "button",
            kind: "button",
            requiredStates: [.default],
            states: [ComponentStateDeclaration(
                state: .default,
                tokens: [:],
                motionToken: "color.ink"
            )]
        )])
        let report = try DesignFixtures.auditor(document).audit(checks: [.componentStates])
        #expect(try #require(report.defects(.componentStates).first).message.contains("not duration"))
    }

    @Test("An icon a component shows but the registry does not declare is a defect")
    func unregisteredIcon() throws {
        let document = DesignFixtures.system(
            icons: [IconDeclaration(id: "icon.check", semantic: "confirm", accessibilityLabel: "Confirmed")],
            components: [ComponentContract(
                id: "button",
                kind: "button",
                requiredStates: [.default],
                states: [ComponentStateDeclaration(state: .default, icon: "working")]
            )]
        )
        let report = try DesignFixtures.auditor(document).audit(checks: [.iconRegistry])
        #expect(try #require(report.defects(.iconRegistry).first).message.contains("working"))
    }

    @Test("An icon with no accessibility label is a defect; an empty label is a recorded decision")
    func iconLabels() throws {
        let unlabelled = DesignFixtures.system(icons: [IconDeclaration(id: "icon.x", semantic: "close")])
        #expect(try DesignFixtures.auditor(unlabelled).audit(checks: [.iconRegistry]).defects(.iconRegistry).count == 1)

        let decorative = DesignFixtures.system(icons: [IconDeclaration(
            id: "icon.x",
            semantic: "close",
            accessibilityLabel: ""
        )])
        #expect(try DesignFixtures.auditor(decorative).audit(checks: [.iconRegistry]).defects(.iconRegistry).isEmpty)
    }

    @Test("A platform with no declared symbol name is an observation, because APEX ships no symbol inventory")
    func platformAvailability() throws {
        let document = DesignFixtures.system(
            platforms: [.apple, .android],
            icons: [IconDeclaration(
                id: "icon.x",
                semantic: "close",
                platformNames: ["apple": "xmark"],
                accessibilityLabel: "Close"
            )]
        )
        let report = try DesignFixtures.auditor(document).audit(checks: [.iconRegistry])
        let evaluation = try #require(report.evaluation(.iconRegistry))
        #expect(evaluation.defects.isEmpty)
        let note = try #require(evaluation.observations.first)
        #expect(note.message.contains("Android"))
    }

    @Test("A flow naming a destination it does not declare is a defect, in a transition, an entry and a back")
    func danglingFlowReferences() throws {
        let document = DesignFixtures.system(flows: [FlowContract(
            id: "checkout",
            entryPoints: ["start", "ghost"],
            destinations: [
                FlowDestination(id: "start", transitions: ["review", "nowhere"]),
                FlowDestination(id: "review", back: "limbo"),
            ]
        )])
        let report = try DesignFixtures.auditor(document).audit(checks: [.flowGraphs])
        let defects = report.defects(.flowGraphs)
        #expect(defects.contains { $0.subject == "checkout/ghost" && $0.message.contains("entry point") })
        #expect(defects.contains { $0.message.contains("nowhere") })
        #expect(defects.contains { $0.message.contains("limbo") })
    }

    @Test("A destination no entry point can reach is reported")
    func unreachableDestination() throws {
        let document = DesignFixtures.system(flows: [FlowContract(
            id: "checkout",
            entryPoints: ["start"],
            destinations: [
                FlowDestination(id: "start", transitions: []),
                FlowDestination(id: "orphan"),
            ]
        )])
        let report = try DesignFixtures.auditor(document).audit(checks: [.flowGraphs])
        #expect(try #require(report.defects(.flowGraphs).first).message.contains("cannot be reached"))
    }

    @Test("A recovery path the flow says it requires and does not have is a defect")
    func missingRequiredKind() throws {
        let document = DesignFixtures.system(flows: [FlowContract(
            id: "checkout",
            entryPoints: ["start"],
            destinations: [FlowDestination(id: "start")],
            requiredKinds: [.failure, .offline]
        )])
        let report = try DesignFixtures.auditor(document).audit(checks: [.flowGraphs])
        #expect(report.defects(.flowGraphs).count == 2)
    }

    @Test("A flow requiring nothing is checked for references only: APEX requires no recovery path by itself")
    func noRequiredKinds() throws {
        let document = DesignFixtures.system(flows: [FlowContract(
            id: "checkout",
            entryPoints: ["start"],
            destinations: [FlowDestination(id: "start")]
        )])
        #expect(try DesignFixtures.auditor(document).audit(checks: [.flowGraphs]).outcome(.flowGraphs) == .passed)
    }

    @Test("A motion declaration over its own nominal maximum is a defect, and the figure is labelled nominal")
    func nominalDuration() throws {
        let document = DesignFixtures.system(motion: [MotionDeclaration(
            id: "press",
            durationToken: "time.slow",
            maximumNominalMilliseconds: 200,
            respectsReducedMotion: true
        )])
        let report = try DesignFixtures.auditor(document).audit(checks: [.motionPolicy])
        let defect = try #require(report.defects(.motionPolicy).first)
        #expect(defect.message.contains("400"))
        #expect(defect.limitations.contains { $0.contains("Nominal, not measured") })
    }

    @Test("An easing token that is not a cubic Bezier is a defect")
    func wrongEasingType() throws {
        let document = DesignFixtures.system(motion: [MotionDeclaration(
            id: "press",
            durationToken: "time.quick",
            easingToken: "ratio.line-height",
            respectsReducedMotion: false
        )])
        let report = try DesignFixtures.auditor(document).audit(checks: [.motionPolicy])
        #expect(try #require(report.defects(.motionPolicy).first).message.contains("not cubicBezier"))
    }

    @Test("A motion declaration silent about reduced motion is an observation, not a finding")
    func reducedMotionUndeclared() throws {
        let document = DesignFixtures.system(motion: [MotionDeclaration(id: "press", durationToken: "time.quick")])
        let report = try DesignFixtures.auditor(document).audit(checks: [.motionPolicy])
        #expect(report.defects(.motionPolicy).isEmpty)
        #expect(try #require(report.evaluation(.motionPolicy)).observations.count == 1)
    }
}
