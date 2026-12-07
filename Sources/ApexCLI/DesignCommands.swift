import ApexCore
import ApexDesign
import ApexExperience
import ApexReporting
import Foundation

extension Commands {
    struct DesignOptions {
        var format: ReportFormat
        var output: String?
        /// Overrides the design document path, for a system that does not live
        /// at .apex/design.json.
        var filePath: String?
        var theme: String?
        var platform: DesignPlatform?
        var checks: Set<DesignCheckID>?
        var targets: [ExportTarget]
        var exportDirectory: String?
        var preview: Bool
        var baseline: String?
        var candidate: String?
        var requirePixelComparison: Bool
        var foreground: String?
        var background: String?
        var review: String?
        var compareWith: String?
    }

    private func designStyle(_ options: DesignOptions) -> ReportRenderer.Style {
        ReportRenderer.Style(color: terminal.colorEnabled && options.output == nil, verbose: verbose)
    }

    private func designRenderer(_ options: DesignOptions) -> DesignRenderer {
        DesignRenderer(style: designStyle(options))
    }

    private func emitDesign(_ rendered: String, to output: String?, label: String) throws {
        guard let output else {
            terminal.writeDocument(rendered)
            return
        }
        let url = URL(fileURLWithPath: output)
        try Data(rendered.utf8).write(to: url, options: .atomic)
        terminal.note("wrote \(label) report to \(url.path)")
    }

    /// Everything the design commands share: the document, the parsed token
    /// documents and the resolutions.
    ///
    /// The parse diagnostics travel with it: a command that reported only the
    /// resolved tokens would be hiding the tokens that did not parse.
    struct LoadedDesignSystem {
        var location: ProjectLocation
        var document: DesignSystemDocument
        var documents: TokenDocumentSet
        var base: TokenResolution
        var themed: [String: TokenResolution]
        var evidence: [ScreenshotEvidence]
        var unreadable: [String]
    }

