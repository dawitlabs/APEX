import ApexCore
import ApexDiscovery
import ApexReporting
import ApexSentinel
import Foundation

extension Commands {
    // MARK: audit

    struct AuditOptions {
        var format: AuditFormat
        var output: String?
        var rules: [String]
        var categories: [RuleCategory]
        var ecosystem: Ecosystem?
        var component: String?
        var failOn: FailureThreshold?
        var useBaseline: Bool
        var baselinePath: String?
    }

    func audit(path: String, options: AuditOptions) async throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let configuration = try location.loadConfiguration()
        var policy = configuration?.sentinelPolicy ?? .default

        // The invocation may raise or lower the gate, which is what a CI lane
        // needs when the committed policy is the team's default.
        if let failOn = options.failOn { policy.failOn = failOn.rawValue }
        if let baselinePath = options.baselinePath { policy.baselinePath = baselinePath }

        try PolicyValidator.validate(policy, against: Adapters.sentinel.descriptors)

        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let redactor = Redactor(
            projectRoot: location.root.path,
            enabled: configuration?.reporting.portablePaths ?? true
        )

        // The audit resolves the latest verification run once, through the
        // one resolver every consumer uses, so no two callers can disagree
        // about whether this project has been verified.
        let verification = VerificationEvidenceResolution.resolve(
            store: EvidenceStore(directory: location.evidenceDirectory(for: configuration)),
            projectName: inventory.projectName,
            treeRevision: inventory.git?.headRevision
        )

        let baselineStore = BaselineStore(url: location.root.appendingPathComponent(policy.resolvedBaselinePath))
        let baseline = options.useBaseline ? try baselineStore.load() : nil

        var report = Adapters.sentinel.audit(
            inventory: inventory,
            root: location.root,
            policy: policy,
            selection: RuleSelection(
                ruleIDs: options.rules.isEmpty ? nil : options.rules,
                categories: options.categories.isEmpty ? nil : options.categories,
                ecosystems: options.ecosystem.map { [$0] },
                componentIDs: options.component.map { [$0] }
            ),
            redactor: redactor,
            verification: verification,
            baseline: baseline,
            baselineExists: baselineStore.exists,
            runID: UUID().uuidString
        )

        // The envelope is stamped after the engine has run, because binding a
        // report to its inputs needs a SHA-256 and the rule engine holds no
        // process runner. A rule that could not complete makes the run
        // partial: the finding it would have reported is simply not here.
        report.evidence = await evidenceEnvelope(
            kind: .audit,
            location: location,
            configuration: configuration,
            inventory: inventory,
            policyID: report.policyID,
            component: options.component,
            completion: report.environmentallyStoppedEvaluations.isEmpty ? .complete : .partial
        )

        let renderer = FindingsRenderer(style: .init(
            color: options.output == nil ? terminal.colorEnabled : false,
            verbose: verbose
        ))
        let format = json ? AuditFormat.json : options.format
        let rendered = try renderer.render(report, as: format, verbose: verbose)

        if let output = options.output {
            let url = URL(fileURLWithPath: output)
            try Data(rendered.utf8).write(to: url, options: .atomic)
            terminal.note("wrote \(format.rawValue) audit report to \(url.path)")
        } else {
            terminal.writeDocument(rendered)
        }

