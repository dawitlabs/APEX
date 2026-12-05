import Foundation

/// How much the finding would matter if it is real.
///
/// Severity is the owner's question — how bad is this — and is deliberately
/// separate from `EvidenceQuality`, which is APEX's question: how sure are we
/// that it is there at all. A critical finding read out of a comment is still
/// only lexical evidence, and a low-severity finding read out of structured XML
/// is still structural.
public enum FindingSeverity: String, Codable, Sendable, CaseIterable, Comparable {
    case critical
    case high
    case medium
    case low
    case informational

    /// Ordered worst-first, so sorting a findings list puts the worst first.
    public var rank: Int {
        switch self {
        case .critical: return 0
        case .high: return 1
        case .medium: return 2
        case .low: return 3
        case .informational: return 4
        }
    }

    public static func < (lhs: FindingSeverity, rhs: FindingSeverity) -> Bool {
        lhs.rank < rhs.rank
    }

    public static func parse(_ raw: String) throws -> FindingSeverity {
        guard let severity = FindingSeverity(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown severity '\(raw)'. Available: \(FindingSeverity.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return severity
    }
}

/// A key whose name is not known at compile time, so every key actually present
/// in a JSON object can be enumerated and an unknown one refused. Swift's
/// generated `Codable` silently ignores keys it does not recognise, which for a
/// policy intended to gate a merge is the wrong default: a misspelled rule
/// setting would simply not apply.
struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// Settings one rule accepts. One shape for every rule, with each rule
/// declaring which keys it reads, so a setting written under the wrong rule is
/// refused rather than ignored.
public struct RuleSettings: Codable, Equatable, Sendable {
    /// `presentKeys` records what the file carried, for per-rule validation; it
    /// is not part of the value, so two settings that mean the same thing are
    /// equal whether they came from a file or from code.
    public static func == (lhs: RuleSettings, rhs: RuleSettings) -> Bool {
        lhs.requireChecksum == rhs.requireChecksum
            && lhs.allowedInsecureHosts == rhs.allowedInsecureHosts
            && lhs.requireLockfileFor == rhs.requireLockfileFor
            && lhs.allowDomainExceptions == rhs.allowDomainExceptions
    }

    /// `supply.gradle-wrapper-checksum`: whether a wrapper must declare
    /// `distributionSha256Sum`. Off by default: Gradle does not require it and
    /// APEX does not invent a policy the owner did not state.
    public var requireChecksum: Bool?
    /// `supply.insecure-repository`: hosts where plain HTTP is accepted, such
    /// as a loopback mirror.
    public var allowedInsecureHosts: [String]?
    /// `supply.missing-lockfile`: ecosystems whose components must commit a
    /// lockfile. Empty or absent means the rule reports nothing.
    public var requireLockfileFor: [String]?
    /// `apple.ats-arbitrary-loads`: whether an exception limited to named
    /// domains is accepted.
    public var allowDomainExceptions: Bool?

    public init(
        requireChecksum: Bool? = nil,
        allowedInsecureHosts: [String]? = nil,
        requireLockfileFor: [String]? = nil,
        allowDomainExceptions: Bool? = nil
    ) {
        self.requireChecksum = requireChecksum
        self.allowedInsecureHosts = allowedInsecureHosts
        self.requireLockfileFor = requireLockfileFor
        self.allowDomainExceptions = allowDomainExceptions
    }

    public static let empty = RuleSettings()

    enum CodingKeys: String, CodingKey {
        case requireChecksum, allowedInsecureHosts, requireLockfileFor
        case allowDomainExceptions
    }

    public static let knownKeys: Set<String> = Set(CodingKeys.allCases.map(\.rawValue))

    /// The keys this object actually carried, so the validator can check them
    /// against the rule that owns them.
    public var presentKeys: Set<String> = []

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requireChecksum = try container.decodeIfPresent(Bool.self, forKey: .requireChecksum)
        allowedInsecureHosts = try container.decodeIfPresent([String].self, forKey: .allowedInsecureHosts)
        requireLockfileFor = try container.decodeIfPresent([String].self, forKey: .requireLockfileFor)
        allowDomainExceptions = try container.decodeIfPresent(Bool.self, forKey: .allowDomainExceptions)

        let raw = try decoder.container(keyedBy: AnyCodingKey.self)
        let keys = Set(raw.allKeys.map(\.stringValue))
        let unknown = keys.subtracting(Self.knownKeys).sorted()
        guard unknown.isEmpty else {
            throw ApexError.configurationInvalid(
                reason: "sentinel.ruleSettings: unknown setting\(unknown.count == 1 ? "" : "s") \(unknown.map { "'\($0)'" }.joined(separator: ", ")). Known: \(Self.knownKeys.sorted().joined(separator: ", "))"
            )
        }
        presentKeys = keys
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(requireChecksum, forKey: .requireChecksum)
        try container.encodeIfPresent(allowedInsecureHosts, forKey: .allowedInsecureHosts)
        try container.encodeIfPresent(requireLockfileFor, forKey: .requireLockfileFor)
        try container.encodeIfPresent(allowDomainExceptions, forKey: .allowDomainExceptions)
    }
}

extension RuleSettings.CodingKeys: CaseIterable {}

/// A named set of paths the owner calls an architectural layer.
///
/// Declared, never inferred: `Sources/Foo` is a SwiftPM convention, not a
/// statement that Foo is a layer. Without this configuration the architecture
/// rules produce nothing at all.
public struct ArchitectureLayer: Codable, Equatable, Sendable {
    public var name: String
    /// Project-relative directory prefixes that make up the layer.
    public var paths: [String]
    /// Module names this layer's sources are compiled into, when the owner
    /// knows them. Used to resolve an import to a layer; without it an import
    /// is matched against layer names.
    public var modules: [String]?

