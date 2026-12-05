import ApexCore
import ApexDiscovery
import Foundation

/// A URL found in a file, with where it was.
struct LocatedURL: Equatable {
    var scheme: String
    /// The authority with any userinfo and port removed, lowercased: what a
    /// loopback check and an allow-list are both asking about. A port left on
    /// the end makes `127.0.0.1:8081` fail to match `127.0.0.1`, which once
    /// made this rule report a loopback host while its own limitation text
    /// said loopback hosts are not reported.
    var host: String
    /// Kept so evidence can show the endpoint as written.
    var port: String?

    /// Host and port together, for evidence. Never the userinfo.
    var endpoint: String { port.map { "\(host):\($0)" } ?? host }
    /// Everything before the host, as written, so evidence shows the real text.
    var raw: String
    var line: Int
    var column: Int
    /// `user:password@` if the URL carried credentials, never rendered.
    var userInfo: String?
}

/// Finds `scheme://…` occurrences and splits off the userinfo.
///
/// Deliberately not a URL validator: the question is only whether a project
/// declares a plaintext endpoint or embeds a credential, and both are visible
/// from the scheme and the authority.
enum URLScanner {
    static let schemes = ["http", "https", "ftp", "file", "git", "ssh"]

    static func urls(in line: CodeLine) -> [LocatedURL] {
        let characters = Array(line.codeAndStrings)
        var result: [LocatedURL] = []
        var index = 0
        while index < characters.count {
            guard characters[index] == ":",
                  index + 2 < characters.count,
                  characters[index + 1] == "/",
                  characters[index + 2] == "/"
            else {
                index += 1
                continue
            }
            // Walk back over the scheme.
            var start = index
            while start > 0 {
                let previous = characters[start - 1]
                guard previous.isLetter || previous.isNumber || previous == "+" || previous == "-" || previous == "." else { break }
                start -= 1
            }
            let scheme = String(characters[start..<index]).lowercased()
            guard schemes.contains(scheme) else {
                index += 3
                continue
            }
            // Authority runs to the next delimiter.
            var end = index + 3
            while end < characters.count {
                let character = characters[end]
                if character == "/" || character == "\"" || character == "'" || character == " " || character == ")" || character == "," || character == ";" {
                    break
                }
                end += 1
            }
            let authority = String(characters[(index + 3)..<end])
            var hostAndPort = authority
            var userInfo: String?
            if let at = authority.lastIndex(of: "@") {
                userInfo = String(authority[authority.startIndex..<at])
                hostAndPort = String(authority[authority.index(after: at)...])
            }
            let (host, port) = Self.splitPort(hostAndPort)
            result.append(
                LocatedURL(
                    scheme: scheme,
                    host: host.lowercased(),
                    port: port,
                    raw: String(characters[start..<end]),
                    line: line.number,
                    column: start + 1,
                    userInfo: userInfo
                )
            )
            index = end
        }
        return result
    }

    /// Splits a trailing `:port`. A bracketed IPv6 literal keeps its colons,
    /// so the split is taken after the closing bracket only.
    static func splitPort(_ hostAndPort: String) -> (host: String, port: String?) {
        if hostAndPort.hasPrefix("[") {
            guard let close = hostAndPort.firstIndex(of: "]") else { return (hostAndPort, nil) }
            let host = String(hostAndPort[...close])
            let rest = hostAndPort[hostAndPort.index(after: close)...]
            guard rest.hasPrefix(":") else { return (host, nil) }
            return (host, String(rest.dropFirst()))
        }
        guard let colon = hostAndPort.lastIndex(of: ":") else { return (hostAndPort, nil) }
        let port = String(hostAndPort[hostAndPort.index(after: colon)...])
        guard !port.isEmpty, port.allSatisfy(\.isNumber) else { return (hostAndPort, nil) }
        return (String(hostAndPort[..<colon]), port)
    }

    /// Hosts that are not reachable off the machine, where plain HTTP carries
    /// no transport risk worth a finding.
    static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "::1", "0.0.0.0", "[::1]"]
}

/// Build scripts a rule may read as text.
enum BuildScriptFiles {
    static let names: Set<String> = [
        "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts",
        "init.gradle", "init.gradle.kts", "Podfile",
    ]

