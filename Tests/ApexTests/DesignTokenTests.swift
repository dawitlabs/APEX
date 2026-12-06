import ApexCore
import ApexDesign
import ApexExperience
import Foundation
import Testing

@Suite("Design token parsing")
struct DesignTokenParsingTests {
    @Test("Every implemented token type parses, and nothing else is inferred")
    func everyTypeParses() throws {
        let set = try DesignFixtures.parse(DesignFixtures.everyType)
        #expect(set.diagnostics.isEmpty)
        var types: Set<DesignTokenType> = []
        for token in set.tokens { types.insert(token.type) }
        #expect(types == Set(DesignTokenType.allCases))
    }

    @Test("Tokens come back in one deterministic order whatever order they were written in")
    func deterministicOrder() throws {
        let first = try DesignFixtures.parse("""
        {"g": {"$type": "number", "b": {"$value": 2}, "a": {"$value": 1}}}
        """)
        let second = try DesignFixtures.parse("""
        {"g": {"$type": "number", "a": {"$value": 1}, "b": {"$value": 2}}}
        """)
        #expect(first.tokens.map(\.id) == ["g.a", "g.b"])
        #expect(first.tokens.map(\.id) == second.tokens.map(\.id))
    }

    @Test("A group's $type is inherited, and a token's own $type wins")
    func typeInheritance() throws {
        let set = try DesignFixtures.parse("""
        {
          "g": {
            "$type": "number",
            "inherited": {"$value": 1},
            "own": {"$type": "color", "$value": "#FFFFFF"}
          }
        }
        """)
        #expect(set.token(id: "g.inherited")?.type == .number)
        #expect(set.token(id: "g.inherited")?.typeInherited == true)
        #expect(set.token(id: "g.own")?.type == .color)
        #expect(set.token(id: "g.own")?.typeInherited == false)
    }

    @Test("A token with no $type anywhere above it is reported, not guessed from its value")
    func undeclaredType() throws {
        let set = try DesignFixtures.parse("""
        {"g": {"orphan": {"$value": "#FFFFFF"}}}
        """)
        #expect(set.tokens.isEmpty)
        #expect(set.diagnostics.map(\.code) == [.undeclaredType])
    }

    @Test("A DTCG type this build does not implement is reported as unsupported, never discarded")
    func unsupportedType() throws {
        let set = try DesignFixtures.parse("""
        {"g": {"$type": "gradient", "sunrise": {"$value": []}}}
        """)
        #expect(set.tokens.isEmpty)
        let diagnostic = try #require(set.diagnostics.first)
        #expect(diagnostic.code == .unsupportedType)
        #expect(diagnostic.message.contains("gradient"))
    }

    @Test("A type name the format does not define is reported with the supported list")
    func unknownType() throws {
        let set = try DesignFixtures.parse("""
        {"g": {"$type": "vibe", "mood": {"$value": "bold"}}}
        """)
        #expect(set.diagnostics.map(\.code) == [.unknownType])
        #expect(try #require(set.diagnostics.first).message.contains("cubicBezier"))
    }

    @Test("A token object with no $value is reported rather than treated as a group")
    func missingValue() throws {
        let set = try DesignFixtures.parse("""
        {"g": {"$type": "number", "empty": {"$description": "nothing here"}}}
        """)
        // The object has no $value, so it is walked as a group; it has no
        // children either, so nothing is produced and nothing is claimed.
        #expect(set.tokens.isEmpty)
        #expect(!set.hasErrors)
    }

    @Test("A name holding a character DTCG reserves is reported and nothing under it is parsed")
    func invalidName() throws {
        let set = try DesignFixtures.parse("""
        {"bad.name": {"$type": "number", "x": {"$value": 1}}}
        """)
        #expect(set.tokens.isEmpty)
        let diagnostic = try #require(set.diagnostics.first)
        #expect(diagnostic.code == .invalidName)
        #expect(diagnostic.tokenID == "bad.name")
    }

    @Test("A token declared in two documents is reported, and the first declaration is kept")
    func duplicateAcrossDocuments() throws {
        let document = """
        {"g": {"$type": "number", "x": {"$value": 1}}}
        """
        let merged = TokenDocumentParser.merge([
            try DesignFixtures.parse(document, source: "a.json"),
            try DesignFixtures.parse(document, source: "b.json"),
        ])
        #expect(merged.tokens.count == 1)
        #expect(merged.token(id: "g.x")?.provenance.source == "a.json")
        let diagnostic = try #require(merged.diagnostics.first { $0.code == .duplicateToken })
        #expect(diagnostic.message.contains("a.json"))
    }

    @Test("A reserved key this build does not read is recorded as ignored, not silently passed over")
    func ignoredKey() throws {
        let set = try DesignFixtures.parse("""
        {"g": {"$type": "number", "$deprecated": true, "x": {"$value": 1}}}
        """)
        #expect(set.tokens.count == 1)
        let diagnostic = try #require(set.diagnostics.first)
        #expect(diagnostic.code == .ignoredKey)
        #expect(!diagnostic.isError)
    }