    public init(name: String, paths: [String], modules: [String]? = nil) {
        self.name = name
        self.paths = paths
        self.modules = modules
    }

    /// Every name an import could use to refer to this layer.
    public var importNames: [String] {
        var names = modules ?? []
        if names.isEmpty { names = [name] }
        return names
    }
}

/// One forbidden edge in the declared layer graph.
public struct ForbiddenDependency: Codable, Equatable, Sendable {
    public var from: String
    public var to: String
    /// Why, shown in the finding. The owner's reason is better than any APEX
    /// could generate.
    public var reason: String?

    public init(from: String, to: String, reason: String? = nil) {
        self.from = from
        self.to = to
        self.reason = reason
    }
}

public struct ArchitecturePolicy: Codable, Equatable, Sendable {
    public var layers: [ArchitectureLayer]
    public var forbidden: [ForbiddenDependency]
    /// Report a cycle between declared layers. On by default once layers exist,
    /// because a cycle in a declared graph is a defect on the graph's own terms.
    public var detectCycles: Bool?

    public init(layers: [ArchitectureLayer] = [], forbidden: [ForbiddenDependency] = [], detectCycles: Bool? = nil) {
        self.layers = layers
        self.forbidden = forbidden
        self.detectCycles = detectCycles
    }

    public var isConfigured: Bool { !layers.isEmpty }

    /// The layer owning a project-relative path, longest prefix first so a
    /// nested layer wins over its parent.
    public func layer(forPath path: String) -> ArchitectureLayer? {
        var best: (ArchitectureLayer, Int)?
        for layer in layers {
            for prefix in layer.paths {
                let normalized = prefix.hasSuffix("/") ? String(prefix.dropLast()) : prefix
                guard path == normalized || path.hasPrefix(normalized + "/") else { continue }
                if best == nil || normalized.count > best!.1 { best = (layer, normalized.count) }
            }
        }
        return best?.0
    }

