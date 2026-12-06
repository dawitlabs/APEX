import ApexCore
import ApexVerification
import Foundation
import Testing

/// The XML reader exists because a test report is attacker-adjacent input: it
/// is written by whatever build the project chose to run. These tests are the
/// evidence that it refuses the dangerous constructs rather than merely
/// surviving them.
@Suite("Bounded XML reading")
struct XMLReaderTests {
    private func parse(_ text: String, limits: XMLReaderLimits = XMLReaderLimits()) throws -> XMLNode {
        try XMLReader.parse(Data(text.utf8), limits: limits)
    }

    @Test("A simple document parses into elements, attributes and text")
    func parsesASimpleDocument() throws {
        let root = try parse("""
        <?xml version="1.0" encoding="UTF-8"?>
        <testsuite name="A" tests="2">
          <testcase name="one" time="0.5"/>
          <testcase name="two">text</testcase>
        </testsuite>
        """)
        #expect(root.name == "testsuite")
        #expect(root.attribute("name") == "A")
        #expect(root.integer("tests") == 2)
        #expect(root.children(named: "testcase").count == 2)
        #expect(root.children(named: "testcase").first?.double("time") == 0.5)
        #expect(root.children(named: "testcase").last?.text == "text")
    }

    @Test("A DOCTYPE with no internal subset is stepped over, because nothing in it is resolved")
    func skipsPlainDoctype() throws {
        // Every XML property list Apple's tools write opens with exactly this
        // declaration. Refusing it, which this reader used to do, meant
        // refusing every real Info.plist, .entitlements and .xcprivacy
        // document; no fixture carried the line, so nothing caught it until an
        // artifact built by Xcode was read.
        let root = try parse("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <testsuite name="A"/>
        """)
        #expect(root.name == "testsuite")
        #expect(root.attributes["name"] == "A")
        #expect(try parse("<!DOCTYPE testsuite><testsuite name=\"A\"/>").name == "testsuite")
    }

    @Test("A DOCTYPE opening an internal subset is still refused: that is where an entity would be declared")
    func refusesInternalSubset() {
        for document in [
            "<!DOCTYPE testsuite [<!ENTITY x SYSTEM \"file:///etc/passwd\">]><testsuite/>",
            "<!DOCTYPE testsuite [<!ENTITY a \"aaaa\">]><testsuite/>",
            "<!DOCTYPE testsuite SYSTEM \"local.dtd\" [<!ELEMENT testsuite ANY>]><testsuite/>",
        ] {
            #expect(throws: XMLReaderError.doctypeRefused, "accepted \(document)") {
                try parse(document)
            }
        }
    }

    @Test("A '>' inside the DOCTYPE's quoted identifier does not end the declaration early")
    func doctypeQuoting() throws {
        let root = try parse("<!DOCTYPE plist PUBLIC \"a>b\" \"c>d\"><testsuite name=\"A\"/>")
        #expect(root.name == "testsuite")
        // And an unterminated declaration is malformed rather than silently
        // swallowing the document.
        #expect(throws: XMLReaderError.self) {
            try parse("<!DOCTYPE plist PUBLIC \"unterminated")
        }
    }

    @Test("An entity reference in the body is still refused, DOCTYPE or no DOCTYPE")
    func refusesEntityReference() {
        #expect(throws: XMLReaderError.self) {
            try parse("<!DOCTYPE t><t>&secret;</t>")
        }
    }

    @Test("An external entity cannot be used to read a host file")
    func refusesExternalEntities() throws {
        let url = Repository.fixtures
            .appendingPathComponent("JUnitReports/external-entity.xml")
        #expect(throws: XMLReaderError.self) {
            try XMLReader.parse(contentsOf: url)
        }
        // The refusal must come before any file read, so nothing from the host
        // can reach the parsed tree even if the refusal were bypassed.
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("file:///etc/passwd"), "the fixture must still carry the attack")
    }

    @Test("A nested entity definition is refused before it can expand")
    func refusesEntityExpansion() {
        let url = Repository.fixtures
            .appendingPathComponent("JUnitReports/entity-expansion.xml")
        #expect(throws: XMLReaderError.self) {
            try XMLReader.parse(contentsOf: url)
        }
    }

    @Test("An undeclared entity reference is refused rather than dropped")
    func refusesUnknownEntity() {
        #expect(throws: XMLReaderError.self) {
            try parse("<testsuite name=\"A\">&secret;</testsuite>")
        }
    }

    @Test("Only the five predefined entities and numeric character references resolve")
    func resolvesPredefinedEntities() throws {
        let root = try parse("<t>&lt;&gt;&amp;&quot;&apos;&#65;&#x42;</t>")
        #expect(root.text == "<>&\"'AB")
    }

    @Test("CDATA is taken literally, markup inside it and all")
    func readsCDATA() throws {
        let root = try parse("<t><![CDATA[<not-an-element> & co]]></t>")
        #expect(root.text == "<not-an-element> & co")
    }

    @Test("Comments and processing instructions are skipped")
    func skipsCommentsAndInstructions() throws {
        let root = try parse("<?xml version=\"1.0\"?><!-- a note --><t><?target data?>x</t>")
        #expect(root.name == "t")
        #expect(root.text == "x")
    }

    @Test("A document larger than the limit is refused without being read")
    func refusesOversizeDocuments() {
        var limits = XMLReaderLimits()
        limits.maximumBytes = 32
        #expect(throws: XMLReaderError.self) {
            try parse("<t>" + String(repeating: "x", count: 64) + "</t>", limits: limits)
        }
    }

    @Test("Nesting deeper than the limit is refused")
    func refusesDeepNesting() {
        var limits = XMLReaderLimits()
        limits.maximumDepth = 4
        let deep = String(repeating: "<a>", count: 10) + String(repeating: "</a>", count: 10)
        #expect(throws: XMLReaderError.self) {
            try parse(deep, limits: limits)
        }
    }

    @Test("More elements than the limit are refused")
    func refusesTooManyElements() {
        var limits = XMLReaderLimits()
        limits.maximumElements = 5
        let wide = "<t>" + String(repeating: "<a/>", count: 20) + "</t>"
        #expect(throws: XMLReaderError.self) {
            try parse(wide, limits: limits)
        }
    }

    @Test("A truncated document is refused, not partially believed")
    func refusesTruncatedDocuments() throws {
        let url = Repository.fixtures.appendingPathComponent("JUnitReports/malformed.xml")
        #expect(throws: XMLReaderError.self) {
            try XMLReader.parse(contentsOf: url)
        }
    }

    @Test("A mismatched closing tag is refused")
    func refusesMismatchedTags() {
        #expect(throws: XMLReaderError.self) {
            try parse("<a><b></a></b>")
        }
    }

    @Test("Content after the root element is refused")
    func refusesTrailingContent() {
        #expect(throws: XMLReaderError.self) {
            try parse("<a/><b/>")
        }
    }

    @Test("Every reader error explains itself in a sentence a reader can act on")
    func errorsAreDescribed() {
        let errors: [XMLReaderError] = [
            .tooLarge(bytes: 1, limit: 0),
            .notUTF8,
            .doctypeRefused,
            .markupDeclarationRefused("ENTITY"),
            .unsupportedEntityReference("x"),
            .tooDeep(limit: 1),
            .tooManyElements(limit: 1),
            .tooManyAttributes(element: "testsuite", limit: 1),
            .textTooLong(element: "failure", limit: 1),
            .malformed(reason: "x"),
            .trailingContent,
        ]
        for error in errors {
            #expect(error.description.isEmpty == false)
            #expect(error.description.count > 10, "\(error)")
        }
    }
}
