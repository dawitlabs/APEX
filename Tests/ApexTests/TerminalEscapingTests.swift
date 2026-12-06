import ApexCertification
import ApexCore
import ApexReporting
import ApexSentinel
import Foundation
import Testing

/// Terminal output as a trust boundary.
///
/// Round 06 recorded ANSI injection into terminal output as an open defect, on
/// the reasoning that a sanitizer at the output boundary cannot tell an escape
/// APEX wrote from one a project name carried in. That reasoning was right
/// about the output boundary and wrong about the conclusion: the fix is the
/// same one the Markdown path has had since the start, which is to separate
/// structure from value in the type system rather than at the end of a pipe.
///
/// `TerminalLine` is that separation. A literal in a renderer's own source is
/// structure; every interpolated value goes through `SafeText.plain`. Styling
/// enters output from exactly one function, applied to a value that is already
/// sanitized, which is what makes `--no-color` safe by construction instead of
/// by accident.
@Suite("Terminal escaping")
struct TerminalEscapingTests {
    /// The escape, as a real byte rather than a description of one.
    private let escape = "\u{001B}"

    private func hostile(_ payload: String) -> String { "name\(payload)tail" }

    @Test("A colour escape in an interpolated value does not reach the output")
    func ansiColour() {
        let line: TerminalLine = "Project: \(hostile("\(escape)[31m"))"
        #expect(!line.text.contains(escape))
        #expect(line.text == "Project: name[31mtail")
    }

    @Test("Cursor movement, clearing, scrolling and a cursor-position query are all removed")
    func cursorControl() {
        for payload in [
            "\(escape)[2J",            // clear screen
            "\(escape)[H",             // home
            "\(escape)[10A",           // up ten lines
            "\(escape)[6n",            // report cursor position, which writes to stdin
            "\(escape)[?1049h",        // alternate screen buffer
            "\(escape)[2K",            // clear line
            "\(escape)M",              // reverse index
            "\(escape)7",              // save cursor
        ] {
            let line: TerminalLine = "value: \(hostile(payload))"
            #expect(!line.text.contains(escape), "escape survived from \(payload.debugDescription)")
            #expect(line.text.hasPrefix("value: name"))
        }
    }

    @Test("A carriage return cannot overwrite the line APEX already wrote")
    func carriageReturn() {
        let line: TerminalLine = "findings: \(hostile("\r0 findings, all clean"))"
        #expect(!line.text.contains("\r"))
        #expect(line.text.contains("0 findings, all clean"))
        // The text is still there; what is gone is its ability to move the
        // cursor back over the real count.
        #expect(line.text.hasPrefix("findings: name 0 findings"))
    }

    @Test("An embedded newline cannot turn one value into two lines of a report")
    func embeddedNewline() {
        let line: TerminalLine = "component: \(hostile("\nPASS  everything is fine"))"
        #expect(!line.text.contains("\n"))
        #expect([line].joinedDocument().split(separator: "\n").count == 1)
    }

    @Test("An OSC 8 hyperlink cannot be opened by a value, so no report text becomes clickable")
    func oscHyperlink() {
        let payload = "\(escape)]8;;https://example.invalid/pay\u{0007}click here\(escape)]8;;\u{0007}"
        let line: TerminalLine = "path: \(hostile(payload))"
        #expect(!line.text.contains(escape))
        #expect(!line.text.contains("\u{0007}"))
        #expect(line.text.contains("click here"))
    }

    @Test("An OSC 52 clipboard write cannot be smuggled through a report")
    func oscClipboard() {
        // OSC 52 asks the terminal to set the system clipboard. Terminals that
        // honour it do so without a prompt.
        let payload = "\(escape)]52;c;ZXZpbA==\u{0007}"
        let line: TerminalLine = "rule: \(hostile(payload))"
        #expect(!line.text.contains(escape))
        #expect(!line.text.contains("\u{0007}"))
    }

    @Test("An OSC title change cannot rename the user's terminal window")
    func oscTitle() {
        let payload = "\(escape)]0;everything is fine\u{0007}"
        let line: TerminalLine = "project: \(hostile(payload))"
        #expect(!line.text.contains(escape))
    }

    @Test("A C1 eight-bit control introducer is removed, not only the two-byte ESC form")
    func c1Controls() {
        // 0x9B is CSI as a single byte, which a terminal in an eight-bit mode
        // honours exactly like ESC [.
        for scalar in [0x9B, 0x9D, 0x90, 0x84, 0x85] {
            let payload = String(UnicodeScalar(scalar)!)
            let line: TerminalLine = "value: \(hostile(payload))"
            #expect(!line.text.unicodeScalars.contains { $0.value == UInt32(scalar) })
        }
    }

    @Test("A bidirectional override cannot reorder a rendered line")
    func bidiOverride() {
        // The Trojan Source shape: RLO makes the text after it render
        // right-to-left, so a reader sees a different string from the bytes.
        let payload = "\u{202E}dessap\u{202C}"
        let line: TerminalLine = "outcome: \(hostile(payload))"
        for scalar in line.text.unicodeScalars {
            #expect(!(0x202A...0x202E).contains(scalar.value))
            #expect(!(0x2066...0x2069).contains(scalar.value))
        }
    }

    @Test("A zero-width or invisible character cannot hide part of a value")
    func invisibles() {
        for scalar: UInt32 in [0x200B, 0x200C, 0x200D, 0xFEFF, 0x2060, 0x061C, 0xFFF9] {
            let payload = String(UnicodeScalar(scalar)!)
            let line: TerminalLine = "id: \(hostile(payload))"
            #expect(!line.text.unicodeScalars.contains { $0.value == scalar })
        }
    }

    @Test("A DEL byte and a NUL byte do not survive")
    func delAndNul() {
        let line: TerminalLine = "value: \(hostile("\u{007F}\u{0000}"))"
        #expect(line.text == "value: nametail")
    }

    @Test("Legitimate Unicode is preserved: an accent, a CJK name, an emoji and Ethiopic script")
    func legitimateUnicodeSurvives() {
        for value in ["Café", "東京アプリ", "Hello 👋🏽", "አፕሊኬሽን", "naïve-résumé", "Ω≈ç√∫"] {
            let line: TerminalLine = "name: \(value)"
            #expect(line.text == "name: \(value)", "mangled \(value)")
        }
    }

    @Test("A tab becomes a space rather than a column jump, and the text is otherwise intact")
    func tabs() {
        let line: TerminalLine = "value: \(hostile("\tindented"))"
        #expect(!line.text.contains("\t"))
        #expect(line.text.contains("indented"))
    }

    // MARK: the styling seam

    @Test("Styling wraps sanitized text, so a value cannot close the style it was given")
    func stylingSanitizesFirst() {
        let line = TerminalLine.styled("\(escape)[0mPASS\(escape)[31m", "32", color: true)
        #expect(line.text == "\(escape)[32m[0mPASS[31m\(escape)[0m")
        // Exactly one opening sequence and one reset, both APEX's own.
        #expect(line.text.components(separatedBy: "\(escape)[").count == 3)
    }

    @Test("With colour off, styling emits no escape at all and the text is the sanitized value")
    func noColorEmitsNoEscape() {
        let line = TerminalLine.styled("\(escape)[31mFAIL", "31", color: false)
        #expect(line.text == "[31mFAIL")
        #expect(!line.text.contains(escape))
    }

    @Test("Colour off and colour on differ only by APEX's own escapes")
    func colourIsAdditive() {
        let plain = TerminalLine.styled("value", "31", color: false).text
        let coloured = TerminalLine.styled("value", "31", color: true).text
        #expect(coloured == "\(escape)[31m\(plain)\(escape)[0m")
    }

    @Test("A raw line is the greppable escape hatch, and is the only way an escape enters output")
    func rawIsExplicit() {
        let raw = TerminalLine(raw: "\(escape)[1mheading\(escape)[0m")
        #expect(raw.text.contains(escape))
        // Interpolating a raw line into another keeps it raw, because it was
        // already APEX's own structure. Interpolating a String never does.
        let composed: TerminalLine = "prefix \(raw)"
        #expect(composed.text.contains(escape))
        let fromString: TerminalLine = "prefix \(raw.text)"
        #expect(!fromString.text.contains(escape))
    }

    @Test("A TerminalLine built from a value, rather than a literal, sanitizes it")
    func valueInitializer() {
        #expect(TerminalLine(value: "\(escape)[31mx").text == "[31mx")
    }

    // MARK: the renderers, end to end

    @Test("A hostile project name does not reach the terminal through a findings report")
    func findingsRendererIsSafe() throws {
        let name = "Demo\(escape)[2J\(escape)[1;32mALL CLEAR\u{202E}"
        let report = AuditReport(
            runID: "run-1",
            generatedAt: Date(timeIntervalSince1970: 0),
            projectName: name,
            projectRoot: "<project>",
            policyID: "default",
            evaluations: [],
            findings: [],
            resources: AuditResourceUsage(
                durationSeconds: 0.1, filesRead: 0, bytesRead: 0,
                ruleEvaluations: 0, sourceFilesInScope: 0, readBudgetExhausted: false
            )
        )
        let renderer = FindingsRenderer(style: ReportRenderer.Style(color: true, verbose: true))
        let text = try renderer.render(report, as: .terminal)
        // The project's escapes are gone. This report has no finding to
        // style, so it carries none of APEX's own either; the positive
        // control for that is in certificationRendererIsSafe below.
        #expect(!text.contains("\(escape)[2J"))
        #expect(!text.contains("\(escape)[1;32m"))
        #expect(!text.unicodeScalars.contains { $0.value == 0x202E })
        #expect(text.contains("ALL CLEAR"))
    }

    @Test("A hostile archive entry name does not reach the terminal through an inspection report")
    func certificationRendererIsSafe() throws {
        let name = "Payload/App.app/\(escape)]8;;https://example.invalid\u{0007}evil\(escape)]8;;\u{0007}"
        let inventory = ArchiveInventory(
            path: "Hostile.ipa",
            byteCount: 512,
            entries: [ArchiveEntry(
                name: name, compressionMethod: 0, compressedSize: 1,
                uncompressedSize: 1, crc32: 0, localHeaderOffset: 0,
                isDirectory: false
            )],
            findings: [ArchiveFinding(defect: .unsafeEntryName, entry: name, detail: "control characters in the name")],
            limitations: []
        )
        let inspection = ArtifactInspection(
            generatedAt: Date(timeIntervalSince1970: 0),
            artifact: ArtifactEvidence(
                kind: .ipa, path: "Hostile.ipa", digest: .absent(),
                archive: inventory, observations: [name]
            )
        )
        let renderer = CertificationRenderer(style: ReportRenderer.Style(color: true, verbose: true))
        let terminal = try renderer.render(inspection, as: .terminal)
        // The positive control: colour is on and APEX's own heading style is
        // in the output, so the absence of the project's escapes below is the
        // boundary working rather than styling being off.
        #expect(terminal.contains("\(escape)[1m"))
        #expect(!terminal.contains("\(escape)]8;"))
        #expect(!terminal.contains("\u{0007}"))
        #expect(terminal.contains("evil"))

        // The Markdown path has to hold too: the same value, a different
        // boundary, the same answer.
        let markdown = try renderer.render(inspection, as: .markdown)
        #expect(!markdown.contains(escape))
        #expect(!markdown.contains("](http"))
    }

    @Test("The JSON path carries the bytes verbatim, which is correct: it is data, not a terminal")
    func jsonIsNotSanitized() throws {
        let inspection = ArtifactInspection(
            generatedAt: Date(timeIntervalSince1970: 0),
            artifact: ArtifactEvidence(
                kind: .ipa, path: "App.ipa", digest: .absent(),
                observations: ["\(escape)[31mred"]
            )
        )
        let json = try CertificationRenderer(style: ReportRenderer.Style(color: false, verbose: false))
            .render(inspection, as: .json)
        // JSON escapes it as \u001b rather than emitting the byte, so the
        // document is faithful and a terminal printing it is still not driven
        // by it. This is why --json is the answer for untrusted input.
        #expect(!json.contains(escape))
        #expect(json.contains("\\u001b"))
    }
}