        if !options.useBaseline, baselineStore.exists, format == .terminal {
            terminal.note("--no-baseline was passed, so the baseline at \(policy.resolvedBaselinePath) was not applied.")
        }
        return report.exitCode
    }

    // MARK: rules

    struct RulesOptions {
        var ruleID: String?
        var categories: [RuleCategory]
        var ecosystem: Ecosystem?
    }

    func rulesList(options: RulesOptions) throws -> ApexExitCode {
        var descriptors = Adapters.sentinel.descriptors
        if !options.categories.isEmpty {
            descriptors = descriptors.filter { options.categories.contains($0.category) }
        }
        if let ecosystem = options.ecosystem {
            descriptors = descriptors.filter { $0.applies(to: ecosystem) }
        }

        if json {
            terminal.writeData(try ApexJSON.string(descriptors.map(RuleSummary.init)))
            return .success
        }

        terminal.write("APEX \(Apex.version) — \(descriptors.count) Sentinel rule\(descriptors.count == 1 ? "" : "s")")
        terminal.write("")
        for category in RuleCategory.allCases {
            let inCategory = descriptors.filter { $0.category == category }
            guard !inCategory.isEmpty else { continue }
            terminal.write("\(category.rawValue.replacingOccurrences(of: "_", with: " "))")
            for descriptor in inCategory {
                let ecosystems = descriptor.ecosystems.isEmpty
                    ? "any"
                    : descriptor.ecosystems.map(\.rawValue).joined(separator: ",")
                let needsConfig = descriptor.requiresConfiguration ? "  (needs configuration)" : ""
                terminal.write("  \(descriptor.id.padded(to: 38))\(FindingsRenderer.label(for: descriptor.defaultSeverity).padded(to: 9))\(ecosystems.padded(to: 8))\(descriptor.evidenceQuality.rawValue)\(needsConfig)")
                terminal.write("    \(descriptor.title)")
            }
            terminal.write("")
        }
        terminal.write("Run 'apex rules explain <rule id>' for what a rule reads, what it cannot see, and how to fix a finding.")
        return .success
    }

    func rulesExplain(ruleID: String) throws -> ApexExitCode {
        guard let rule = Adapters.sentinel.rule(id: ruleID) else {
            let available = Adapters.sentinel.descriptors.map(\.id)
            // A near match is worth offering: these ids are long and dotted.
            let close = available.filter { $0.contains(ruleID) || ruleID.contains($0) }
            var message = "unknown rule '\(ruleID)'."
            if !close.isEmpty {
                message += " Did you mean \(close.map { "'\($0)'" }.joined(separator: ", "))?"
            } else {
                message += " Run 'apex rules list' for the \(available.count) rules this build has."
            }
            throw ApexError.invalidArgument(message)
        }
        let descriptor = type(of: rule).descriptor

        if json {
            terminal.writeData(try ApexJSON.string(RuleDetail(descriptor)))
            return .success
        }

        terminal.write("\(descriptor.id)  (version \(descriptor.version))")
        terminal.write("\(descriptor.title)")
        terminal.write("")
        terminal.write("  category:          \(descriptor.category.rawValue.replacingOccurrences(of: "_", with: " "))")
        terminal.write("  default severity:  \(descriptor.defaultSeverity.rawValue)")
        terminal.write("  finding category:  \(descriptor.defaultFindingCategory.rawValue.replacingOccurrences(of: "_", with: " "))")
        terminal.write("  evidence quality:  \(descriptor.evidenceQuality.rawValue)")
        terminal.write("  scope:             \(descriptor.scope.rawValue)")
        terminal.write("  ecosystems:        \(descriptor.ecosystems.isEmpty ? "any" : descriptor.ecosystems.map(\.rawValue).joined(separator: ", "))")
        terminal.write("  reads:             \(descriptor.requiredEvidence)")
        if descriptor.requiresConfiguration {
            terminal.write("  configuration:     required; without it this rule reports 'skipped' and finds nothing")
        }
        if !descriptor.settingKeys.isEmpty {
            terminal.write("  settings:          \(descriptor.settingKeys.joined(separator: ", "))")
        }
        terminal.write("")
        terminal.write("What it detects")
        for line in Self.wrap(descriptor.description, width: 76) {
            terminal.write("  \(line)")
        }
        terminal.write("")
        terminal.write("What a finding does NOT establish")
        for limitation in descriptor.limitations {
            let wrapped = Self.wrap(limitation, width: 72)
            terminal.write("  - \(wrapped.first ?? "")")
            for line in wrapped.dropFirst() { terminal.write("    \(line)") }
        }
        terminal.write("")
        terminal.write("Remediation")
        for line in Self.wrap(descriptor.remediation, width: 76) {
            terminal.write("  \(line)")
        }
        if !descriptor.references.isEmpty {
            terminal.write("")
            terminal.write("References")
            for reference in descriptor.references { terminal.write("  \(reference)") }
        }
        return .success
    }

    // MARK: baseline

    struct BaselineOptions {
        var force: Bool
        var note: String?
        var baselinePath: String?
    }

    func baselineCreate(path: String, options: BaselineOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let configuration = try location.loadConfiguration()
        var policy = configuration?.sentinelPolicy ?? .default
        if let baselinePath = options.baselinePath { policy.baselinePath = baselinePath }
        try PolicyValidator.validate(policy, against: Adapters.sentinel.descriptors)

        let store = BaselineStore(url: location.root.appendingPathComponent(policy.resolvedBaselinePath))
        if store.exists, !options.force {
            throw ApexError.invalidArgument(
                "a baseline already exists at \(policy.resolvedBaselinePath). Pass --force to replace it, which accepts every finding the current audit reports."
            )
        }

        let inventory = try ProjectScanner(location: location, configuration: configuration).scan()
        let redactor = Redactor(
            projectRoot: location.root.path,
            enabled: configuration?.reporting.portablePaths ?? true
        )
        let report = Adapters.sentinel.audit(
            inventory: inventory,
            root: location.root,
            policy: policy,
            redactor: redactor,
            verification: VerificationEvidenceResolution.resolve(
                store: EvidenceStore(directory: location.evidenceDirectory(for: configuration)),
                projectName: inventory.projectName,
                treeRevision: inventory.git?.headRevision
            ),
            baseline: nil,
            baselineExists: false,
            runID: UUID().uuidString
        )

        // An incomplete analysis must not be frozen into a baseline: the
        // entries would record what one partial run happened to see, and
        // everything it missed would arrive later as new.
        let incomplete = report.incompleteEvaluations.filter { $0.outcome == .inconclusive || $0.outcome == .infrastructureError }
        if !incomplete.isEmpty, !options.force {
            terminal.failure("the audit did not complete, so a baseline from it would freeze an unknown scope.")
            for evaluation in incomplete {
                terminal.writeError("  \(evaluation.ruleID): \(evaluation.summary)")
            }
            terminal.writeError("")
            terminal.writeError("Fix the unreadable inputs, or pass --force to record a baseline from this partial run.")
            return .verificationFailed
        }

        let unsuppressed = report.findings.filter { !$0.isSuppressed }
        let baseline = SentinelBaseline(
            createdAt: report.generatedAt,
            projectName: report.projectName,
            policyID: report.policyID,
            ruleVersions: Dictionary(
                report.evaluations.map { ($0.ruleID, $0.ruleVersion) },
                uniquingKeysWith: { first, _ in first }
            ),
            rulesCovered: Array(Set(report.evaluations.map(\.ruleID))).sorted(),
            entries: unsuppressed.map { BaselineEntry(finding: $0, note: options.note) },
            note: options.note
        )
        try store.write(baseline)

        if json {
            terminal.writeData(try ApexJSON.string(baseline))
            return .success
        }
        terminal.note("accepted \(baseline.entries.count) finding\(baseline.entries.count == 1 ? "" : "s") into \(policy.resolvedBaselinePath)")
        let critical = unsuppressed.filter { $0.severity == .critical }
        if !critical.isEmpty {
            terminal.write("")
            terminal.failure("\(critical.count) of them \(critical.count == 1 ? "is" : "are") critical and \(critical.count == 1 ? "was" : "were") accepted anyway:")
            for finding in critical {
                terminal.write("  \(finding.ruleID)  \(finding.location.path)\(FindingsRenderer.lineSuffix(finding))")
            }
            terminal.write("")
            terminal.write("A baseline makes these stop failing the gate. They are still reported in every audit.")
        }
        terminal.write("")
        terminal.write("Commit this file. New findings are measured against it; the ones in it stay visible in every report.")
        return .success
    }

    func baselineInspect(path: String, options: BaselineOptions) throws -> ApexExitCode {
        let location = try ProjectLocation(path: path)
        let configuration = try location.loadConfiguration()
        var policy = configuration?.sentinelPolicy ?? .default
        if let baselinePath = options.baselinePath { policy.baselinePath = baselinePath }

        let store = BaselineStore(url: location.root.appendingPathComponent(policy.resolvedBaselinePath))
        guard let baseline = try store.load() else {
            throw ApexError.invalidArgument(
                "no baseline at \(policy.resolvedBaselinePath). Create one with 'apex baseline create'."
            )
        }

        if json {
            terminal.writeData(try ApexJSON.string(baseline))
            return .success
        }

        terminal.write("APEX baseline for \(baseline.projectName)")
        terminal.write("  recorded:  \(FindingsRenderer.timestamp(baseline.createdAt)) by APEX \(baseline.apexVersion)")
        terminal.write("  policy:    \(baseline.policyID)\(baseline.policyID == policy.identity ? "" : "  (DIFFERS from the current policy)")")
        terminal.write("  accepted:  \(baseline.entries.count) finding\(baseline.entries.count == 1 ? "" : "s")")
        terminal.write("  rules:     \(baseline.rulesCovered.count) covered when it was taken")
        if let note = baseline.note { terminal.write("  note:      \(note)") }
        terminal.write("")

        if baseline.policyID != policy.identity {
            terminal.failure("the policy has changed since this baseline was taken.")
            terminal.write("  It covers a different set of findings, so 'apex audit' reports every finding as new")
            terminal.write("  until the baseline is retaken with 'apex baseline create --force'.")
            terminal.write("")
        }
        let currentVersions = Adapters.sentinel.ruleVersions
        let moved = baseline.ruleVersions.filter { currentVersions[$0.key] != nil && currentVersions[$0.key] != $0.value }
        if !moved.isEmpty {
            terminal.failure("\(moved.count) rule\(moved.count == 1 ? "" : "s") changed version since this baseline was taken:")
            for (ruleID, recorded) in moved.sorted(by: { $0.key < $1.key }) {
                terminal.write("  \(ruleID): baseline \(recorded), now \(currentVersions[ruleID] ?? 0)")
            }
            terminal.write("")
        }

        let grouped = Dictionary(grouping: baseline.orderedEntries, by: \.ruleID)
        terminal.write("Accepted findings by rule")
        for ruleID in grouped.keys.sorted() {
            let entries = grouped[ruleID] ?? []
            terminal.write("  \(ruleID.padded(to: 40))\(entries.count)")
            if verbose {
                for entry in entries {
                    terminal.write("      \(FindingsRenderer.label(for: entry.severity).padded(to: 10))\(entry.path)  \(entry.fingerprint)")
                }
            }
        }
        if !verbose {
            terminal.write("")
            terminal.write("Run with --verbose for each accepted finding and its fingerprint.")
        }
        return .success
    }

    // MARK: helpers

    /// Wraps on word boundaries for the explain output. Deliberately simple:
    /// the alternative is a dependency for one screen of text.
    static func wrap(_ text: String, width: Int) -> [String] {
        var lines: [String] = []
        var current = ""
        for word in text.split(separator: " ", omittingEmptySubsequences: true) {
            if current.isEmpty {
                current = String(word)
            } else if current.count + 1 + word.count <= width {
                current += " " + word
            } else {
                lines.append(current)
                current = String(word)
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }
}

/// `apex rules list --json`.
struct RuleSummary: Codable {
    var id: String
    var version: Int
    var title: String
    var category: String
    var defaultSeverity: String
    var evidenceQuality: String
    var scope: String
    var ecosystems: [String]
    var requiresConfiguration: Bool

    init(_ descriptor: RuleDescriptor) {
        id = descriptor.id
        version = descriptor.version
        title = descriptor.title
        category = descriptor.category.rawValue
        defaultSeverity = descriptor.defaultSeverity.rawValue
        evidenceQuality = descriptor.evidenceQuality.rawValue
        scope = descriptor.scope.rawValue
        ecosystems = descriptor.ecosystems.map(\.rawValue)
        requiresConfiguration = descriptor.requiresConfiguration
    }
}

/// `apex rules explain --json`.
struct RuleDetail: Codable {
    var id: String
    var version: Int
    var title: String
    var description: String
    var category: String
    var scope: String
    var defaultSeverity: String
    var defaultFindingCategory: String
    var evidenceQuality: String
    var ecosystems: [String]
    var requiredCapabilities: [String]
    var requiredEvidence: String
    var limitations: [String]
    var remediation: String
    var requiresConfiguration: Bool
    var settingKeys: [String]
    var references: [String]

    init(_ descriptor: RuleDescriptor) {
        id = descriptor.id
        version = descriptor.version
        title = descriptor.title
        description = descriptor.description
        category = descriptor.category.rawValue
        scope = descriptor.scope.rawValue
        defaultSeverity = descriptor.defaultSeverity.rawValue
        defaultFindingCategory = descriptor.defaultFindingCategory.rawValue
        evidenceQuality = descriptor.evidenceQuality.rawValue
        ecosystems = descriptor.ecosystems.map(\.rawValue)
        requiredCapabilities = descriptor.requiredCapabilities.map(\.id)
        requiredEvidence = descriptor.requiredEvidence
        limitations = descriptor.limitations
        remediation = descriptor.remediation
        requiresConfiguration = descriptor.requiresConfiguration
        settingKeys = descriptor.settingKeys
        references = descriptor.references
    }
}