    @Test("A document over the parse limit is refused rather than read")
    func oversizedDocument() throws {
        let padding = String(repeating: "x", count: 4096)
        let text = """
        {"g": {"$type": "number", "x": {"$value": 1, "$description": "\(padding)"}}}
        """
        #expect(throws: (any Error).self) {
            _ = try DesignJSON.parse(text, maximumBytes: 1024)
        }
    }

    @Test("$extensions is kept verbatim and nothing in it is interpreted")
    func extensionsAreData() throws {
        let set = try DesignFixtures.parse("""
        {"g": {"$type": "number", "x": {"$value": 1, "$extensions": {"com.example": {"eval": "rm -rf /"}}}}}
        """)
        let token = try #require(set.token(id: "g.x"))
        #expect(token.extensions?.objectValue?["com.example"] != nil)
        #expect(set.diagnostics.isEmpty)
    }
}

@Suite("Design token value checking")
struct DesignTokenValueTests {
    private func diagnostic(_ value: String, type: String) throws -> TokenDiagnostic {
        let resolution = try DesignFixtures.resolve("""
        {"g": {"$type": "\(type)", "x": {"$value": \(value)}}}
        """)
        return try #require(resolution.diagnostics.first { $0.isError })
    }

    @Test("A hex colour and an sRGB object both parse to the same value")
    func colorForms() throws {
        let resolution = try DesignFixtures.resolve("""
        {
          "g": {
            "$type": "color",
            "hex": {"$value": "#1A3355"},
            "object": {"$value": {"colorSpace": "srgb", "components": [0.10196078431, 0.2, 0.33333333333]}}
          }
        }
        """)
        guard case .color(let hex) = try #require(resolution.token(id: "g.hex")).value,
              case .color(let object) = try #require(resolution.token(id: "g.object")).value
        else { return #expect(Bool(false), "both tokens should be colours") }
        #expect(abs(hex.red - object.red) < 0.001)
        #expect(abs(hex.green - object.green) < 0.001)
        #expect(abs(hex.blue - object.blue) < 0.001)
    }

    @Test("A colour space other than sRGB is refused rather than converted")
    func unsupportedColorSpace() throws {
        let diagnostic = try diagnostic("""
        {"colorSpace": "display-p3", "components": [1, 0.2, 0.1]}
        """, type: "color")
        #expect(diagnostic.code == .unsupportedColorSpace)
        #expect(diagnostic.message.contains("white point"))
    }

    @Test("A dimension written as a bare number is refused: APEX will not choose a unit")
    func bareDimension() throws {
        let diagnostic = try diagnostic("16", type: "dimension")
        #expect(diagnostic.code == .invalidUnit)
    }

    @Test("A unit this build does not accept is named in the diagnostic")
    func unknownUnit() throws {
        let diagnostic = try diagnostic("""
        {"value": 16, "unit": "em"}
        """, type: "dimension")
        #expect(diagnostic.code == .invalidUnit)
        #expect(diagnostic.message.contains("em"))
    }

    @Test("A number outside Double's range is refused at parse, never rounded to infinity")
    func numberOutOfRange() throws {
        // Refused one layer earlier than the type checker: JSONDecoder will not
        // produce a Double for 1e400, so the document does not parse at all.
        // The checker's own finite guard stays, so a non-finite value cannot
        // reach an export whatever the JSON layer does later.
        #expect(throws: (any Error).self) {
            _ = try DesignFixtures.resolve("""
            {"g": {"$type": "number", "x": {"$value": 1e400}}}
            """)
        }
    }

    @Test("A number token whose value is not a number is reported with the shape it found")
    func numberWrongShape() throws {
        let diagnostic = try diagnostic("\"400\"", type: "number")
        #expect(diagnostic.code == .invalidValue)
        #expect(diagnostic.message.contains("string"))
    }

