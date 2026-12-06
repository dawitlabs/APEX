import ApexCore
import ApexDesign
import ApexExperience
import Foundation
import Testing

@Suite("Design token resolution")
struct DesignResolutionTests {
    @Test("Every alias in a valid document resolves, and the chain it travelled is recorded")
    func aliasChain() throws {
        let resolution = try DesignFixtures.resolve("""
        {
          "primitive": {"$type": "color", "blue": {"$value": "#1760D6"}},
          "semantic": {"$type": "color", "accent": {"$value": "{primitive.blue}"}},
          "component": {"$type": "color", "button": {"$value": "{semantic.accent}"}}
        }
        """)
        #expect(resolution.outcome == .complete)
        let button = try #require(resolution.token(id: "component.button"))
        #expect(button.referenceChain == ["semantic.accent", "primitive.blue"])
        guard case .color(let color) = button.value else {
            return #expect(Bool(false), "component.button should be a colour")
        }
        #expect(DesignColor.hex(color) == "#1760D6")
    }

    @Test("A reference cycle is rejected, and no token on it is given a value")
    func referenceCycle() throws {
        let resolution = try DesignFixtures.resolve("""
        {"g": {"$type": "dimension", "a": {"$value": "{g.b}"}, "b": {"$value": "{g.c}"}, "c": {"$value": "{g.a}"}}}
        """)
        #expect(resolution.outcome == .failed)
        #expect(resolution.tokens.isEmpty)
        let cycle = try #require(resolution.diagnostics.first { $0.code == .referenceCycle })
        #expect(cycle.message.contains("g.a -> g.b -> g.c -> g.a"))
    }

    @Test("A token that aliases itself is a cycle, not a value")
    func selfReference() throws {
        let resolution = try DesignFixtures.resolve("""
        {"g": {"$type": "number", "loop": {"$value": "{g.loop}"}}}
        """)
        #expect(resolution.tokens.isEmpty)
        #expect(resolution.diagnostics.contains { $0.code == .referenceCycle })
    }

    @Test("An alias naming a token nothing declares produces no value and no default")
    func unknownAlias() throws {
        let resolution = try DesignFixtures.resolve("""
        {"g": {"$type": "color", "x": {"$value": "{nowhere.at.all}"}}}
        """)
        #expect(resolution.tokens.isEmpty)
        #expect(resolution.outcome == .failed)
        let diagnostic = try #require(resolution.diagnostic("g.x"))
        #expect(diagnostic.code == .unknownAlias)
        // The point of the whole design: no black, no white, no zero.
        #expect(resolution.token(id: "g.x") == nil)
    }

    @Test("An alias to a token of another type is refused rather than coerced")
    func typeMismatch() throws {
        let resolution = try DesignFixtures.resolve("""
        {
          "g": {"$type": "dimension", "size": {"$value": {"value": 4, "unit": "pt"}}},
          "h": {"$type": "duration", "wrong": {"$value": "{g.size}"}}
        }
        """)
        #expect(resolution.token(id: "h.wrong") == nil)
        #expect(try #require(resolution.diagnostic("h.wrong")).code == .typeMismatch)
    }

    @Test("A chain longer than the declared limit is reported, not followed")
    func chainTooLong() throws {
        var links: [String] = ["{g.t10}"]
        for index in 1...10 {
            links.append("\"g.t\(index)\"")
        }
        var body = "\"t0\": {\"$value\": \"{g.t1}\"}"
        for index in 1...9 {
            body += ", \"t\(index)\": {\"$value\": \"{g.t\(index + 1)}\"}"
        }
        body += ", \"t10\": {\"$value\": 1}"
        let resolution = try DesignFixtures.resolve(
            "{\"g\": {\"$type\": \"number\", \(body)}}",
            limits: ResolutionLimits(maximumChainLength: 4)
        )
        #expect(resolution.outcome == .partial)
        #expect(resolution.diagnostics.contains { $0.code == .chainTooLong })
    }