    /// The layer an import refers to, or nil when the import names something
    /// outside the declared graph, which is not a violation of it.
    public func layer(forImport module: String) -> ArchitectureLayer? {
        for layer in layers where layer.importNames.contains(module) { return layer }
        // A Kotlin import names a class inside a package, so match the longest
        // declared package prefix.
        var best: (ArchitectureLayer, Int)?
        for layer in layers {
            for name in layer.importNames where module == name || module.hasPrefix(name + ".") {
                if best == nil || name.count > best!.1 { best = (layer, name.count) }
            }
        }
        return best?.0
    }
}

/// One accepted finding, with why and for how long.
public struct Suppression: Codable, Equatable, Sendable {
    public var ruleID: String
    /// Project-relative path or directory prefix. Absent means the whole
    /// project, which is refused for a critical rule.
    public var path: String?
    public var componentID: String?
    /// A specific finding. Preferred over a path, because it cannot widen.
    public var fingerprint: String?
    public var reason: String
    public var issueReference: String?
    /// After this date the suppression stops applying and is reported.
    /// Date-only, `yyyy-MM-dd`.
    public var expiresOn: String?
    public var approvedBy: String?

    public init(
        ruleID: String,
        path: String? = nil,
        componentID: String? = nil,
        fingerprint: String? = nil,
        reason: String,
        issueReference: String? = nil,
        expiresOn: String? = nil,
        approvedBy: String? = nil
    ) {
        self.ruleID = ruleID
        self.path = path
        self.componentID = componentID
        self.fingerprint = fingerprint
        self.reason = reason
        self.issueReference = issueReference
        self.expiresOn = expiresOn
        self.approvedBy = approvedBy
    }

    /// Parsed `expiresOn`, or nil when absent. An unparseable date is a
    /// validation error, not an absent expiry, so it never reads as "never
    /// expires".
    public func expiryDate() throws -> Date? {
        guard let expiresOn else { return nil }
        guard let date = Suppression.dateFormatter.date(from: expiresOn) else {
            throw ApexError.configurationInvalid(
                reason: "sentinel.suppressions: '\(expiresOn)' is not a date in yyyy-MM-dd form (rule \(ruleID))"
            )
        }
        return date
    }

    public static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    /// A path with no separator and a `*` would match across the whole tree.
    /// Suppressing a whole rule everywhere is what a `disabledRules` entry is
    /// for, where it is visible as a disabled rule rather than hidden as an
    /// accepted finding.
    public var isBroad: Bool {
        guard let path else { return fingerprint == nil && componentID == nil }
        return path == "*" || path == "**" || path.isEmpty || path == "." || path == "/"
    }
}

/// The gate: which findings stop the build.
public enum FailureThreshold: String, Codable, Sendable, CaseIterable {
    case critical
    case high
    case medium
    case low
    case informational
    /// Nothing fails the gate on severity. Incomplete mandatory analysis still
    /// does.
    case never

    public func fails(_ severity: FindingSeverity) -> Bool {
        switch self {
        case .never: return false
        case .critical: return severity == .critical
        case .high: return severity.rank <= FindingSeverity.high.rank
        case .medium: return severity.rank <= FindingSeverity.medium.rank
        case .low: return severity.rank <= FindingSeverity.low.rank
        case .informational: return true
        }
    }

