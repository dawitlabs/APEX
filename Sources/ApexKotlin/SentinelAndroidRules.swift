import ApexCore
import ApexDiscovery
import ApexSentinel
import ApexVerification
import Foundation

/// Shared reading of a source `AndroidManifest.xml`.
///
/// Every rule here repeats the same limitation, and it is the one that matters:
/// a source manifest is **not** the merged manifest. Gradle merges the
/// application manifest with every library's, applies build-type overlays and
/// manifest placeholders, and the result is what ships. APEX reads neither
/// Gradle nor the merged output, so a finding describes what this file asks for.
enum AndroidManifestReader {
    struct Document {
        var root: XMLNode
        var application: XMLNode?
    }

    enum ReadFailure: Error, Equatable {
        case refused(String)
        case notAManifest(String)

        var describe: String {
            switch self {
            case .refused(let detail): return "was refused by the bounded XML reader: \(detail)"
            case .notAManifest(let detail): return "is not an Android manifest: \(detail)"
            }
        }
    }

    static func read(_ text: String) -> Result<Document, ReadFailure> {
        guard let data = text.data(using: .utf8) else {
            return .failure(.notAManifest("not valid UTF-8"))
        }
        let root: XMLNode
        do {
            root = try XMLReader.parse(data)
        } catch let error as XMLReaderError {
            return .failure(.refused(error.description))
        } catch {
            return .failure(.refused(String(describing: error)))
        }
        guard root.name == "manifest" else {
            return .failure(.notAManifest("root element is '\(root.name)', not 'manifest'"))
        }
        return .success(Document(root: root, application: root.children(named: "application").first))
    }

    static let sourceManifestLimitation =
        "A source AndroidManifest.xml is not the merged manifest that ships. Gradle merges library manifests, applies build-type overlays and substitutes manifest placeholders, and APEX reads none of those, so this describes what the file declares."

    static let placeholderLimitation =
        "An attribute whose value is a manifest placeholder such as ${debuggable} cannot be resolved without evaluating Gradle, and is reported as an observation rather than a setting."
}

/// `android:usesCleartextTraffic="true"` in a source manifest.
public struct AndroidCleartextTrafficRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "android.cleartext-traffic",
        version: 1,
        title: "Cleartext traffic is not permitted application-wide",
        description: """
            Parses a source AndroidManifest.xml and reports \
            android:usesCleartextTraffic="true" on the application element, \
            which re-enables plaintext HTTP for the whole app on API 28 and \
            later, where the platform default is to refuse it.
            """,
        category: .security,
        defaultSeverity: .high,
        defaultFindingCategory: .potentialRisk,
        evidenceQuality: .structured,
        ecosystems: [.kotlin],
        requiredEvidence: "A source AndroidManifest.xml",
        limitations: [
            AndroidManifestReader.sourceManifestLimitation,
            "The attribute is ignored when a network security configuration is also declared, so the effective setting may differ from this one. When both are present the finding says so.",
            "Permitting cleartext can be correct, for an app talking to a device on the local network or a developer build. This is a risk to justify, not a defect proven.",
            AndroidManifestReader.placeholderLimitation,
        ],
        remediation: """
            Remove the attribute and declare a network security configuration permitting cleartext \
            only for the domains that need it, or keep the attribute in a debug manifest only.
            """,
        references: ["https://developer.android.com/privacy-and-security/risks/cleartext"]
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        inventory.manifests.contains { $0.path.hasSuffix(EcosystemSignatures.androidManifest) }
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        AndroidManifestRuleRunner.run(
            rule: self,
            context: context,
            inspect: { document, path, emit in
                guard let application = document.application else { return }
                guard let raw = application.attribute("android:usesCleartextTraffic") else { return }
                if raw.hasPrefix("${") {
                    emit(
                        finding(
                            context: context,
                            path: path,
                            token: "cleartext:placeholder",
                            message: "android:usesCleartextTraffic is set from the manifest placeholder '\(raw)', whose value is decided by Gradle.",
                            locator: "manifest/application@android:usesCleartextTraffic",
                            evidence: "android:usesCleartextTraffic=\(raw)",
                            severity: .informational,
                            category: .configurationObservation
                        )
                    )
                    return
                }
                guard raw.lowercased() == "true" else { return }
                let hasNetworkConfig = application.attribute("android:networkSecurityConfig") != nil
                var message = "android:usesCleartextTraffic is true, permitting plaintext HTTP across the application."
                var extra: [String] = []
                if hasNetworkConfig {
                    message += " A network security configuration is also declared."
                    extra.append("Because android:networkSecurityConfig is also set, the platform uses that file and ignores this attribute. The finding records what the manifest declares.")
                }
                emit(
                    finding(
                        context: context,
                        path: path,
                        token: "cleartext:true",
                        message: message,
                        locator: "manifest/application@android:usesCleartextTraffic",
                        evidence: "android:usesCleartextTraffic=\(raw)",
                        severity: hasNetworkConfig ? .medium : .high,
                        extraLimitations: extra
                    )
                )
            },
            cleanSummary: { count in "No application-wide cleartext permission in \(count) source manifest\(count == 1 ? "" : "s")." }
        )
    }
}

