import ApexCore
import ApexReporting
import ApexVerification
import Foundation
import Testing

/// The adversary here is a pull request. Every string in an APEX report comes
/// out of the inspected project, and a Markdown report is routinely attached to
/// one, so a file somebody committed must not be able to put structure into it.
@Suite("Markdown safe output")
struct SafeTextTests {
    @Test("Inline metacharacters are escaped, so a path cannot become a link")
    func linkInjection() {
        let hostile = "`x`](http://example.invalid)"
        let escaped = SafeText.markdown(hostile)
        #expect(!escaped.contains("`x`"))
        #expect(escaped.contains("\\`"))
        // The URL's own characters survive; what matters is that no bracket in
        // the value is left able to open or close a link.
        #expect(escaped.contains("\\]"))
        #expect(!escaped.contains { $0 == "[" })
        #expect(SafeText.markdown("[click](http://example.invalid)") == "\\[click\\](http://example.invalid)")
    }

    @Test("A code fence cannot be opened or closed by project text")
    func codeFence() {
        let escaped = SafeText.markdown("```swift\nmaliciousCode()\n```")
        #expect(!escaped.contains("```"))
        #expect(!escaped.contains("\n"))
    }

    @Test("Raw HTML cannot be emitted")
    func embeddedMarkup() {
        let escaped = SafeText.markdown("<img src=x onerror=alert(1)><script>x</script>&amp;")
        #expect(!escaped.contains("<"))
        #expect(!escaped.contains(">"))
        #expect(escaped.contains("&lt;img"))
        #expect(escaped.contains("&lt;script&gt;"))
        // An ampersand the value carried is escaped too, or a value spelling
        // '&lt;' would render as '<'.
        #expect(escaped.hasSuffix("&amp;amp;"))
    }

    @Test("A pipe cannot add a table column")
    func tableInjection() {
        #expect(SafeText.markdown("a | b | c") == "a \\| b \\| c")
    }

    @Test("Control characters, separators, zero-width and bidi marks are removed")
    func controlCharacters() {
        let hostile = "a\u{0000}b\u{001B}[31mc\u{007F}d\u{0085}e\u{2028}f\u{200B}g\u{202E}h\u{FEFF}i"
        let escaped = SafeText.markdown(hostile)
        for scalar in escaped.unicodeScalars {
            #expect(!SafeText.isControl(scalar), Comment(rawValue: "U+\(String(scalar.value, radix: 16))"))
        }
        // The visible characters survive: this strips control, not content.
        #expect(escaped.contains("a"))
        #expect(escaped.contains("i"))
        #expect(!escaped.contains("\u{202E}"))
        #expect(!escaped.contains("\u{001B}"))
    }

    @Test("Newlines and tabs fold to spaces, so one value cannot become two rows")
    func lineFolding() {
        // A CRLF is one Swift character and folds to one space, not two.
        #expect(SafeText.markdown("one\ntwo\r\nthree\tfour") == "one two three four")
        #expect(SafeText.plain("one\ntwo") == "one two")
    }

    @Test("A backslash is escaped first, so an escape cannot be escaped away")
    func backslash() {
        #expect(SafeText.markdown("\\`code`") == "\\\\\\`code\\`")
    }

    @Test("Escaping is idempotent in the sense that matters: a second pass adds no structure")
    func noStructureAfterSecondPass() {
        let once = SafeText.markdown("**bold** | [link](x)")
        let twice = SafeText.markdown(once)
        #expect(!once.contains("**bold**"))
        #expect(!twice.contains("**bold**"))
    }

    @Test("Text APEX wrote is structure; a value interpolated into it is not")
    func interpolationBoundary() {
        let hostile = "a | b"
        let line: MarkdownLine = "| Project | \(hostile) |"
        #expect(line.text == "| Project | a \\| b |")

        // A number or an enumeration case cannot carry structure, so it is not
        // escaped and reads as written.
        let count: MarkdownLine = "| Findings | \(42) |"
        #expect(count.text == "| Findings | 42 |")

        // Structure a renderer builds on purpose has to ask for it.
        let deliberate: MarkdownLine = "| Status | \(raw: "**PASSED**") |"
        #expect(deliberate.text == "| Status | **PASSED** |")
    }

    @Test("An optional interpolation escapes its value and renders nothing when absent")
    func optionalInterpolation() {
        let present: String? = "a|b"
        let absent: String? = nil
        let one: MarkdownLine = "x\(present)y"
        let two: MarkdownLine = "x\(absent)y"
        #expect(one.text == "xa\\|by")
        #expect(two.text == "xy")
    }

    @Test("A document joins its lines and keeps their order")
    func document() {
        let lines: [MarkdownLine] = ["# Title", "", "body"]
        #expect(lines.joinedDocument() == "# Title\n\nbody")
    }

    @Test("The report renderer escapes a hostile project name")
    func renderersEscape() throws {
        // A real report built from a hostile project name, through the same
        // renderer `apex report --format markdown` uses. Nothing about this is
        // a unit test of SafeText: it is the boundary that matters.
        let hostile = "Evil`](http://example.invalid)<script>|x"
        let record = RunRecord(evidence: EvidenceBundle(
            runID: "00000000-0000-0000-0000-00000000000a",
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            projectName: hostile,
            projectRoot: "<project>",
            hostPlatform: "Linux",
            hostArchitecture: "x86_64",
            checks: [],
            inventory: InventorySummary(
                detectedKinds: ["swift_package"],
                productionSourceCount: 1,
                testSourceCount: 0,
                unclassifiedSourceCount: 0,
                manifestCount: 1,
                excludedDirectoryCount: 0,
                truncated: false
            ),
            capabilities: []
        ))
        let markdown = ReportRenderer(style: ReportRenderer.Style(color: false, verbose: true))
            .markdown(record)
        #expect(markdown.contains("Evil\\`\\]"))
        #expect(markdown.contains("&lt;script&gt;"))
        #expect(!markdown.contains("<script>"))
        // The value's trailing pipe is escaped, so it cannot add a column.
        #expect(markdown.contains("\\|x |"))
    }
}