    public static func parse(_ raw: String) throws -> FailureThreshold {
        guard let value = FailureThreshold(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown failOn '\(raw)'. Available: \(FailureThreshold.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return value
    }
}

/// The Sentinel section of `.apex/config.json`, added in configuration schema 3.
///
/// Additive, like every schema change before it
/// ([ADR 0009](../../Documentation/decisions/0009-additive-schema-versioning.md)):
/// a schema 1 or 2 configuration has no `sentinel` key and audits with the
/// default policy, which enables every applicable rule that needs no
/// configuration.
public struct SentinelPolicy: Codable, Equatable, Sendable {
    /// Rules to run. Absent means every applicable rule.
    public var enabledRules: [String]?
    /// Rules not to run. A disabled rule is reported as `skipped` and its
    /// previously accepted findings are **not** reported as resolved.
    public var disabledRules: [String]?
    public var severityOverrides: [String: String]?
    public var ruleSettings: [String: RuleSettings]?
    /// Project-relative prefixes to analyse. Absent means everything discovery
    /// found.
    public var includePaths: [String]?
    public var excludePaths: [String]?
    public var architecture: ArchitecturePolicy?
    /// Verification check ids that must have passing evidence, read by
    /// `policy.missing-verification`.
    public var requiredVerificationChecks: [String]?
    /// Rules whose incomplete execution fails the gate. An incomplete audit of
    /// a mandatory rule is never a pass.
    public var mandatoryRules: [String]?
    public var failOn: String?
    public var baselinePath: String?
    /// Require a baseline to exist. Stops a CI lane from quietly auditing with
    /// no baseline after someone deletes the file.
    public var requireBaseline: Bool?
    public var suppressions: [Suppression]?

    public init(
        enabledRules: [String]? = nil,
        disabledRules: [String]? = nil,
        severityOverrides: [String: String]? = nil,
        ruleSettings: [String: RuleSettings]? = nil,
        includePaths: [String]? = nil,
        excludePaths: [String]? = nil,
        architecture: ArchitecturePolicy? = nil,
        requiredVerificationChecks: [String]? = nil,
        mandatoryRules: [String]? = nil,
        failOn: String? = nil,
        baselinePath: String? = nil,
        requireBaseline: Bool? = nil,
        suppressions: [Suppression]? = nil
    ) {
        self.enabledRules = enabledRules
        self.disabledRules = disabledRules
        self.severityOverrides = severityOverrides
        self.ruleSettings = ruleSettings
        self.includePaths = includePaths
        self.excludePaths = excludePaths
        self.architecture = architecture
        self.requiredVerificationChecks = requiredVerificationChecks
        self.mandatoryRules = mandatoryRules
        self.failOn = failOn
        self.baselinePath = baselinePath
        self.requireBaseline = requireBaseline
        self.suppressions = suppressions
    }

    public static let `default` = SentinelPolicy()
    public static let defaultBaselinePath = ".apex/sentinel-baseline.json"

    public var resolvedBaselinePath: String { baselinePath ?? Self.defaultBaselinePath }

    public var threshold: FailureThreshold {
        guard let failOn, let parsed = FailureThreshold(rawValue: failOn.lowercased()) else { return .high }
        return parsed
    }

    public func settings(for ruleID: String) -> RuleSettings {
        ruleSettings?[ruleID] ?? .empty
    }

    public func severity(for ruleID: String, default fallback: FindingSeverity) -> FindingSeverity {
        guard let raw = severityOverrides?[ruleID], let parsed = FindingSeverity(rawValue: raw.lowercased()) else {
            return fallback
        }
        return parsed
    }

    public func isMandatory(_ ruleID: String) -> Bool {
        mandatoryRules?.contains(ruleID) ?? false
    }

    /// A stable identity for the policy, so a baseline recorded under one
    /// policy is not silently reused under another. Hashes only the fields that
    /// change which findings exist, not cosmetic ones.
    public var identity: String {
        var parts: [String] = []
        parts.append((enabledRules ?? []).sorted().joined(separator: ","))
        parts.append((disabledRules ?? []).sorted().joined(separator: ","))
        parts.append((severityOverrides ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))
        parts.append((includePaths ?? []).sorted().joined(separator: ","))
        parts.append((excludePaths ?? []).sorted().joined(separator: ","))
        parts.append((architecture?.layers ?? []).map { "\($0.name):\($0.paths.sorted().joined(separator: "|"))" }.sorted().joined(separator: ","))
        parts.append((architecture?.forbidden ?? []).map { "\($0.from)->\($0.to)" }.sorted().joined(separator: ","))
        if let settings = ruleSettings {
            let encoder = ApexJSON.encoder()
            let rendered = settings.sorted { $0.key < $1.key }.map { key, value -> String in
                let data = (try? encoder.encode(value)) ?? Data()
                return key + "=" + String(decoding: data, as: UTF8.self)
            }
            parts.append(rendered.joined(separator: ","))
        }
        return FindingFingerprint.hash(parts.joined(separator: "\n"))
    }
}