/// `android:debuggable="true"` in a source manifest.
public struct AndroidDebuggableRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "android.debuggable-manifest",
        version: 1,
        title: "Debuggable is not declared in a source manifest",
        description: """
            Reports android:debuggable on the application element of a source \
            manifest. Gradle sets this from the build type, so declaring it in \
            the manifest at all overrides that mechanism, and declaring it true \
            in a manifest that reaches a release build makes the app's data and \
            process readable on any device.
            """,
        category: .security,
        defaultSeverity: .critical,
        defaultFindingCategory: .potentialRisk,
        evidenceQuality: .structured,
        ecosystems: [.kotlin],
        requiredEvidence: "A source AndroidManifest.xml",
        limitations: [
            AndroidManifestReader.sourceManifestLimitation,
            "A debuggable attribute in src/debug/AndroidManifest.xml is correct and expected. APEX reports the source set it was found in and lowers the severity, but it cannot know which variants a build produces.",
            "The attribute being absent is the right answer and is not evidence that release builds are not debuggable: that is decided by the build type.",
            AndroidManifestReader.placeholderLimitation,
        ],
        remediation: """
            Delete the attribute and let the build type decide, which is what debuggable true in a \
            debug build and false in release means. If a debuggable manifest is needed for local \
            work, put it in src/debug/.
            """,
        references: ["https://developer.android.com/privacy-and-security/risks/android-debuggable"]
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        inventory.manifests.contains { $0.path.hasSuffix(EcosystemSignatures.androidManifest) }
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        AndroidManifestRuleRunner.run(
            rule: self,
            context: context,
            inspect: { document, path, emit in
                guard let application = document.application else { return }
                guard let raw = application.attribute("android:debuggable") else { return }
                // A debug source set is where this belongs, so finding it there
                // is an observation and not a risk.
                let isDebugSourceSet = path.contains("/debug/") || path.contains("/src/debug")
                if raw.hasPrefix("${") {
                    emit(
                        finding(
                            context: context,
                            path: path,
                            token: "debuggable:placeholder",
                            message: "android:debuggable is set from the manifest placeholder '\(raw)', whose value is decided by Gradle.",
                            locator: "manifest/application@android:debuggable",
                            evidence: "android:debuggable=\(raw)",
                            severity: .informational,
                            category: .configurationObservation
                        )
                    )
                    return
                }
                let isTrue = raw.lowercased() == "true"
                emit(
                    finding(
                        context: context,
                        path: path,
                        token: "debuggable:\(raw.lowercased())",
                        message: isDebugSourceSet
                            ? "android:debuggable is \(raw) in a debug source set, which is where it belongs."
                            : isTrue
                                ? "android:debuggable is true in a source manifest, which overrides the build type and makes any build from this manifest debuggable."
                                : "android:debuggable is declared as \(raw) in the manifest, which overrides the build type rather than letting it decide.",
                        locator: "manifest/application@android:debuggable",
                        evidence: "android:debuggable=\(raw)",
                        severity: isDebugSourceSet ? .informational : (isTrue ? .critical : .low),
                        category: isDebugSourceSet || !isTrue ? .configurationObservation : .potentialRisk
                    )
                )
            },
            cleanSummary: { count in "No debuggable attribute in \(count) source manifest\(count == 1 ? "" : "s"); the build type decides." }
        )
    }
}