    @Test("A composite slot may alias a token of the slot's own type")
    func compositeSlotAlias() throws {
        let resolution = try DesignFixtures.resolve(DesignFixtures.everyType)
        guard case .typography(let typography) = try #require(resolution.token(id: "type.body")).value else {
            return #expect(Bool(false), "type.body should be typography")
        }
        #expect(typography.fontSize == DimensionValue(value: 17, unit: .points))
        #expect(typography.fontWeight.numeric == 400)
        #expect(typography.lineHeight == 1.4)
        #expect(try #require(resolution.token(id: "type.body")).referenceChain.contains("size.body"))
    }

    @Test("A theme override replaces a value before substitution, so an override may itself be an alias")
    func themeOverride() throws {
        let theme = DesignTheme(
            id: "dark",
            appearance: .dark,
            overrides: ["color.ink": .string("{color.paper}")]
        )
        let resolution = try DesignFixtures.resolve(DesignFixtures.everyType, theme: theme)
        let ink = try #require(resolution.token(id: "color.ink"))
        guard case .color(let value) = ink.value else {
            return #expect(Bool(false), "color.ink should be a colour")
        }
        #expect(DesignColor.hex(value) == "#FFFFFF")
        #expect(ink.referenceChain == ["color.paper"])
        #expect(ink.provenance.theme == "dark")
        #expect(resolution.theme == "dark")
    }

    @Test("A theme overriding a token no document declares is reported, not applied")
    func unknownOverride() throws {
        let theme = DesignTheme(id: "dark", overrides: ["color.absent": .string("#000000")])
        let resolution = try DesignFixtures.resolve(DesignFixtures.everyType, theme: theme)
        let diagnostic = try #require(resolution.diagnostics.first { $0.code == .unknownOverride })
        #expect(diagnostic.tokenID == "color.absent")
    }

    @Test("A platform override is applied after the theme's own, so it is the most specific")
    func platformOverridePrecedence() throws {
        let theme = DesignTheme(
            id: "dark",
            overrides: ["size.body": .object(["value": .number(18), "unit": .string("pt")])],
            platformOverrides: [
                "android": ["size.body": .object(["value": .number(16), "unit": .string("sp")])],
            ]
        )
        let themeOnly = try DesignFixtures.resolve(DesignFixtures.everyType, theme: theme)
        let withPlatform = try DesignFixtures.resolve(DesignFixtures.everyType, theme: theme, platform: .android)
        guard case .dimension(let first) = try #require(themeOnly.token(id: "size.body")).value,
              case .dimension(let second) = try #require(withPlatform.token(id: "size.body")).value
        else { return #expect(Bool(false), "size.body should be a dimension in both") }
        #expect(first == DimensionValue(value: 18, unit: .points))
        #expect(second == DimensionValue(value: 16, unit: .scaledPixels))
        #expect(try #require(withPlatform.token(id: "size.body")).provenance.platform == .android)
    }

    @Test("Resolving the same documents twice produces identical output, token order included")
    func deterministicResolution() throws {
        let first = try DesignFixtures.resolve(DesignFixtures.everyType)
        let second = try DesignFixtures.resolve(DesignFixtures.everyType)
        #expect(first == second)
        #expect(first.tokens.map(\.id) == first.tokens.map(\.id).sorted())
    }

    @Test("A complete resolution means every declared token resolved, and a partial one says how many did not")
    func outcomeDiscipline() throws {
        let complete = try DesignFixtures.resolve(DesignFixtures.everyType)
        #expect(complete.outcome == .complete)
        #expect(complete.outcome.establishesResolution)
        #expect(complete.tokens.count == complete.declaredCount)

        let partial = try DesignFixtures.resolve("""
        {"g": {"$type": "color", "ok": {"$value": "#FFFFFF"}, "bad": {"$value": "{g.nope}"}}}
        """)
        #expect(partial.outcome == .partial)
        #expect(!partial.outcome.establishesResolution)
        #expect(partial.tokens.count == 1)
    }

    @Test("A document with no token resolves to empty rather than to a pass")
    func emptyDocument() throws {
        let resolution = try DesignFixtures.resolve("{}")
        #expect(resolution.outcome == .empty)
        #expect(!resolution.outcome.establishesResolution)
    }

    @Test("More tokens than the declared ceiling is refused rather than resolved")
    func tokenCeiling() throws {
        var body: [String] = []
        for index in 0..<20 {
            body.append("\"t\(index)\": {\"$value\": \(index)}")
        }
        let resolution = try DesignFixtures.resolve(
            "{\"g\": {\"$type\": \"number\", \(body.joined(separator: ", "))}}",
            limits: ResolutionLimits(maximumTokens: 5)
        )
        #expect(resolution.outcome == .failed)
        #expect(resolution.tokens.isEmpty)
    }

    @Test("A string that is not a whole alias is a string, not a reference")
    func partialAliasIsNotAReference() throws {
        #expect(TokenResolver.referenceTarget("{a.b}") == "a.b")
        #expect(TokenResolver.referenceTarget("a.b") == nil)
        #expect(TokenResolver.referenceTarget("prefix {a.b}") == nil)
        #expect(TokenResolver.referenceTarget("{a}{b}") == nil)
        #expect(TokenResolver.referenceTarget("{}") == nil)
    }
}