    /// The build system each script name belongs to, so a Gradle script is not
    /// also read as part of a Swift package that happens to share its
    /// directory. Without this, a repository with a Package.swift and a
    /// build.gradle.kts in one folder has two components rooted at the same
    /// path, both claim the same script, and one defect is reported twice with
    /// two different fingerprints.
    static let buildSystems: [String: BuildSystem] = [
        "build.gradle": .gradle, "build.gradle.kts": .gradle,
        "settings.gradle": .gradle, "settings.gradle.kts": .gradle,
        "init.gradle": .gradle, "init.gradle.kts": .gradle,
        "Podfile": .cocoapods,
    ]

    static func paths(in context: RuleContext) -> [String] {
        let componentSystems = context.component?.buildSystems
        let all = context.inventory.manifests.map(\.path).filter { path in
            let name = (path as NSString).lastPathComponent
            guard let scriptSystem = buildSystems[name] else { return false }
            guard let componentSystems else { return true }
            return componentSystems.contains(scriptSystem)
        }
        return context.scoped(all).sorted()
    }

    /// True when this component's build system owns at least one script this
    /// rule can read.
    static func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        let owned = Set(inventory.manifests.compactMap { buildSystems[($0.path as NSString).lastPathComponent] })
        guard let componentSystems = component?.buildSystems else { return !owned.isEmpty }
        return !owned.isDisjoint(with: componentSystems)
    }

    /// Gradle Kotlin scripts lex as Kotlin. Groovy scripts share the comment
    /// and string forms this lexer handles, which is all these rules need from
    /// them; the Groovy-only forms it does not know (slashy strings, dollar
    /// slashy) would at worst leave a URL unfound, never invent one.
    static func lexer(for path: String) -> SourceLexer {
        SourceLexer(language: .kotlin)
    }
}

// MARK: - supply.gradle-wrapper-checksum

/// The Gradle Wrapper downloads and executes a distribution from a URL the
/// project chose. `distributionSha256Sum` is what makes that verifiable.
public struct GradleWrapperChecksumRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "supply.gradle-wrapper-checksum",
        version: 1,
        title: "Gradle Wrapper declares a distribution checksum",
        description: """
            Reads gradle-wrapper.properties, as recorded by discovery, and \
            reports a wrapper that names a distribution without declaring \
            distributionSha256Sum. The wrapper fetches and runs that archive, \
            so without a checksum the build trusts whatever the URL returns.
            """,
        category: .supplyChain,
        defaultSeverity: .medium,
        defaultFindingCategory: .policyViolation,
        evidenceQuality: .structured,
        ecosystems: [.kotlin],
        requiredEvidence: "gradle/wrapper/gradle-wrapper.properties",
        limitations: [
            "A missing checksum is not a compromised distribution. It means the download is unverified, not that it is wrong.",
            "APEX does not compute the distribution's real checksum: that needs the archive, and fetching it would be a network call.",
            "A checksum that is present is not checked for being the published one. Only its presence and shape are read.",
        ],
        remediation: """
            Run './gradlew wrapper --gradle-version <version> --gradle-distribution-sha256-sum <sum>' \
            with the checksum published on the Gradle releases page, and commit the updated \
            gradle-wrapper.properties.
            """,
        requiresConfiguration: true,
        settingKeys: ["requireChecksum"],
        references: ["https://docs.gradle.org/current/userguide/gradle_wrapper.html#sec:verification"]
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        !inventory.gradleWrappers.isEmpty
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        guard context.settings(for: Self.descriptor.id).requireChecksum == true else {
            return RuleResult(
                outcome: .skipped,
                summary: "Not enabled: set sentinel.ruleSettings['\(Self.descriptor.id)'].requireChecksum to true to require one.",
                limitations: ["Gradle does not require a checksum, so APEX does not assume the project does."]
            )
        }

        let wrappers = context.inventory.gradleWrappers.filter { wrapper in
            context.scoped([wrapper.propertiesPath]).isEmpty == false
        }
        guard !wrappers.isEmpty else {
            return .notApplicable("No Gradle Wrapper properties file in scope.")
        }

        var findings: [Finding] = []
        for wrapper in wrappers {
            guard let url = wrapper.distributionURL else {
                findings.append(
                    finding(
                        context: context,
                        path: wrapper.propertiesPath,
                        token: "no-distribution-url",
                        message: "The wrapper properties file declares no distributionUrl, so what it would download cannot be determined.",
                        locator: "distributionUrl"
                    )
                )
                continue
            }
            let checksum = wrapper.distributionChecksum?.trimmingCharacters(in: .whitespaces) ?? ""
            if checksum.isEmpty {
                findings.append(
                    finding(
                        context: context,
                        path: wrapper.propertiesPath,
                        token: "missing-checksum",
                        message: "The wrapper will download \(url) and run it without verifying a checksum.",
                        locator: "distributionSha256Sum",
                        evidence: "distributionUrl=\(url)"
                    )
                )
            } else if !Self.isSHA256Shaped(checksum) {
                findings.append(
                    finding(
                        context: context,
                        path: wrapper.propertiesPath,
                        token: "malformed-checksum",
                        message: "distributionSha256Sum is \(checksum.count) characters of \(Self.isHex(checksum) ? "hex" : "non-hex") text; a SHA-256 is 64 hex characters. The wrapper will refuse it.",
                        locator: "distributionSha256Sum",
                        evidence: "distributionSha256Sum has \(checksum.count) characters",
                        severity: .high,
                        category: .confirmedDefect
                    )
                )
            }
        }

        let inspected = wrappers.map(\.propertiesPath)
        if findings.isEmpty {
            return .passed("\(wrappers.count) Gradle Wrapper\(wrappers.count == 1 ? "" : "s") declare a well-formed distribution checksum.", inspected: inspected)
        }
        return RuleResult(
            outcome: .findings,
            findings: findings,
            summary: "\(findings.count) of \(wrappers.count) Gradle Wrapper configuration\(wrappers.count == 1 ? "" : "s") cannot be verified.",
            inspectedPaths: inspected
        )
    }

    static func isHex(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isHexDigit }
    }

    static func isSHA256Shaped(_ text: String) -> Bool {
        text.count == 64 && isHex(text)
    }
}