/// `cleartextTrafficPermitted="true"` in a network security configuration.
public struct AndroidNetworkSecurityConfigRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "android.network-security-cleartext",
        version: 1,
        title: "Network security configuration does not permit cleartext broadly",
        description: """
            Parses a network_security_config.xml and reports \
            cleartextTrafficPermitted="true" on base-config, which applies to \
            every destination, and on a domain-config whose domain is broad. A \
            base-config permission is the network security configuration \
            equivalent of turning the platform's TLS requirement off.
            """,
        category: .security,
        defaultSeverity: .high,
        defaultFindingCategory: .potentialRisk,
        evidenceQuality: .structured,
        ecosystems: [.kotlin],
        requiredEvidence: "res/xml/network_security_config.xml",
        limitations: [
            "APEX does not check that the manifest actually references this file. A configuration present but unreferenced has no effect, and one referenced under another name is not found by this rule.",
            "A domain-config permitting cleartext for a named host can be entirely correct, for a device on the local network or a legacy endpoint. Only base-config and loopback-free broad domains are reported above informational.",
            "Which configuration applies can depend on the build variant, and APEX reads no build files.",
        ],
        remediation: """
            Remove cleartextTrafficPermitted from base-config and add a domain-config for each host \
            that genuinely needs plaintext, with includeSubdomains only where it is required.
            """,
        references: ["https://developer.android.com/privacy-and-security/security-config"]
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        inventory.configurationFiles.contains { $0.path.hasSuffix("network_security_config.xml") }
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let paths = context.configurationFiles(named: "network_security_config.xml")
        guard !paths.isEmpty else { return .notApplicable("No network security configuration in scope.") }

        var findings: [Finding] = []
        var inspected: [String] = []
        var unread: [String] = []

        for path in paths {
            switch context.files.text(at: path) {
            case .failure(let failure):
                unread.append("\(path): \(failure.describe)")
                continue
            case .success(let text):
                guard let data = text.data(using: .utf8) else {
                    unread.append("\(path): is not valid UTF-8")
                    continue
                }
                let root: XMLNode
                do {
                    root = try XMLReader.parse(data)
                } catch let error as XMLReaderError {
                    unread.append("\(path): was refused by the bounded XML reader: \(error.description)")
                    continue
                } catch {
                    unread.append("\(path): \(error)")
                    continue
                }
                guard root.name == "network-security-config" else {
                    unread.append("\(path): root element is '\(root.name)', not 'network-security-config'")
                    continue
                }
                inspected.append(path)

                for base in root.children(named: "base-config")
                where base.attribute("cleartextTrafficPermitted")?.lowercased() == "true" {
                    findings.append(
                        finding(
                            context: context,
                            path: path,
                            token: "base-config:cleartext",
                            message: "base-config permits cleartext traffic, which applies to every destination the app connects to.",
                            locator: "network-security-config/base-config@cleartextTrafficPermitted",
                            evidence: "cleartextTrafficPermitted=true"
                        )
                    )
                }

                for domainConfig in root.children(named: "domain-config")
                where domainConfig.attribute("cleartextTrafficPermitted")?.lowercased() == "true" {
                    let domains = domainConfig.children(named: "domain").map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    let named = domains.filter { !$0.isEmpty }
                    guard !named.isEmpty else {
                        findings.append(
                            finding(
                                context: context,
                                path: path,
                                token: "domain-config:cleartext:unnamed",
                                message: "A domain-config permits cleartext traffic but names no domain.",
                                locator: "network-security-config/domain-config@cleartextTrafficPermitted",
                                evidence: "cleartextTrafficPermitted=true with no <domain>",
                                severity: .medium
                            )
                        )
                        continue
                    }
                    for domain in named.sorted() {
                        let isLocal = domain == "localhost" || domain == "127.0.0.1" || domain.hasSuffix(".local")
                        findings.append(
                            finding(
                                context: context,
                                path: path,
                                token: "domain-config:cleartext:\(domain)",
                                message: isLocal
                                    ? "A domain-config permits cleartext traffic to '\(domain)', which is a local destination."
                                    : "A domain-config permits cleartext traffic to '\(domain)'.",
                                locator: "network-security-config/domain-config/domain[\(domain)]",
                                evidence: "domain=\(domain) cleartextTrafficPermitted=true",
                                severity: isLocal ? .informational : .low,
                                category: .configurationObservation
                            )
                        )
                    }
                }
            }
        }

        if inspected.isEmpty {
            return RuleResult(
                outcome: .inconclusive,
                summary: "None of the \(paths.count) network security configuration\(paths.count == 1 ? "" : "s") in scope could be read.",
                limitations: unread
            )
        }
        if !findings.isEmpty {
            return RuleResult(
                outcome: .findings,
                findings: findings,
                summary: "\(findings.count) cleartext permission\(findings.count == 1 ? "" : "s") in \(inspected.count) network security configuration\(inspected.count == 1 ? "" : "s").",
                limitations: unread,
                inspectedPaths: inspected
            )
        }
        if !unread.isEmpty {
            return RuleResult(
                outcome: .inconclusive,
                summary: "No cleartext permission found, but \(unread.count) configuration\(unread.count == 1 ? "" : "s") could not be read.",
                limitations: unread,
                inspectedPaths: inspected
            )
        }
        return .passed("No cleartext permission in \(inspected.count) network security configuration\(inspected.count == 1 ? "" : "s").", inspected: inspected)
    }
}