@Suite("Design token resolution through composites")
struct DesignCompositeResolutionTests {
    /// The regression this suite exists for: an alias whose target is itself a
    /// composite used to come back with its slots unsubstituted, and a
    /// `fontFamily` slot accepts a string, so `"{family.text}"` type-checked as
    /// a font named after the alias.
    @Test("An alias to a composite token substitutes the composite's own slots too")
    func aliasToComposite() throws {
        let resolution = try DesignFixtures.resolve("""
        {
          "size": {"$type": "dimension", "body": {"$value": {"value": 17, "unit": "pt"}},
                   "zero": {"$value": {"value": 0, "unit": "pt"}}},
          "family": {"$type": "fontFamily", "text": {"$value": ["Inter", "system-ui"]}},
          "weight": {"$type": "fontWeight", "regular": {"$value": 400}},
          "ratio": {"$type": "number", "normal": {"$value": 1.4}},
          "base": {
            "$type": "typography",
            "body": {
              "$value": {
                "fontFamily": "{family.text}",
                "fontSize": "{size.body}",
                "fontWeight": "{weight.regular}",
                "letterSpacing": "{size.zero}",
                "lineHeight": "{ratio.normal}"
              }
            }
          },
          "alias": {"$type": "typography", "body": {"$value": "{base.body}"}}
        }
        """)
        #expect(resolution.outcome == .complete)
        guard case .typography(let typography) = try #require(resolution.token(id: "alias.body")).value else {
            return #expect(Bool(false), "alias.body should be typography")
        }
        #expect(typography.fontFamily == ["Inter", "system-ui"])
        #expect(typography.fontSize == DimensionValue(value: 17, unit: .points))
        #expect(typography.lineHeight == 1.4)
    }

    @Test("A reference chain lists each hop once")
    func chainHasNoDuplicates() throws {
        let resolution = try DesignFixtures.resolve("""
        {
          "a": {"$type": "color", "one": {"$value": "#010203"}},
          "b": {"$type": "color", "two": {"$value": "{a.one}"}},
          "c": {"$type": "color", "three": {"$value": "{b.two}"}},
          "d": {"$type": "color", "four": {"$value": "{c.three}"}}
        }
        """)
        let chain = try #require(resolution.token(id: "d.four")).referenceChain
        #expect(chain == ["c.three", "b.two", "a.one"])
        #expect(Set(chain).count == chain.count)
    }
}
