import ApexCore
import ApexDesign
import ApexExperience
import ApexSentinel
import Foundation
import Testing

/// Token documents and design systems the design tests share.
///
/// Every one is written here rather than read from `Fixtures/`, except where a
/// test is specifically about the shipped fixtures: a test that fails because
/// somebody edited a fixture for another reason is a test nobody trusts.
enum DesignFixtures {
    /// A small, valid document covering every implemented token type.
    static let everyType = """
    {
      "color": {
        "$type": "color",
        "ink": { "$value": "#101114" },
        "paper": { "$value": "#FFFFFF" },
        "translucent": { "$value": "#10111480" },
        "object-form": { "$value": { "colorSpace": "srgb", "components": [0.1, 0.2, 0.3], "alpha": 0.5 } }
      },
      "size": {
        "$type": "dimension",
        "small": { "$value": { "value": 4, "unit": "pt" } },
        "body": { "$value": { "value": 17, "unit": "pt" } },
        "tracking": { "$value": { "value": 0, "unit": "pt" } },
        "android": { "$value": { "value": 16, "unit": "dp" } },
        "scaled": { "$value": { "value": 16, "unit": "sp" } },
        "web": { "$value": { "value": 1, "unit": "rem" } }
      },
      "ratio": { "$type": "number", "line-height": { "$value": 1.4 } },
      "family": { "$type": "fontFamily", "text": { "$value": ["Inter", "system-ui"] } },
      "weight": {
        "$type": "fontWeight",
        "regular": { "$value": 400 },
        "named": { "$value": "semi-bold" }
      },
      "time": {
        "$type": "duration",
        "quick": { "$value": { "value": 180, "unit": "ms" } },
        "slow": { "$value": { "value": 0.4, "unit": "s" } }
      },
      "curve": { "$type": "cubicBezier", "standard": { "$value": [0.2, 0, 0, 1] } },
      "type": {
        "$type": "typography",
        "body": {
          "$value": {
            "fontFamily": "{family.text}",
            "fontSize": "{size.body}",
            "fontWeight": "{weight.regular}",
            "letterSpacing": "{size.tracking}",
            "lineHeight": "{ratio.line-height}"
          }
        }
      },
      "shade": {
        "$type": "shadow",
        "card": {
          "$value": {
            "color": "{color.translucent}",
            "offsetX": { "value": 0, "unit": "pt" },
            "offsetY": { "value": 2, "unit": "pt" },
            "blur": { "value": 8, "unit": "pt" },
            "spread": { "value": 0, "unit": "pt" }
          }
        }
      },
      "edge": {
        "$type": "border",
        "hairline": {
          "$value": { "color": "{color.ink}", "width": "{size.small}", "style": "solid" }
        }
      }
    }
    """

    static func parse(_ text: String, source: String = "tokens.json") throws -> TokenDocumentSet {
        TokenDocumentParser.parse(try DesignJSON.parse(text), source: source)
    }

    static func resolve(
        _ text: String,
        theme: DesignTheme? = nil,
        platform: DesignPlatform? = nil,
        limits: ResolutionLimits = .default,
        source: String = "tokens.json"
    ) throws -> TokenResolution {
        TokenResolver.resolve(
            try parse(text, source: source),
            theme: theme,
            platform: platform,
            limits: limits
        )
    }

    /// A one-document design system, with whatever contracts a test needs.
    static func system(
        tokenFiles: [String] = ["tokens.json"],
        platforms: [DesignPlatform] = [.apple],
        brand: BrandIdentity? = nil,
        themes: [DesignTheme] = [],
        typography: [TypographyContract] = [],
        colorPairs: [DesignColorPair] = [],
        layout: LayoutPolicy = LayoutPolicy(),
        icons: [IconDeclaration] = [],
        components: [ComponentContract] = [],
        flows: [FlowContract] = [],
        motion: [MotionDeclaration] = [],
        visualEvidence: [String] = []
    ) -> DesignSystemDocument {
        DesignSystemDocument(
            id: "test.system",
            name: "Test System",
            version: "1.0.0",
            brand: brand,
            tokenFiles: tokenFiles,
            themes: themes,
            platforms: platforms,
            typography: typography,
            colorPairs: colorPairs,
            layout: layout,
            icons: icons,
            components: components,
            flows: flows,
            motion: motion,
            visualEvidence: visualEvidence
        )
    }

    static func auditor(
        _ document: DesignSystemDocument,
        tokens: String = DesignFixtures.everyType,
        evidence: [ScreenshotEvidence] = []
    ) throws -> DesignAuditor {
        let documents = try parse(tokens)
        var themed: [String: TokenResolution] = [:]
        for theme in document.themes {
            themed[theme.id] = TokenResolver.resolve(documents, theme: theme)
        }
        return DesignAuditor(
            document: document,
            base: TokenResolver.resolve(documents),
            themed: themed,
            loadedEvidence: evidence
        )
    }

    static func environment(
        platform: DesignPlatform = .apple,
        width: Int = 393,
        height: Int = 852,
        density: Double = 3,
        appearance: CaptureAppearance = .light,
        textScale: Double = 1,
        locale: String = "en-GB",
        direction: LayoutDirection = .leftToRight
    ) -> CaptureEnvironment {
        CaptureEnvironment(
            platform: platform,
            osVersion: "iOS 18.1",
            device: "iPhone 16 (simulator)",
            viewportWidth: width,
            viewportHeight: height,
            pixelDensity: density,
            appearance: appearance,
            textScale: textScale,
            locale: locale,
            layoutDirection: direction
        )
    }

    static func capture(
        id: String = "screen-light",
        screen: String = "home",
        state: String? = "populated",
        environment: CaptureEnvironment? = nil,
        mechanism: CaptureMechanism = .synthetic,
        digest: String? = String(repeating: "a", count: 64),
        masks: [MaskedRegion] = []
    ) -> ScreenshotCapture {
        ScreenshotCapture(
            id: id,
            screen: screen,
            state: state,
            environment: environment ?? DesignFixtures.environment(),
            mechanism: mechanism,
            capturedAt: "2026-12-06T09:00:00Z",
            buildRevision: "test-0001",
            imageDigest: digest,
            maskedRegions: masks
        )
    }

    static func evidence(_ captures: [ScreenshotCapture], producer: String = "synthetic-fixture") -> ScreenshotEvidence {
        ScreenshotEvidence(producer: producer, captures: captures, source: "evidence/record.json")
    }
}

extension DesignAuditReport {
    func evaluation(_ check: DesignCheckID) -> DesignEvaluation? {
        evaluations.first { $0.check == check }
    }

    func outcome(_ check: DesignCheckID) -> RuleOutcome? {
        evaluation(check)?.outcome
    }

    func defects(_ check: DesignCheckID) -> [DesignObservation] {
        evaluation(check)?.defects ?? []
    }
}

extension TokenResolution {
    func diagnostic(_ tokenID: String) -> TokenDiagnostic? {
        diagnostics.first { $0.tokenID == tokenID && $0.isError }
    }
}