/// Shared manifest reading, so the two manifest rules handle an unreadable or
/// non-manifest file identically and neither can report a pass over a file it
/// failed to parse.
enum AndroidManifestRuleRunner {
    static func run<Rule: SentinelRule>(
        rule: Rule,
        context: RuleContext,
        inspect: (AndroidManifestReader.Document, String, (Finding) -> Void) -> Void,
        cleanSummary: (Int) -> String
    ) -> RuleResult {
        let paths = context.manifests(named: EcosystemSignatures.androidManifest)
        guard !paths.isEmpty else { return .notApplicable("No Android manifest in scope.") }

        var findings: [Finding] = []
        var inspected: [String] = []
        var unread: [String] = []

        for path in paths {
            switch context.files.text(at: path) {
            case .failure(let failure):
                unread.append("\(path): \(failure.describe)")
            case .success(let text):
                switch AndroidManifestReader.read(text) {
                case .failure(let failure):
                    unread.append("\(path) \(failure.describe)")
                case .success(let document):
                    inspected.append(path)
                    inspect(document, path) { findings.append($0) }
                }
            }
        }

        if inspected.isEmpty {
            return RuleResult(
                outcome: .inconclusive,
                summary: "None of the \(paths.count) Android manifest\(paths.count == 1 ? "" : "s") in scope could be parsed.",
                limitations: unread
            )
        }
        if !findings.isEmpty {
            return RuleResult(
                outcome: .findings,
                findings: findings,
                summary: "\(findings.count) finding\(findings.count == 1 ? "" : "s") in \(inspected.count) source manifest\(inspected.count == 1 ? "" : "s").",
                limitations: unread,
                inspectedPaths: inspected
            )
        }
        if !unread.isEmpty {
            return RuleResult(
                outcome: .inconclusive,
                summary: "Nothing found in the \(inspected.count) manifest\(inspected.count == 1 ? "" : "s") read, but \(unread.count) could not be parsed.",
                limitations: unread,
                inspectedPaths: inspected
            )
        }
        return .passed(cleanSummary(inspected.count), inspected: inspected)
    }
}

/// The Android and Kotlin Sentinel rules, composed by the CLI.
public enum AndroidSentinelRules {
    public static let all: [any SentinelRule] = [
        AndroidCleartextTrafficRule(),
        AndroidDebuggableRule(),
        AndroidNetworkSecurityConfigRule(),
    ]
}
