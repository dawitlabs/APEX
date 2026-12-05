import ApexSentinel
import Foundation
import Testing

@Suite("Source lexing")
struct SourceLexerTests {
    @Test("A line comment is removed from the code view and kept in raw")
    func lineComment() {
        let lines = SourceLexer(language: .swift).codeLines(of: "let a = 1 // import Database")
        #expect(lines.count == 1)
        #expect(!lines[0].code.contains("import"))
        #expect(lines[0].code.hasPrefix("let a = 1 "))
        #expect(lines[0].raw.contains("import Database"))
    }

    @Test("A block comment spanning lines hides everything inside it")
    func blockComment() {
        let source = """
        let a = 1
        /* import Database
           import Network */
        let b = 2
        """
        let lines = SourceLexer(language: .swift).codeLines(of: source)
        #expect(lines[1].code.trimmingCharacters(in: .whitespaces).isEmpty)
        #expect(lines[2].code.trimmingCharacters(in: .whitespaces).isEmpty)
        #expect(lines[3].code == "let b = 2")
    }

    /// Swift nests block comments and Kotlin does too, so a naive scan for the
    /// first `*/` reopens code that is still commented.
    @Test("Nested block comments close at the outermost delimiter")
    func nestedBlockComment() {
        let source = """
        /* outer /* inner */ import Database */
        let real = 1
        """
        let lines = SourceLexer(language: .swift).codeLines(of: source)
        #expect(!lines[0].code.contains("import Database"))
        #expect(lines[1].code == "let real = 1")
    }

    @Test("A string literal is kept in the strings view and dropped from code")
    func stringLiteral() {
        let lines = SourceLexer(language: .swift).codeLines(of: #"let url = "http://example.com""#)
        #expect(!lines[0].code.contains("http://example.com"))
        #expect(lines[0].codeAndStrings.contains("http://example.com"))
    }

    @Test("An escaped quote does not end a string")
    func escapedQuote() {
        let lines = SourceLexer(language: .swift).codeLines(of: #"let a = "he said \"import Database\"" ; let b = 2"#)
        #expect(!lines[0].code.contains("import Database"))
        #expect(lines[0].code.contains("let b = 2"))
    }

    /// In a raw string a backslash is literal, so the escape rule must be off.
    @Test("A Swift raw string ends only at a matching delimiter")
    func rawString() {
        let lines = SourceLexer(language: .swift).codeLines(of: ##"let a = #"a \" still inside"# ; let b = 2"##)
        #expect(!lines[0].code.contains("still inside"))
        #expect(lines[0].code.contains("let b = 2"))
    }

    @Test("A multiline string hides its contents across lines")
    func multilineString() {
        let source = "let text = \"\"\"\nimport Database\n\"\"\"\nlet after = 1"
        let lines = SourceLexer(language: .swift).codeLines(of: source)
        #expect(!lines[1].code.contains("import Database"))
        #expect(lines[3].code == "let after = 1")
    }

    /// `'/'` is a character literal in Kotlin and Java; read as a string
    /// opener it would swallow the rest of the file.
    @Test("A Kotlin character literal does not open a string")
    func kotlinCharacterLiteral() {
        let lines = SourceLexer(language: .kotlin).codeLines(of: "val slash = '/' ; val n = 1")
        #expect(lines[0].code.contains("val n = 1"))
    }

    @Test("Columns are preserved where a comment was removed")
    func columnsPreserved() {
        let raw = "import Database // why"
        let lines = SourceLexer(language: .swift).codeLines(of: raw)
        #expect(lines[0].code.hasPrefix("import Database"))
        #expect(lines[0].code.count == raw.count, "removed content is blanked in place, so every column still lines up")
        #expect(!lines[0].code.contains("why"))
    }

    @Test("An unterminated string ends at the line, not at the file")
    func unterminatedString() {
        let source = "let a = \"oops\nlet b = 2"
        let lines = SourceLexer(language: .swift).codeLines(of: source)
        #expect(lines[1].code == "let b = 2")
    }

    @Test("Line numbers are one-based and count every line")
    func lineNumbers() {
        let lines = SourceLexer(language: .swift).codeLines(of: "a\nb\nc")
        #expect(lines.map(\.number) == [1, 2, 3])
    }
}

@Suite("Import extraction")
struct ImportExtractorTests {
    private func modules(_ source: String, _ language: SourceLexer.Language = .swift) -> [String] {
        ImportExtractor.imports(in: SourceLexer(language: language).codeLines(of: source), language: language)
            .map(\.module)
    }

    @Test("A plain Swift import yields the module")
    func plainImport() {
        #expect(modules("import Database") == ["Database"])
    }

    @Test("Attributes and submodule imports resolve to the top-level module")
    func attributedImports() {
        let source = """
        @testable import Database
        @_implementationOnly import Network
        import struct Database.Row
        @preconcurrency import Dispatch
        """
        #expect(modules(source) == ["Database", "Network", "Database.Row", "Dispatch"])
    }

    @Test("A commented import is not an import")
    func commentedImport() {
        #expect(modules("// import Database").isEmpty)
        #expect(modules("/* import Database */").isEmpty)
    }

    @Test("The word import inside a string is not an import")
    func stringImport() {
        #expect(modules(#"let hint = "import Database""#).isEmpty)
    }

    @Test("A Kotlin wildcard import drops the star and keeps the package")
    func kotlinWildcard() {
        #expect(modules("import com.example.database.*", .kotlin) == ["com.example.database"])
    }

    @Test("A Kotlin aliased import records the imported name, not the alias")
    func kotlinAlias() {
        #expect(modules("import com.example.database.Row as R", .kotlin) == ["com.example.database.Row"])
    }

    @Test("A Kotlin import prefix list lets a package match a layer")
    func kotlinPrefixes() {
        let statements = ImportExtractor.imports(
            in: SourceLexer(language: .kotlin).codeLines(of: "import com.example.database.Row"),
            language: .kotlin
        )
        #expect(statements[0].prefixes.contains("com.example.database"))
        #expect(statements[0].prefixes.contains("com.example"))
    }

    @Test("The line and column point at the import, one-based")
    func position() {
        let statements = ImportExtractor.imports(
            in: SourceLexer(language: .swift).codeLines(of: "let a = 1\n  import Database"),
            language: .swift
        )
        #expect(statements.count == 1)
        #expect(statements[0].line == 2)
        #expect(statements[0].column == 10, "the column points at the module name, not the keyword")
    }
}
