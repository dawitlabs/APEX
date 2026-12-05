import ApexCore
import ApexSentinel
import Foundation

/// Renders an audit as SARIF 2.1.0.
///
/// ## What is and is not claimed
///
/// This output is **built to** the OASIS SARIF 2.1.0 specification. It has
/// **not** been validated against the published JSON schema, because doing that
/// needs the schema document and APEX makes no network calls. Until someone
/// runs a validator against it, the honest claim is "SARIF-shaped, written to
/// the specification", not "SARIF compliant". The CI lane that would close this
/// is described in the integration guide.
///
/// ## Decisions worth knowing
///
/// - **No region without a line.** A `region` demands a positive
///   `startLine`, and inventing one to satisfy the shape would put a finding on
///   a line it was not found on. A finding with no line gets an
///   `artifactLocation` and nothing more.
/// - **`partialFingerprints`, not `fingerprints`.** The latter asserts a
///   versioned, tool-stable identity across refactors. APEX's fingerprint moves
///   when a file is renamed, which is exactly what `partialFingerprints` is
///   for.
/// - **Suppressed findings are emitted**, each with a `suppressions` entry of
///   kind `external` and the stated justification, rather than being dropped. A
///   consumer can then show them; a report that omitted them would make the
///   baseline invisible to every tool downstream.
/// - **Severity maps to four levels**, which loses the distinction between
///   critical and high and between low and informational. The original severity
///   is kept in `properties.apexSeverity`.
public enum SARIFRenderer {
    public static let version = "2.1.0"
    public static let schemaURI = "https://json.schemastore.org/sarif-2.1.0.json"
    /// SARIF names the project root through this id, so every artifact URI is
    /// relative and no machine path is published.
    public static let uriBaseID = "PROJECTROOT"

    /// SARIF has four levels. APEX has five severities.
    static func level(for severity: FindingSeverity) -> String {
        switch severity {
        case .critical, .high: return "error"
        case .medium: return "warning"
        case .low, .informational: return "note"
        }
    }

    public static func render(_ report: AuditReport) throws -> String {
        // Rules are emitted in a stable order and referenced by index, which
        // SARIF allows and consumers use to avoid repeating metadata.
        var descriptorIndex: [String: Int] = [:]
        var ruleObjects: [[String: Any]] = []

        let evaluationsByRule = Dictionary(grouping: report.evaluations, by: \.ruleID)
        for ruleID in evaluationsByRule.keys.sorted() {
            guard let evaluation = evaluationsByRule[ruleID]?.first else { continue }
            let findingsForRule = report.findings.filter { $0.ruleID == ruleID }
            let severity = findingsForRule.map(\.severity).min() ?? .medium
            var rule: [String: Any] = [
                "id": ruleID,
                "name": Self.pascalCase(ruleID),
                "shortDescription": ["text": evaluation.title],
                "defaultConfiguration": ["level": level(for: severity)],
                "properties": [
                    "category": evaluation.category,
                    "tags": [evaluation.category],
                    "apexRuleVersion": evaluation.ruleVersion,
                ] as [String: Any],
            ]
            if let remediation = findingsForRule.first?.remediation, !remediation.isEmpty {
                rule["help"] = ["text": remediation]
            }
            if !evaluation.limitations.isEmpty {
                rule["fullDescription"] = [
                    "text": "\(evaluation.title). This rule does not establish: " + evaluation.limitations.joined(separator: " "),
                ]
            }
            descriptorIndex[ruleID] = ruleObjects.count
            ruleObjects.append(rule)
        }

        var results: [[String: Any]] = []
        for finding in report.findings {
            // A relative URI plus the base id is what lets a consumer resolve
            // the path without a machine path being published.
            var physicalLocation: [String: Any] = [
                "artifactLocation": ["uri": finding.location.path, "uriBaseId": uriBaseID],
            ]
            if let line = finding.location.line, line > 0 {
                var region: [String: Any] = ["startLine": line]
                if let column = finding.location.column, column > 0 {
                    region["startColumn"] = column
                }
                physicalLocation["region"] = region
            }

            var result: [String: Any] = [
                "ruleId": finding.ruleID,
                "level": level(for: finding.severity),
                "message": ["text": finding.message],
                "locations": [["physicalLocation": physicalLocation]],
                "partialFingerprints": ["apexFindingFingerprint/v1": finding.fingerprint],
                "properties": [
                    "apexSeverity": finding.severity.rawValue,
                    "apexCategory": finding.category.rawValue,
                    "apexEvidenceQuality": finding.evidenceQuality.rawValue,
                    "apexRuleVersion": finding.ruleVersion,
                    "apexLimitations": finding.limitations,
                    "apexComponentId": finding.componentID ?? "",
                    "apexIsNew": report.newFindingFingerprints.contains(finding.fingerprint) && !finding.isSuppressed,
                ] as [String: Any],
            ]
            if let index = descriptorIndex[finding.ruleID] {
                result["ruleIndex"] = index
            }
            if let locator = finding.location.locator {
                result["locations"] = [[
                    "physicalLocation": physicalLocation,
                    "logicalLocations": [["fullyQualifiedName": locator]],
                ]]
            }
            if let suppression = finding.suppression {
                var entry: [String: Any] = [
                    "kind": "external",
                    "justification": suppression.reason,
                ]
                if let approvedBy = suppression.approvedBy {
                    entry["properties"] = ["approvedBy": approvedBy]
                }
                result["suppressions"] = [entry]
            }
            results.append(result)
        }

        var invocation: [String: Any] = [
            "executionSuccessful": report.exitCode == .success,
            "endTimeUtc": FindingsRenderer.timestamp(report.generatedAt),
        ]
        if !report.gateFailures.isEmpty {
            invocation["properties"] = ["apexGateFailures": report.gateFailures]
        }
        var notifications: [[String: Any]] = []
        for evaluation in report.incompleteEvaluations {
            notifications.append([
                "level": evaluation.outcome == .infrastructureError ? "error" : "warning",
                "message": ["text": "Rule '\(evaluation.ruleID)' is '\(evaluation.outcome.rawValue)': \(evaluation.summary)"],
                "associatedRule": ["id": evaluation.ruleID],
            ])
        }
        if !notifications.isEmpty {
            invocation["toolExecutionNotifications"] = notifications
        }

        let run: [String: Any] = [
            "tool": [
                "driver": [
                    "name": Apex.name,
                    "version": report.apexVersion,
                    "informationUri": "https://github.com/apex-engineering/apex",
                    "rules": ruleObjects,
                ],
            ],
            "originalUriBaseIds": [uriBaseID: ["uri": "file:///"]],
            "invocations": [invocation],
            "results": results,
            "properties": [
                "apexPolicyId": report.policyID,
                "apexRunId": report.runID,
                "apexProjectName": report.projectName,
                "apexAnalysisLimitations": report.limitations,
                "apexSchemaValidation": "This output is written to the SARIF 2.1.0 specification and has not been validated against the published JSON schema, because APEX makes no network calls.",
            ] as [String: Any],
        ]

        let document: [String: Any] = [
            "$schema": schemaURI,
            "version": version,
            "runs": [run],
        ]

        let data = try JSONSerialization.data(
            withJSONObject: document,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        return String(decoding: data, as: UTF8.self)
    }

    /// `supply.insecure-repository` → `SupplyInsecureRepository`, which is what
    /// SARIF's `name` is for: a readable identifier beside the stable id.
    static func pascalCase(_ ruleID: String) -> String {
        ruleID.split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "_" })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined()
    }
}