    func loadDesignSystem(path: String, options: DesignOptions) throws -> LoadedDesignSystem? {
        let location = try ProjectLocation(path: path)
        let relativePath = options.filePath ?? DesignSystemDocument.defaultRelativePath
        try DesignPath.requireInsideProject(relativePath)
        guard let document = try DesignSystemDocument.load(projectRoot: location.root, relativePath: relativePath) else {
            terminal.failure("no design system at \(relativePath)")
            terminal.writeError("Write one, then run 'apex design inspect'. The format is documented in Documentation/design/design-system.md.")
            return nil
        }

        var sets: [TokenDocumentSet] = []
        var unreadable: [String] = []
        for file in document.tokenFiles {
            let url: URL
            do {
                url = try DesignPath.resolveInsideProject(file, projectRoot: location.root)
            } catch let error as ApexError {
                unreadable.append("\(file): \(error.description)")
                continue
            }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                unreadable.append("\(file) could not be read as UTF-8 text")
                continue
            }
            do {
                sets.append(TokenDocumentParser.parse(try DesignJSON.parse(text), source: file))
            } catch let error as ApexError {
                unreadable.append("\(file): \(error.description)")
            } catch {
                unreadable.append("\(file) is not a JSON document APEX could parse")
            }
        }
        let merged = TokenDocumentParser.merge(sets)
        let base = TokenResolver.resolve(merged, limits: document.limits)
        var themed: [String: TokenResolution] = [:]
        for theme in document.themes {
            themed[theme.id] = TokenResolver.resolve(
                merged,
                theme: theme,
                platform: options.platform,
                limits: document.limits
            )
        }
        var evidence: [ScreenshotEvidence] = []
        for file in document.visualEvidence {
            do {
                let url = try DesignPath.resolveInsideProject(file, projectRoot: location.root)
                evidence.append(try ScreenshotEvidence.load(url: url, relativePath: file))
            } catch let error as ApexError {
                unreadable.append("\(file): \(error.description)")
            } catch {
                unreadable.append("\(file) is not a screenshot evidence record APEX could read")
            }
        }
        for detail in unreadable {
            terminal.note("not read: \(detail)")
        }
        return LoadedDesignSystem(
            location: location,
            document: document,
            documents: merged,
            base: base,
            themed: themed,
            evidence: evidence,
            unreadable: unreadable
        )
    }

    /// The resolution a command should work over: the named theme's, or the
    /// base one.
    private func resolution(_ loaded: LoadedDesignSystem, options: DesignOptions) throws -> TokenResolution {
        guard let themeID = options.theme else { return loaded.base }
        guard let resolution = loaded.themed[themeID] else {
            throw ApexError.invalidArgument(
                "the design system declares no theme '\(themeID)'. Declared: \(loaded.document.themes.map(\.id).sorted().joined(separator: ", "))"
            )
        }
        return resolution
    }

    // MARK: inspect

    /// What the project declares and what this build can evaluate. Judges
    /// nothing and writes nothing.
    func designInspect(path: String, options: DesignOptions) throws -> ApexExitCode {
        guard let loaded = try loadDesignSystem(path: path, options: options) else { return .usageError }
        let resolution = try resolution(loaded, options: options)
        if json {
            terminal.writeData(try ApexJSON.string(loaded.document))
            return .success
        }
        terminal.writeDocument(designRenderer(options).terminal(inspection: loaded.document, resolution: resolution))
        return .success
    }

    // MARK: tokens

    /// Parses the token documents and reports every diagnostic, without
    /// resolving. This is the command that answers "is this document valid
    /// DTCG as far as APEX implements it".
    func designTokensValidate(path: String, options: DesignOptions) throws -> ApexExitCode {
        guard let loaded = try loadDesignSystem(path: path, options: options) else { return .usageError }
        let documents = loaded.documents
        if json {
            terminal.writeData(try ApexJSON.string(documents))
            return documents.hasErrors || !loaded.unreadable.isEmpty ? .verificationFailed : .success
        }
        terminal.write("\(Apex.name) \(Apex.version) — token document validation")
        terminal.write("")
        terminal.write("Documents: \(documents.sources.isEmpty ? "none" : documents.sources.joined(separator: ", "))")
        terminal.write("Tokens:    \(documents.tokens.count) parsed")
        terminal.write("")
        if documents.diagnostics.isEmpty {
            terminal.write("every token parsed, in the DTCG subset this build implements")
        }
        for diagnostic in documents.diagnostics {
            let prefix = diagnostic.isError ? "x" : "-"
            terminal.write("  \(prefix) \(diagnostic.code.rawValue)  \(diagnostic.tokenID ?? diagnostic.pointer)")
            terminal.write("    \(diagnostic.source)\(diagnostic.pointer)")
            terminal.write("    \(diagnostic.message)")
        }
        terminal.write("")
        terminal.note("Parsing only: no alias was followed. Run 'apex design tokens resolve' for that.")
        if documents.hasErrors {
            terminal.note("A token reported here was not parsed. It was not discarded either: every one is listed above.")
        }
        return documents.hasErrors || !loaded.unreadable.isEmpty ? .verificationFailed : .success
    }

    /// Resolves every alias and prints the resolved values with their
    /// provenance.
    func designTokensResolve(path: String, options: DesignOptions) throws -> ApexExitCode {
        guard let loaded = try loadDesignSystem(path: path, options: options) else { return .usageError }
        let resolution = try resolution(loaded, options: options)
        try emitDesign(
            try designRenderer(options).render(resolution, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        if !json, resolution.outcome != .complete {
            terminal.note("This resolution is \(resolution.outcome.rawValue). No unresolved token was given a default value.")
        }
        return resolution.outcome.establishesResolution && loaded.unreadable.isEmpty ? .success : .verificationFailed
    }

    // MARK: audit

    func designAudit(path: String, options: DesignOptions) async throws -> ApexExitCode {
        guard let loaded = try loadDesignSystem(path: path, options: options) else { return .usageError }
        let auditor = DesignAuditor(
            document: loaded.document,
            base: loaded.base,
            themed: loaded.themed,
            loadedEvidence: loaded.evidence
        )
        var report = auditor.audit(checks: options.checks ?? Set(DesignCheckID.allCases))
        // A selection of checks is a partial run. So is a check that
        // established nothing: a report with either in it must not satisfy a
        // mandatory requirement as though the whole audit had been done.
        let everyCheck = options.checks == nil || options.checks == Set(DesignCheckID.allCases)
        report.evidence = try await stampedEnvelope(
            kind: .design,
            location: try ProjectLocation(path: path),
            configuration: try ProjectLocation(path: path).loadConfiguration(),
            policyID: Self.policyIdentity(loaded.document),
            completion: everyCheck && report.incomplete.isEmpty ? .complete : .partial
        )
        try emitDesign(
            try designRenderer(options).render(report, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        if !json, !report.incomplete.isEmpty {
            terminal.note("\(report.incomplete.count) check(s) established nothing. None of them is a pass.")
        }
        return report.exitCode
    }

    /// The declared colour pairs, or one pair given on the command line.
    func designContrast(path: String, options: DesignOptions) throws -> ApexExitCode {
        if let foregroundText = options.foreground, let backgroundText = options.background {
            return try designContrastPair(foregroundText, backgroundText, options: options)
        }
        if options.foreground != nil || options.background != nil {
            terminal.failure("--foreground and --background are given together or not at all")
            return .usageError
        }
        guard let loaded = try loadDesignSystem(path: path, options: options) else { return .usageError }
        let auditor = DesignAuditor(document: loaded.document, base: loaded.base, themed: loaded.themed)
        let report = auditor.audit(checks: [.colorContrast])
        try emitDesign(
            try designRenderer(options).render(report, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        return report.exitCode
    }

    /// One ad-hoc pair, so a reader can check a colour without writing it into
    /// the design system first. Uses the same calculator as everything else.
    private func designContrastPair(_ foregroundText: String, _ backgroundText: String, options: DesignOptions) throws -> ApexExitCode {
        guard let foreground = ColorValue.parseHex(foregroundText) else {
            terminal.failure("'\(foregroundText)' is not #RGB, #RGBA, #RRGGBB or #RRGGBBAA")
            return .usageError
        }
        guard let background = ColorValue.parseHex(backgroundText) else {
            terminal.failure("'\(backgroundText)' is not #RGB, #RGBA, #RRGGBB or #RRGGBBAA")
            return .usageError
        }
        let requirement = TextContrastRequirement(
            id: "command-line",
            foreground: foreground,
            background: background
        )
        let report = AccessibilityEvaluator.evaluate(AccessibilityPolicy(textContrast: [requirement]))
        let renderer = ExperienceRenderer(style: designStyle(options))
        try emitDesign(
            try renderer.render(report, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        return report.exitCode
    }

    // MARK: export

    func designExport(path: String, options: DesignOptions) throws -> ApexExitCode {
        guard let loaded = try loadDesignSystem(path: path, options: options) else { return .usageError }
        let resolution = try resolution(loaded, options: options)
        guard resolution.outcome != .failed, !resolution.tokens.isEmpty else {
            terminal.failure("no token resolved, so there is nothing to export")
            terminal.writeError("Run 'apex design tokens resolve' to see why.")
            return .verificationFailed
        }
        if resolution.outcome != .complete {
            terminal.note("the resolution is \(resolution.outcome.rawValue): \(resolution.declaredCount - resolution.tokens.count) declared token(s) are absent from this export, and each is listed by 'apex design tokens resolve'.")
        }
        let exporter = TokenExporter(
            systemID: loaded.document.id,
            systemName: loaded.document.name,
            systemVersion: loaded.document.version
        )
        let targets = options.targets.isEmpty ? [ExportTarget.swift, .kotlin, .json] : options.targets
        var files: [ExportedFile] = []
        for target in targets {
            files.append(try exporter.export(resolution, to: target))
        }

        var write: ExportWriteResult?
        if let directory = options.exportDirectory {
            write = try ExportWriter.write(
                files,
                projectRoot: loaded.location.root,
                outputDirectory: directory,
                preview: options.preview
            )
        }
        if json {
            terminal.writeData(try ApexJSON.string(files))
        } else if options.exportDirectory == nil, files.count == 1 {
            // One target and nowhere to put it: print the file, which is what
            // makes the output pipeable.
            terminal.writeDocument(files[0].contents)
        } else {
            terminal.writeDocument(designRenderer(options).terminal(files, write: write))
            if options.exportDirectory == nil {
                terminal.note("Nothing was written: pass --export-to <directory> to write these files, or --target with one target to print it.")
            }
        }
        if let write, !write.refused.isEmpty { return .verificationFailed }
        return .success
    }

    // MARK: compare

    func designCompare(path: String, options: DesignOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        if let reviewPath = options.review, let comparePath = options.compareWith {
            let after = try DesignReview.load(
                url: try DesignPath.resolveInsideProject(reviewPath, projectRoot: location.root)
            )
            let before = try DesignReview.load(
                url: try DesignPath.resolveInsideProject(comparePath, projectRoot: location.root)
            )
            let comparison = ReviewComparison.compare(before: before, after: after)
            try emitDesign(
                try designRenderer(options).render(comparison, as: options.format),
                to: options.output,
                label: options.format.rawValue
            )
            return .success
        }
        guard let baselinePath = options.baseline, let candidatePath = options.candidate else {
            terminal.failure("apex design compare needs --baseline and --candidate, or --review and --compare-with")
            return .usageError
        }
        // Project-relative, like every other path this command group takes: a
        // bare 'evidence/baseline.json' used to be resolved against the working
        // directory, so running the command from anywhere but the project root
        // read the wrong file or none.
        let baseline = try ScreenshotEvidence.load(
            url: try DesignPath.resolveInsideProject(baselinePath, projectRoot: location.root),
            relativePath: baselinePath
        )
        let candidate = try ScreenshotEvidence.load(
            url: try DesignPath.resolveInsideProject(candidatePath, projectRoot: location.root),
            relativePath: candidatePath
        )
        for problem in baseline.validate() + candidate.validate() {
            terminal.note("\(problem.subject): \(problem.message)")
        }
        let report = VisualComparer.compare(
            baseline: baseline,
            candidate: candidate,
            requirePixelComparison: options.requirePixelComparison
        )
        try emitDesign(
            try designRenderer(options).render(report, as: options.format),
            to: options.output,
            label: options.format.rawValue
        )
        if !json, options.requirePixelComparison {
            terminal.note("This build decodes no image, so no per-pixel difference was computed. ADR 0018 explains why and what would change that.")
        }
        return report.exitCode
    }

    // MARK: report

    /// The design system and its audit in one document, for a reader who is
    /// not at a terminal.
    func designReport(path: String, options: DesignOptions) throws -> ApexExitCode {
        if let reviewPath = options.review {
            let review = try DesignReview.load(url: URL(fileURLWithPath: reviewPath))
            try emitDesign(
                try designRenderer(options).render(review, as: options.format),
                to: options.output,
                label: options.format.rawValue
            )
            return .success
        }
        guard let loaded = try loadDesignSystem(path: path, options: options) else { return .usageError }
        let auditor = DesignAuditor(
            document: loaded.document,
            base: loaded.base,
            themed: loaded.themed,
            loadedEvidence: loaded.evidence
        )
        let report = auditor.audit(checks: options.checks ?? Set(DesignCheckID.allCases))
        let format = options.format == .terminal ? ReportFormat.markdown : options.format
        try emitDesign(
            try designRenderer(options).render(report, as: format),
            to: options.output,
            label: format.rawValue
        )
        return report.exitCode
    }
}