// MARK: - supply.insecure-distribution

/// A wrapper distribution fetched over plaintext can be replaced in transit by
/// anything, and the wrapper then executes it.
public struct InsecureGradleDistributionRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "supply.insecure-distribution",
        version: 1,
        title: "Gradle Wrapper distribution uses a secure transport",
        description: """
            Reads the distributionUrl recorded by discovery and reports a scheme \
            that is not https. The wrapper downloads that archive and executes \
            it, so the transport decides who can choose the code that runs.
            """,
        category: .supplyChain,
        defaultSeverity: .high,
        defaultFindingCategory: .confirmedDefect,
        evidenceQuality: .structured,
        ecosystems: [.kotlin],
        requiredEvidence: "gradle/wrapper/gradle-wrapper.properties",
        limitations: [
            "A plaintext URL is not proof of a compromised build. It means the archive's integrity rests on the network.",
            "A file:// distribution is reported as an observation, not a defect: it is the right answer for an air-gapped build.",
        ],
        remediation: "Change distributionUrl to the https:// form of the same Gradle distribution.",
        references: ["https://docs.gradle.org/current/userguide/gradle_wrapper.html"]
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        !inventory.gradleWrappers.isEmpty
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let wrappers = context.inventory.gradleWrappers.filter { !context.scoped([$0.propertiesPath]).isEmpty }
        guard !wrappers.isEmpty else { return .notApplicable("No Gradle Wrapper properties file in scope.") }

        var findings: [Finding] = []
        for wrapper in wrappers {
            guard let url = wrapper.distributionURL else { continue }
            let scheme = url.lowercased().components(separatedBy: "://").first ?? ""
            switch scheme {
            case "https":
                continue
            case "file":
                findings.append(
                    finding(
                        context: context,
                        path: wrapper.propertiesPath,
                        token: "file-distribution",
                        message: "The wrapper distribution comes from a local path rather than a release URL.",
                        locator: "distributionUrl",
                        evidence: url,
                        severity: .informational,
                        category: .configurationObservation
                    )
                )
            default:
                findings.append(
                    finding(
                        context: context,
                        path: wrapper.propertiesPath,
                        token: "insecure-scheme:\(scheme)",
                        message: "The wrapper downloads its distribution over '\(scheme)' and then executes it.",
                        locator: "distributionUrl",
                        evidence: url
                    )
                )
            }
        }

        let inspected = wrappers.map(\.propertiesPath)
        if findings.isEmpty {
            return .passed("Every Gradle Wrapper in scope fetches its distribution over https.", inspected: inspected)
        }
        return RuleResult(
            outcome: .findings,
            findings: findings,
            summary: "\(findings.count) wrapper distribution URL\(findings.count == 1 ? "" : "s") do not use https.",
            inspectedPaths: inspected
        )
    }
}