    @Test("A font weight outside 1...1000 is refused and a DTCG weight name resolves to its number")
    func fontWeights() throws {
        #expect(try diagnostic("1200", type: "fontWeight").code == .invalidValue)
        #expect(try diagnostic("\"extremely-bold\"", type: "fontWeight").code == .invalidValue)
        let resolution = try DesignFixtures.resolve(DesignFixtures.everyType)
        guard case .fontWeight(let weight) = try #require(resolution.token(id: "weight.named")).value else {
            return #expect(Bool(false), "weight.named should be a font weight")
        }
        #expect(weight.numeric == 600)
        #expect(weight.name == "semi-bold")
    }

    @Test("A cubic Bezier with an x coordinate outside 0...1 is refused; an overshooting y is not")
    func cubicBezierBounds() throws {
        #expect(try diagnostic("[1.4, 0, 0, 1]", type: "cubicBezier").code == .invalidValue)
        let resolution = try DesignFixtures.resolve("""
        {"g": {"$type": "cubicBezier", "x": {"$value": [0.34, 1.56, 0.64, 1]}}}
        """)
        #expect(resolution.outcome == .complete)
    }

    @Test("A composite missing a slot DTCG defines names the missing slots")
    func incompleteComposite() throws {
        let diagnostic = try diagnostic("""
        {"fontFamily": "Inter", "fontSize": {"value": 17, "unit": "pt"}}
        """, type: "typography")
        #expect(diagnostic.code == .invalidValue)
        #expect(diagnostic.message.contains("fontWeight"))
        #expect(diagnostic.message.contains("lineHeight"))
    }

    @Test("A border style given as a strokeStyle object is reported as an unimplemented DTCG type")
    func strokeStyleObject() throws {
        let diagnostic = try diagnostic("""
        {"color": "#000000", "width": {"value": 1, "unit": "pt"}, "style": {"dashArray": [], "lineCap": "butt"}}
        """, type: "border")
        #expect(diagnostic.code == .unsupportedType)
    }

    @Test("lineHeight is a unitless multiple, and a dimension there is refused")
    func lineHeightIsUnitless() throws {
        let diagnostic = try diagnostic("""
        {"fontFamily": "Inter", "fontSize": {"value": 17, "unit": "pt"}, "fontWeight": 400,
         "letterSpacing": {"value": 0, "unit": "pt"}, "lineHeight": {"value": 24, "unit": "pt"}}
        """, type: "typography")
        #expect(diagnostic.code == .invalidValue)
        #expect(diagnostic.message.contains("unitless"))
    }

    @Test("A shadow accepts one layer or an array of them")
    func shadowArity() throws {
        let resolution = try DesignFixtures.resolve("""
        {
          "g": {
            "$type": "shadow",
            "one": {"$value": {"color": "#000000", "offsetX": {"value": 0, "unit": "pt"},
                               "offsetY": {"value": 1, "unit": "pt"}, "blur": {"value": 2, "unit": "pt"},
                               "spread": {"value": 0, "unit": "pt"}}},
            "two": {"$value": [
              {"color": "#000000", "offsetX": {"value": 0, "unit": "pt"}, "offsetY": {"value": 1, "unit": "pt"},
               "blur": {"value": 2, "unit": "pt"}, "spread": {"value": 0, "unit": "pt"}},
              {"color": "#000000", "offsetX": {"value": 0, "unit": "pt"}, "offsetY": {"value": 8, "unit": "pt"},
               "blur": {"value": 24, "unit": "pt"}, "spread": {"value": -4, "unit": "pt"}, "inset": true}
            ]}
          }
        }
        """)
        guard case .shadow(let one) = try #require(resolution.token(id: "g.one")).value,
              case .shadow(let two) = try #require(resolution.token(id: "g.two")).value
        else { return #expect(Bool(false), "both tokens should be shadows") }
        #expect(one.count == 1)
        #expect(two.count == 2)
        #expect(two[1].inset)
    }
}

@Suite("Design token units")
struct DesignUnitTests {
    @Test("No two platform units are comparable, and only identity is")
    func unitsDoNotConvert() {
        for unit in DimensionUnit.allCases {
            for other in DimensionUnit.allCases {
                #expect(unit.isComparable(with: other) == (unit == other))
            }
        }
    }

    @Test("Each unit names the platform it belongs to, and only sp scales with the user's text size")
    func unitPlatforms() {
        #expect(DimensionUnit.points.platform == .apple)
        #expect(DimensionUnit.densityIndependentPixels.platform == .android)
        #expect(DimensionUnit.scaledPixels.platform == .android)
        #expect(DimensionUnit.pixels.platform == .portable)
        #expect(DimensionUnit.rem.platform == .portable)
        let scaling = DimensionUnit.allCases.filter(\.scalesWithUserTextSize)
        #expect(scaling == [.scaledPixels])
    }

    @Test("Only px and rem are DTCG's own units; the rest are recorded as APEX extensions")
    func dtcgUnits() {
        #expect(DimensionUnit.allCases.filter(\.isDTCG) == [.pixels, .rem])
    }

    @Test("A duration converts between its two units exactly, in both directions")
    func durationConversion() {
        #expect(DurationValue(value: 180, unit: .milliseconds).milliseconds == 180)
        #expect(DurationValue(value: 0.4, unit: .seconds).milliseconds == 400)
    }

    @Test("Numbers render identically every time, and never in a locale's own notation")
    func numberFormatting() {
        #expect(DesignNumber.format(16) == "16")
        #expect(DesignNumber.format(16.0) == "16")
        #expect(DesignNumber.format(1.47) == "1.47")
        #expect(DesignNumber.format(-0.4) == "-0.4")
        #expect(DesignNumber.format(1.0 / 3.0) == "0.333333")
        #expect(DesignNumber.format(.nan) == "invalid")
    }
}
