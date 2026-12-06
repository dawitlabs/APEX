import ApexCore
import ApexDiscovery
import ApexEcosystem
import ApexSentinel
import ApexVerification
import Foundation

/// App Transport Security exceptions wide enough to disable it.
public struct AppTransportSecurityRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "apple.ats-arbitrary-loads",
        version: 1,
        title: "App Transport Security is not disabled wholesale",
        description: """
            Parses NSAppTransportSecurity in a source Info.plist with the \
            bounded XML reader and reports NSAllowsArbitraryLoads or \
            NSAllowsArbitraryLoadsInWebContent set to true. Either one turns off \
            the platform's requirement for TLS across the whole app rather than \
            for a named domain.
            """,
        category: .security,
        defaultSeverity: .high,
        defaultFindingCategory: .potentialRisk,
        evidenceQuality: .structured,
        ecosystems: [.swift],
        requiredEvidence: "A source Info.plist in XML form",
        limitations: [
            "A source Info.plist is not the built application's plist. A build setting, an xcconfig, a build phase or a merged plist from a dependency can add or remove this key, and APEX reads neither the build nor the product.",
            "A binary property list is reported as unread, never as clean: APEX does not parse that format.",
            "NSAllowsArbitraryLoads is ignored by iOS 10 and later when NSExceptionDomains is also present, so a finding may describe a key the platform does not honour. It is still reported, because the key says what the project asked for.",
            "An arbitrary-loads exception can be correct, for a developer build or an app that must reach a user-supplied host. This is a risk to justify, not a defect proven.",
        ],
        remediation: """
            Replace the blanket exception with an NSExceptionDomains entry naming the hosts that \
            need it, each with the narrowest exception that works, and keep the blanket key out \
            of release configurations.
            """,
        settingKeys: ["allowDomainExceptions"],
        references: [
            "https://developer.apple.com/documentation/bundleresources/information_property_list/nsapptransportsecurity",
        ]
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        !inventory.configurationFiles.filter { $0.path.hasSuffix("Info.plist") }.isEmpty
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let paths = context.configurationFiles(named: "Info.plist")
        guard !paths.isEmpty else { return .notApplicable("No Info.plist in scope.") }

        var findings: [Finding] = []
        var inspected: [String] = []
        var unread: [String] = []

        for path in paths {
            switch context.files.text(at: path) {
            case .failure(let failure):
                unread.append("\(path): \(failure.describe)")
                continue
            case .success(let text):
                switch PropertyList.read(text) {
                case .failure(let failure):
                    unread.append("\(path) \(failure.describe)")
                    continue
                case .success(let plist):
                    inspected.append(path)
                    guard let ats = plist["NSAppTransportSecurity"]?.dictionaryValue else { continue }
                    let hasNamedExceptions = ats["NSExceptionDomains"] != nil

                    for key in ["NSAllowsArbitraryLoads", "NSAllowsArbitraryLoadsInWebContent", "NSAllowsLocalNetworking"] {
                        guard ats[key]?.booleanValue == true else { continue }
                        if key == "NSAllowsLocalNetworking" {
                            findings.append(
                                finding(
                                    context: context,
                                    path: path,
                                    token: "ats:\(key)",
                                    message: "NSAllowsLocalNetworking is true, which permits plaintext to local hostnames.",
                                    locator: "NSAppTransportSecurity/\(key)",
                                    evidence: "\(key)=true",
                                    severity: .low,
                                    category: .configurationObservation
                                )
                            )
                            continue
                        }
                        var message = "\(key) is true, so App Transport Security is disabled for \(key.contains("WebContent") ? "all web content" : "the whole application")."
                        var extra: [String] = []
                        if hasNamedExceptions {
                            message += " NSExceptionDomains is also present."
                            extra.append("Because NSExceptionDomains is present, iOS 10 and later ignore this key; the finding records what the project declared, not what the platform does.")
                        }
                        findings.append(
                            finding(
                                context: context,
                                path: path,
                                token: "ats:\(key)",
                                message: message,
                                locator: "NSAppTransportSecurity/\(key)",
                                evidence: "\(key)=true",
                                severity: context.settings(for: Self.descriptor.id).allowDomainExceptions == true && hasNamedExceptions ? .medium : .high,
                                extraLimitations: extra
                            )
                        )
                    }
                }
            }
        }

        if inspected.isEmpty {
            return RuleResult(
                outcome: .inconclusive,
                summary: "None of the \(paths.count) Info.plist file\(paths.count == 1 ? "" : "s") in scope could be read as XML.",
                limitations: unread
            )
        }
        if !findings.isEmpty {
            return RuleResult(
                outcome: .findings,
                findings: findings,
                summary: "\(findings.count) App Transport Security exception\(findings.count == 1 ? "" : "s") in \(inspected.count) property list\(inspected.count == 1 ? "" : "s").",
                limitations: unread,
                inspectedPaths: inspected
            )
        }
        if !unread.isEmpty {
            return RuleResult(
                outcome: .inconclusive,
                summary: "No blanket exception in the \(inspected.count) plist\(inspected.count == 1 ? "" : "s") read, but \(unread.count) could not be read.",
                limitations: unread,
                inspectedPaths: inspected
            )
        }
        return .passed("No blanket App Transport Security exception in \(inspected.count) property list\(inspected.count == 1 ? "" : "s").", inspected: inspected)
    }
}

/// The Apple-platform Sentinel rules, composed by the CLI.
public enum AppleSentinelRules {
    public static let all: [any SentinelRule] = [AppTransportSecurityRule()]
}