// MARK: - supply.insecure-repository

/// A dependency repository reached over plaintext lets the network choose the
/// dependency.
public struct InsecureRepositoryRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "supply.insecure-repository",
        version: 1,
        title: "Dependency repositories use a secure transport",
        description: """
            Reads build scripts as text, with comments removed by the shared \
            lexer, and reports http:// URLs. A repository served over plaintext \
            can be substituted in transit, and its artifacts are compiled into \
            the product.
            """,
        category: .supplyChain,
        defaultSeverity: .medium,
        defaultFindingCategory: .potentialRisk,
        evidenceQuality: .lexical,
        requiredEvidence: "build.gradle, build.gradle.kts, settings.gradle, settings.gradle.kts or Podfile",
        limitations: [
            "A URL in a build script is not proof that a dependency was resolved from it. Reading the script is not evaluating it, and a repository may be unused, overridden or added by a convention plugin APEX cannot see.",
            "Any http:// URL in a non-comment position is reported, including one in a string that is not a repository, such as a documentation link.",
            "A repository declared in a plugin, an init script outside the project, or a Gradle property is invisible here.",
            "Loopback hosts are not reported.",
        ],
        remediation: "Use the https:// endpoint of the same repository, or add the host to sentinel.ruleSettings['supply.insecure-repository'].allowedInsecureHosts when it is a local mirror.",
        settingKeys: ["allowedInsecureHosts"],
        references: ["https://docs.gradle.org/current/userguide/declaring_repositories.html"]
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        BuildScriptFiles.claims(component, inventory: inventory)
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let paths = BuildScriptFiles.paths(in: context)
        guard !paths.isEmpty else { return .notApplicable("No build script in scope.") }

        let allowed = Set((context.settings(for: Self.descriptor.id).allowedInsecureHosts ?? []).map { $0.lowercased() })
        var findings: [Finding] = []
        var inspected: [String] = []
        var unreadable: [String] = []

        for path in paths {
            switch context.files.text(at: path) {
            case .failure(let failure):
                unreadable.append("\(path): \(failure.describe)")
                continue
            case .success(let text):
                inspected.append(path)
                let lines = BuildScriptFiles.lexer(for: path).codeLines(of: text)
                for line in lines {
                    for url in URLScanner.urls(in: line) where url.scheme == "http" {
                        let host = url.host
                        guard !URLScanner.loopbackHosts.contains(host), !allowed.contains(host) else { continue }
                        findings.append(
                            finding(
                                context: context,
                                path: path,
                                token: "http:\(host)",
                                message: "A plaintext http:// endpoint is declared for host '\(host)'.",
                                line: url.line,
                                column: url.column,
                                evidence: context.redactor.portableText(Self.render(url))
                            )
                        )
                    }
                }
            }
        }

        if inspected.isEmpty {
            return RuleResult(
                outcome: .inconclusive,
                summary: "None of the \(paths.count) build script\(paths.count == 1 ? "" : "s") in scope could be read.",
                limitations: unreadable
            )
        }
        if !findings.isEmpty {
            return RuleResult(
                outcome: .findings,
                findings: findings,
                summary: "\(findings.count) plaintext endpoint\(findings.count == 1 ? "" : "s") in \(inspected.count) build script\(inspected.count == 1 ? "" : "s").",
                limitations: unreadable,
                inspectedPaths: inspected
            )
        }
        if !unreadable.isEmpty {
            return RuleResult(
                outcome: .inconclusive,
                summary: "No plaintext endpoint found, but \(unreadable.count) build script\(unreadable.count == 1 ? "" : "s") could not be read.",
                limitations: unreadable,
                inspectedPaths: inspected
            )
        }
        return .passed("No plaintext endpoints in \(inspected.count) build script\(inspected.count == 1 ? "" : "s").", inspected: inspected)
    }

    /// Credentials are stripped before the URL is used as evidence, so the
    /// insecure-transport finding cannot become the thing that leaks the
    /// password.
    static func render(_ url: LocatedURL) -> String {
        guard url.userInfo != nil else { return url.raw }
        return "\(url.scheme)://\(Redactor.placeholder)@\(url.endpoint)"
    }
}

