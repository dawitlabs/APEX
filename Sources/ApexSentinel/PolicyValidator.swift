import ApexCore
import Foundation

/// Checks a Sentinel policy against the rules that actually exist.
///
/// The central requirement is that an unknown rule id is **refused**. A policy
/// is meant to gate a merge, and a policy naming `supply.insecure-repositories`
/// when the rule is `supply.insecure-repository` would otherwise enable nothing,
/// disable nothing, and report success. The same reasoning applies to a
/// severity override on a rule that does not exist and to a rule setting written
/// under the wrong rule.
public enum PolicyValidator {
    /// - Parameter descriptors: every rule the binary has, including the
    ///   ecosystem ones. Validating against a subset would refuse a policy that
    ///   is correct.
    public static func validate(_ policy: SentinelPolicy, against descriptors: [RuleDescriptor]) throws {
        let known = Set(descriptors.map(\.id))
        let byID = Dictionary(descriptors.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        func requireKnown(_ ids: [String], field: String) throws {
            let unknown = ids.filter { !known.contains($0) }.sorted()
            guard unknown.isEmpty else {
                throw ApexError.configurationInvalid(
                    reason: "\(field): unknown rule\(unknown.count == 1 ? "" : "s") \(unknown.map { "'\($0)'" }.joined(separator: ", ")). Run 'apex rules list' for the \(known.count) rules this build has."
                )
            }
        }

        // Present and empty is not "all rules": the engine reads the list as an
        // allow-list, so `[]` audits nothing while looking like configuration.
        // Refusing it is the same reasoning as refusing an unknown rule id.
        if let enabled = policy.enabledRules, enabled.isEmpty {
            throw ApexError.configurationInvalid(
                reason: "sentinel.enabledRules is present but empty, which would run no rules at all. Omit the key to run every rule, or name the rules to run."
            )
        }

        try requireKnown(policy.enabledRules ?? [], field: "sentinel.enabledRules")
        try requireKnown(policy.disabledRules ?? [], field: "sentinel.disabledRules")
        try requireKnown(policy.mandatoryRules ?? [], field: "sentinel.mandatoryRules")
        try requireKnown(Array((policy.severityOverrides ?? [:]).keys), field: "sentinel.severityOverrides")
        try requireKnown(Array((policy.ruleSettings ?? [:]).keys), field: "sentinel.ruleSettings")
        try requireKnown((policy.suppressions ?? []).map(\.ruleID), field: "sentinel.suppressions")

        for (ruleID, raw) in (policy.severityOverrides ?? [:]).sorted(by: { $0.key < $1.key }) {
            _ = try FindingSeverity.parse(raw)
            _ = ruleID
        }

        if let failOn = policy.failOn {
            _ = try FailureThreshold.parse(failOn)
        }

        // A rule both enabled and disabled is a contradiction, not a precedence
        // question APEX should resolve quietly.
        if let enabled = policy.enabledRules, let disabled = policy.disabledRules {
            let both = Set(enabled).intersection(disabled).sorted()
            guard both.isEmpty else {
                throw ApexError.configurationInvalid(
                    reason: "sentinel: rule\(both.count == 1 ? "" : "s") \(both.map { "'\($0)'" }.joined(separator: ", ")) appear in both enabledRules and disabledRules."
                )
            }
        }

        // A mandatory rule that is disabled can never pass its own gate.
        if let mandatory = policy.mandatoryRules {
            let disabled = Set(policy.disabledRules ?? [])
            let conflicting = mandatory.filter { disabled.contains($0) }.sorted()
            guard conflicting.isEmpty else {
                throw ApexError.configurationInvalid(
                    reason: "sentinel: rule\(conflicting.count == 1 ? "" : "s") \(conflicting.map { "'\($0)'" }.joined(separator: ", ")) are mandatory and disabled. A disabled mandatory rule fails every audit."
                )
            }
            if let enabled = policy.enabledRules {
                let notEnabled = mandatory.filter { !enabled.contains($0) }.sorted()
                guard notEnabled.isEmpty else {
                    throw ApexError.configurationInvalid(
                        reason: "sentinel: mandatory rule\(notEnabled.count == 1 ? "" : "s") \(notEnabled.map { "'\($0)'" }.joined(separator: ", ")) are not in enabledRules, so they would be skipped and fail the gate."
                    )
                }
            }
        }

        // A setting under a rule that does not read it.
        for (ruleID, settings) in (policy.ruleSettings ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let descriptor = byID[ruleID] else { continue }
            let allowed = Set(descriptor.settingKeys)
            let wrong = settings.presentKeys.subtracting(allowed).sorted()
            guard wrong.isEmpty else {
                throw ApexError.configurationInvalid(
                    reason: "sentinel.ruleSettings['\(ruleID)']: setting\(wrong.count == 1 ? "" : "s") \(wrong.map { "'\($0)'" }.joined(separator: ", ")) \(wrong.count == 1 ? "is" : "are") not read by that rule. It reads: \(allowed.isEmpty ? "no settings" : allowed.sorted().joined(separator: ", "))."
                )
            }
        }

        for path in (policy.includePaths ?? []) + (policy.excludePaths ?? []) {
            try ApexConfiguration.requireInsideRoot(path, field: "sentinel.includePaths/excludePaths")
        }
        if let baselinePath = policy.baselinePath {
            try ApexConfiguration.requireInsideRoot(baselinePath, field: "sentinel.baselinePath")
        }

        for layer in policy.architecture?.layers ?? [] {
            guard !layer.name.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw ApexError.configurationInvalid(reason: "sentinel.architecture.layers: a layer must have a name")
            }
            guard !layer.paths.isEmpty else {
                throw ApexError.configurationInvalid(
                    reason: "sentinel.architecture.layers: layer '\(layer.name)' declares no paths, so no source belongs to it"
                )
            }
            for path in layer.paths {
                try ApexConfiguration.requireInsideRoot(path, field: "sentinel.architecture.layers['\(layer.name)'].paths")
            }
        }

        let layerNames = Set((policy.architecture?.layers ?? []).map(\.name))
        if let duplicates = Self.duplicates(in: (policy.architecture?.layers ?? []).map(\.name)), !duplicates.isEmpty {
            throw ApexError.configurationInvalid(
                reason: "sentinel.architecture.layers: '\(duplicates.joined(separator: "', '"))' declared more than once"
            )
        }
        for edge in policy.architecture?.forbidden ?? [] {
            for name in [edge.from, edge.to] where !layerNames.contains(name) {
                throw ApexError.configurationInvalid(
                    reason: "sentinel.architecture.forbidden: '\(name)' is not a declared layer. Declared: \(layerNames.sorted().joined(separator: ", "))"
                )
            }
            guard edge.from != edge.to else {
                throw ApexError.configurationInvalid(
                    reason: "sentinel.architecture.forbidden: layer '\(edge.from)' cannot be forbidden from importing itself"
                )
            }
        }

        for (index, suppression) in (policy.suppressions ?? []).enumerated() {
            guard !suppression.reason.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw ApexError.configurationInvalid(
                    reason: "sentinel.suppressions[\(index)]: a suppression must state a reason"
                )
            }
            // Parsed here so a malformed date is a configuration error rather
            // than something that silently reads as "no expiry".
            _ = try suppression.expiryDate()
            if let path = suppression.path {
                try ApexConfiguration.requireInsideRoot(path, field: "sentinel.suppressions[\(index)].path")
            }
            if let fingerprint = suppression.fingerprint {
                guard fingerprint.count == 16, fingerprint.allSatisfy(\.isHexDigit) else {
                    throw ApexError.configurationInvalid(
                        reason: "sentinel.suppressions[\(index)]: '\(fingerprint)' is not a finding fingerprint, which is 16 hex characters"
                    )
                }
            }
        }
        _ = layerNames
    }

    static func duplicates(in names: [String]) -> [String]? {
        var seen: Set<String> = []
        var repeated: Set<String> = []
        for name in names where !seen.insert(name).inserted { repeated.insert(name) }
        return repeated.isEmpty ? nil : repeated.sorted()
    }
}