// MARK: - supply.credential-in-url

/// A URL carrying a password in a file that is committed.
public struct CredentialInURLRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "supply.credential-in-url",
        version: 1,
        title: "Repository URLs carry no embedded credentials",
        description: """
            Reports a URL in a build script whose authority contains userinfo, \
            as in https://user:password@host/path. A credential written into a \
            committed file is readable by everyone with repository access and \
            is in the history after it is removed.
            """,
        category: .security,
        defaultSeverity: .critical,
        defaultFindingCategory: .confirmedDefect,
        evidenceQuality: .lexical,
        requiredEvidence: "build.gradle, build.gradle.kts, settings.gradle, settings.gradle.kts or Podfile",
        limitations: [
            "APEX never tests the credential against anything, so it cannot say whether it is live, revoked or a placeholder.",
            "A userinfo field holding only a username is reported at a lower severity: it may be deliberate and carries no secret.",
            "Only build scripts are read. This is not a secret scanner; it does not look at source, environment files or history.",
        ],
        remediation: """
            Remove the credential from the URL and supply it through a Gradle credentials block \
            reading an environment variable or ~/.gradle/gradle.properties. Treat the committed \
            value as disclosed and rotate it.
            """,
        references: ["https://docs.gradle.org/current/userguide/declaring_repositories.html#sec:handling_credentials"]
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        BuildScriptFiles.claims(component, inventory: inventory)
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let paths = BuildScriptFiles.paths(in: context)
        guard !paths.isEmpty else { return .notApplicable("No build script in scope.") }

        var findings: [Finding] = []
        var inspected: [String] = []
        var unreadable: [String] = []

        for path in paths {
            switch context.files.text(at: path) {
            case .failure(let failure):
                unreadable.append("\(path): \(failure.describe)")
            case .success(let text):
                inspected.append(path)
                for line in BuildScriptFiles.lexer(for: path).codeLines(of: text) {
                    for url in URLScanner.urls(in: line) {
                        guard let userInfo = url.userInfo, !userInfo.isEmpty else { continue }
                        let hasPassword = userInfo.contains(":")
                        // The host and the username shape the fingerprint; the
                        // secret never does, so the baseline file cannot become
                        // a place a password is stored.
                        let user = userInfo.components(separatedBy: ":").first ?? ""
                        findings.append(
                            finding(
                                context: context,
                                path: path,
                                token: "userinfo:\(url.host):\(hasPassword ? "password" : user)",
                                message: hasPassword
                                    ? "A URL for host '\(url.host)' embeds a username and password."
                                    : "A URL for host '\(url.host)' embeds a username.",
                                line: url.line,
                                column: url.column,
                                evidence: "\(url.scheme)://\(hasPassword ? Redactor.placeholder : user)@\(url.endpoint)",
                                severity: hasPassword ? .critical : .low,
                                category: hasPassword ? .confirmedDefect : .configurationObservation
                            )
                        )
                    }
                }
            }
        }

        if inspected.isEmpty {
            return RuleResult(
                outcome: .inconclusive,
                summary: "None of the \(paths.count) build script\(paths.count == 1 ? "" : "s") in scope could be read.",
                limitations: unreadable
            )
        }
        if !findings.isEmpty {
            return RuleResult(
                outcome: .findings,
                findings: findings,
                summary: "\(findings.count) URL\(findings.count == 1 ? "" : "s") with embedded credentials.",
                limitations: unreadable,
                inspectedPaths: inspected
            )
        }
        if !unreadable.isEmpty {
            return RuleResult(
                outcome: .inconclusive,
                summary: "No embedded credentials found, but \(unreadable.count) script\(unreadable.count == 1 ? "" : "s") could not be read.",
                limitations: unreadable,
                inspectedPaths: inspected
            )
        }
        return .passed("No embedded credentials in \(inspected.count) build script\(inspected.count == 1 ? "" : "s").", inspected: inspected)
    }
}

// MARK: - supply.missing-lockfile

/// Whether a component commits a resolved-dependency file, under an explicit
/// per-ecosystem policy.
public struct MissingLockfileRule: SentinelRule {
    public static let descriptor = RuleDescriptor(
        id: "supply.missing-lockfile",
        version: 1,
        title: "Components commit a resolved-dependency lockfile",
        description: """
            Reports a component whose ecosystem the owner listed in \
            requireLockfileFor and which has no lockfile beside its manifest. \
            Produces nothing without that configuration: whether a lockfile \
            belongs in a repository depends on whether it is an application or \
            a library, which APEX cannot determine from the filesystem.
            """,
        category: .supplyChain,
        defaultSeverity: .low,
        defaultFindingCategory: .policyViolation,
        evidenceQuality: .structured,
        requiredEvidence: "A component manifest, and the lockfile names discovery knows for its build system",
        limitations: [
            "A missing lockfile is not a defect in a library, where committing resolved versions is usually wrong. This is why the rule is configuration-only; APEX does not decide which of the two a component is.",
            "A lockfile that exists is not read. Its presence is reported, not its contents, its age or whether it matches the manifest.",
            "Swift packages are not required to commit Package.resolved and this rule does not imply they should.",
        ],
        remediation: "Commit the lockfile the build system generates, or remove the component's ecosystem from requireLockfileFor.",
        requiresConfiguration: true,
        settingKeys: ["requireLockfileFor"]
    )

    public init() {}

    public func claims(_ component: ProjectComponent?, inventory: ProjectInventory) -> Bool {
        component?.ecosystem != nil
    }

    public func evaluate(context: RuleContext) -> RuleResult {
        let required = Set((context.settings(for: Self.descriptor.id).requireLockfileFor ?? []).map { $0.lowercased() })
        guard !required.isEmpty else {
            return RuleResult(
                outcome: .skipped,
                summary: "Not enabled: list ecosystems in sentinel.ruleSettings['\(Self.descriptor.id)'].requireLockfileFor.",
                limitations: ["Whether a lockfile belongs in a repository depends on whether the component ships as an application or a library."]
            )
        }
        guard let component = context.component, let ecosystem = component.ecosystem else {
            return .notApplicable("No component with a known ecosystem in scope.")
        }
        guard required.contains(ecosystem.rawValue) else {
            return .notApplicable("Ecosystem '\(ecosystem.rawValue)' is not in requireLockfileFor.")
        }

        let prefix = component.relativePath == "." ? "" : component.relativePath + "/"
        let lockfiles = context.inventory.lockfiles.map(\.path).filter {
            prefix.isEmpty ? !$0.contains("/") : $0.hasPrefix(prefix)
        }
        guard lockfiles.isEmpty else {
            return .passed("Component '\(component.id)' commits \(lockfiles.count) lockfile\(lockfiles.count == 1 ? "" : "s").", inspected: lockfiles)
        }

        let manifestPath = context.inventory.manifests.map(\.path)
            .filter { prefix.isEmpty ? !$0.contains("/") : $0.hasPrefix(prefix) }
            .sorted().first ?? component.relativePath

        return RuleResult(
            outcome: .findings,
            findings: [
                finding(
                    context: context,
                    path: manifestPath,
                    token: "no-lockfile:\(ecosystem.rawValue)",
                    message: "Component '\(component.id)' declares dependencies but commits no lockfile, and policy requires one for \(ecosystem.rawValue).",
                    evidence: "no lockfile under \(prefix.isEmpty ? "the project root" : prefix)"
                ),
            ],
            summary: "Component '\(component.id)' has no committed lockfile.",
            inspectedPaths: [manifestPath]
        )
    }
}
