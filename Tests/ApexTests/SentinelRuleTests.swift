import ApexCore
import ApexSentinel
import Foundation
import Testing

@Suite("Architecture rules")
struct ArchitectureRuleTests {
    @Test("A forbidden import across a declared boundary is reported with its line")
    func forbiddenImportDetected() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Foundation\nimport Database\n\nstruct Screen {}\n",
            "Sources/Database/Row.swift": "import Foundation\n\nstruct Row {}\n",
        ])
        let report = try audit(directory, policy: twoLayerPolicy())
        let findings = report.findings(ruleID: "arch.forbidden-import")
        #expect(findings.count == 1)
        let finding = try #require(findings.first)
        #expect(finding.location.path == "Sources/UI/Screen.swift")
        #expect(finding.location.line == 2)
        #expect(finding.severity == .high)
        #expect(finding.category == .policyViolation)
    }

    @Test("A permitted import in the other direction is not reported")
    func permittedDirection() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "struct Screen {}\n",
            "Sources/Database/Row.swift": "import UI\n\nstruct Row {}\n",
        ])
        let report = try audit(directory, policy: twoLayerPolicy())
        #expect(report.findings(ruleID: "arch.forbidden-import").isEmpty)
        #expect(report.outcome("arch.forbidden-import") == .passed)
    }

    /// The §09 constraint: a directory name is not a boundary. With no layers
    /// declared the rule must not guess from the tree.
    @Test("With no architecture declared the rule is skipped, never passed")
    func undeclaredArchitectureIsSkipped() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        let report = try audit(directory)
        #expect(report.outcome("arch.forbidden-import") == .skipped)
        #expect(report.outcome("arch.forbidden-import")?.establishesAbsence == false)
        #expect(report.findings(ruleID: "arch.forbidden-import").isEmpty)
    }

    @Test("An import inside a comment is not a boundary crossing")
    func commentedImportIsNotACrossing() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "// import Database is what we must not do\nstruct Screen {}\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        let report = try audit(directory, policy: twoLayerPolicy())
        #expect(report.findings(ruleID: "arch.forbidden-import").isEmpty)
    }

    /// Conditional compilation can make an import real on a platform APEX is
    /// not looking at, so the finding stands but says so.
    @Test("A file with conditional compilation carries that limitation")
    func conditionalCompilationNoted() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "#if DEBUG\nimport Database\n#endif\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        let report = try audit(directory, policy: twoLayerPolicy())
        let findings = report.findings(ruleID: "arch.forbidden-import")
        #expect(findings.count == 1)
        let finding = try #require(findings.first)
        #expect(finding.limitations.contains { $0.lowercased().contains("conditional") })
    }

    /// `import struct Database.Row` names a type inside the layer's module, so
    /// the extracted name is `Database.Row` and the match is by declared
    /// prefix. Exact-string matching would miss it.
    @Test("A submodule import crosses the boundary")
    func submoduleImportCrosses() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import struct Database.Row\n",
            "Sources/Database/Row.swift": "struct Row {}\n",
        ])
        let report = try audit(directory, policy: twoLayerPolicy())
        #expect(report.findings(ruleID: "arch.forbidden-import").count == 1)
    }

    @Test("A cycle between two layers is reported once, not once per direction")
    func cycleReportedOnce() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/Database/Row.swift": "import UI\n",
        ])
        let report = try audit(directory, policy: twoLayerPolicy(forbidden: []))
        let findings = report.findings(ruleID: "arch.layer-cycle")
        #expect(findings.count == 1)
        #expect(try #require(findings.first).evidenceQuality == .derived)
    }

    @Test("An acyclic graph passes the cycle rule")
    func acyclicPasses() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: [
            "Sources/UI/Screen.swift": "import Database\n",
            "Sources/Database/Row.swift": "import Foundation\n",
        ])
        let report = try audit(directory, policy: twoLayerPolicy(forbidden: []))
        #expect(report.outcome("arch.layer-cycle") == .passed)
    }
}

@Suite("Supply chain rules")
struct SupplyChainRuleTests {
    @Test("An http distribution URL is reported")
    func insecureDistribution() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(
            directory,
            distributionURL: "http://services.gradle.org/distributions/gradle-8.6-bin.zip"
        )
        let report = try audit(directory)
        let findings = report.findings(ruleID: "supply.insecure-distribution")
        #expect(findings.count == 1)
        #expect(try #require(findings.first).severity == .high)
    }

    @Test("An https distribution URL passes")
    func secureDistribution() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(directory)
        let report = try audit(directory)
        #expect(report.outcome("supply.insecure-distribution") == .passed)
    }

    /// A loopback host over http is not a transport risk, and reporting it
    /// would be the kind of noise that teaches people to ignore the tool.
    @Test("An http URL on localhost is not reported")
    func loopbackAllowed() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(
            directory,
            buildScript: "repositories { maven { url = uri(\"http://127.0.0.1:8081/repo\") } }\n"
        )
        let report = try audit(directory)
        #expect(report.findings(ruleID: "supply.insecure-repository").isEmpty)
    }

    /// The port used to travel with the host, so `127.0.0.1:8081` matched
    /// neither the loopback set nor an allow-list entry, and the rule reported
    /// a loopback host while its own limitation said it would not.
    @Test("A loopback host carrying a port is still recognised as loopback")
    func loopbackWithPort() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(
            directory,
            buildScript: "repositories {\n    maven { url = uri(\"http://localhost:8081/repo\") }\n}\n"
        )
        let report = try audit(directory)
        #expect(report.findings(ruleID: "supply.insecure-repository").isEmpty)
    }

    @Test("An allow-listed host is matched whether or not the URL names a port")
    func allowListWithPort() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(
            directory,
            buildScript: "repositories {\n    maven { url = uri(\"http://mirror.internal:8081/repo\") }\n}\n"
        )
        var policy = SentinelPolicy.default
        policy.ruleSettings = [
            "supply.insecure-repository": RuleSettings(allowedInsecureHosts: ["mirror.internal"]),
        ]
        let report = try audit(directory, policy: policy)
        #expect(report.findings(ruleID: "supply.insecure-repository").isEmpty)
    }

    @Test("An http repository is reported with its line")
    func insecureRepository() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(
            directory,
            buildScript: "repositories {\n    maven { url = uri(\"http://repo.example.com/maven\") }\n}\n"
        )
        let report = try audit(directory)
        let findings = report.findings(ruleID: "supply.insecure-repository")
        #expect(findings.count == 1)
        #expect(try #require(findings.first).location.line == 2)
    }

    @Test("A missing wrapper checksum is reported only when the setting asks")
    func checksumGatedBySetting() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(directory, distributionChecksum: nil)

        let unset = try audit(directory)
        #expect(unset.outcome("supply.gradle-wrapper-checksum") == .skipped)
        #expect(unset.findings(ruleID: "supply.gradle-wrapper-checksum").isEmpty)

        var policy = SentinelPolicy.default
        policy.ruleSettings = ["supply.gradle-wrapper-checksum": RuleSettings(requireChecksum: true)]
        let set = try audit(directory, policy: policy)
        #expect(set.findings(ruleID: "supply.gradle-wrapper-checksum").count == 1)
    }

    @Test("A malformed checksum is reported even though one is present")
    func malformedChecksum() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(directory, distributionChecksum: "not-a-sha256")
        var policy = SentinelPolicy.default
        policy.ruleSettings = ["supply.gradle-wrapper-checksum": RuleSettings(requireChecksum: true)]
        let report = try audit(directory, policy: policy)
        let findings = report.findings(ruleID: "supply.gradle-wrapper-checksum")
        #expect(findings.count == 1)
        #expect(try #require(findings.first).message.lowercased().contains("64"))
    }

    @Test("A well-formed checksum passes")
    func wellFormedChecksum() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(
            directory,
            distributionChecksum: "9631d53cf3e74bfa726893aee1f8994fee4e060c401335946dba2156f440f24c"
        )
        var policy = SentinelPolicy.default
        policy.ruleSettings = ["supply.gradle-wrapper-checksum": RuleSettings(requireChecksum: true)]
        let report = try audit(directory, policy: policy)
        #expect(report.outcome("supply.gradle-wrapper-checksum") == .passed)
    }
}

@Suite("Apple configuration rules")
struct AppleSentinelRuleTests {
    @Test("NSAllowsArbitraryLoads is reported from a real plist parse")
    func arbitraryLoads() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, infoPlist: arbitraryLoadsPlist)
        let report = try audit(directory)
        let findings = report.findings(ruleID: "apple.ats-arbitrary-loads")
        #expect(findings.count == 1)
        let finding = try #require(findings.first)
        #expect(finding.evidenceQuality == .structured)
        #expect(finding.location.locator == "NSAppTransportSecurity/NSAllowsArbitraryLoads")
    }

    @Test("A plist with ATS absent passes")
    func noATSSection() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, infoPlist: """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0">
        <dict>
            <key>CFBundleName</key>
            <string>Synthetic</string>
        </dict>
        </plist>
        """)
        let report = try audit(directory)
        #expect(report.outcome("apple.ats-arbitrary-loads") == .passed)
    }

    /// A `false` value is the correct configuration, so reporting the key's
    /// mere presence would be a false positive.
    @Test("NSAllowsArbitraryLoads set to false is not a finding")
    func arbitraryLoadsFalse() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, infoPlist: """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0">
        <dict>
            <key>NSAppTransportSecurity</key>
            <dict>
                <key>NSAllowsArbitraryLoads</key>
                <false/>
            </dict>
        </dict>
        </plist>
        """)
        let report = try audit(directory)
        #expect(report.findings(ruleID: "apple.ats-arbitrary-loads").isEmpty)
    }

    @Test("An unparseable plist is inconclusive, never a pass")
    func unparseablePlist() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, infoPlist: "<plist><dict><key>unclosed")
        let report = try audit(directory)
        let outcome = try #require(report.outcome("apple.ats-arbitrary-loads"))
        #expect(outcome == .inconclusive)
        #expect(outcome.establishesAbsence == false)
    }
}

@Suite("Android configuration rules")
struct AndroidSentinelRuleTests {
    private static func manifest(_ applicationAttributes: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <manifest xmlns:android="http://schemas.android.com/apk/res/android">
            <application \(applicationAttributes)>
            </application>
        </manifest>
        """
    }

    @Test("usesCleartextTraffic true is reported")
    func cleartextTraffic() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(directory, manifest: Self.manifest("android:usesCleartextTraffic=\"true\""))
        let report = try audit(directory)
        #expect(report.findings(ruleID: "android.cleartext-traffic").count >= 1)
    }

    @Test("usesCleartextTraffic false passes")
    func cleartextFalse() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(directory, manifest: Self.manifest("android:usesCleartextTraffic=\"false\""))
        let report = try audit(directory)
        #expect(report.findings(ruleID: "android.cleartext-traffic").isEmpty)
        #expect(report.outcome("android.cleartext-traffic") == .passed)
    }

    @Test("debuggable in a main manifest is critical")
    func debuggableManifest() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(directory, manifest: Self.manifest("android:debuggable=\"true\""))
        let report = try audit(directory)
        let findings = report.findings(ruleID: "android.debuggable-manifest")
        #expect(findings.count >= 1)
        #expect(try #require(findings.first).severity == .critical)
    }

    /// A debug source set is where debuggable belongs, so the same attribute
    /// there is informational rather than critical.
    @Test("debuggable in a debug source set is lowered, not dropped")
    func debuggableInDebugSourceSet() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(directory)
        try directory.write(
            Self.manifest("android:debuggable=\"true\""),
            to: "app/src/debug/AndroidManifest.xml"
        )
        let report = try audit(directory)
        let findings = report.findings(ruleID: "android.debuggable-manifest")
        #expect(findings.count >= 1)
        #expect(findings.allSatisfy { $0.severity != .critical })
    }

    @Test("A manifest placeholder is reported as a limitation, not a value")
    func placeholderNoted() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(directory, manifest: Self.manifest("android:usesCleartextTraffic=\"${cleartext}\""))
        let report = try audit(directory)
        let outcome = try #require(report.outcome("android.cleartext-traffic"))
        #expect(outcome != .passed)
    }

    @Test("A network security config permitting cleartext broadly is reported")
    func networkSecurityCleartext() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(directory)
        try directory.write(
            """
            <?xml version="1.0" encoding="utf-8"?>
            <network-security-config>
                <base-config cleartextTrafficPermitted="true"/>
            </network-security-config>
            """,
            to: "app/src/main/res/xml/network_security_config.xml"
        )
        let report = try audit(directory)
        #expect(report.findings(ruleID: "android.network-security-cleartext").count == 1)
    }

    @Test("A domain-scoped cleartext permission is not reported as application-wide")
    func domainScopedCleartext() throws {
        let directory = try TemporaryDirectory()
        try writeGradleProject(directory)
        try directory.write(
            """
            <?xml version="1.0" encoding="utf-8"?>
            <network-security-config>
                <domain-config cleartextTrafficPermitted="true">
                    <domain includeSubdomains="false">localhost</domain>
                </domain-config>
            </network-security-config>
            """,
            to: "app/src/main/res/xml/network_security_config.xml"
        )
        let report = try audit(directory)
        let findings = report.findings(ruleID: "android.network-security-cleartext")
        #expect(findings.allSatisfy { $0.severity == .informational })
        #expect(findings.allSatisfy { $0.category == .configurationObservation })
    }
}

@Suite("Build-script scoping")
struct BuildScriptScopingTests {
    /// A Swift package and a Gradle build in one directory produce two
    /// components rooted at the same path. Both used to claim the same
    /// build.gradle.kts, so one plaintext endpoint was reported twice with two
    /// different fingerprints, and a baseline would have held two entries for
    /// one defect.
    @Test("A Gradle script in a mixed root is read once, by the Gradle component")
    func scriptReadOnce() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory, sources: ["Sources/App/App.swift": "import Foundation\n"])
        try writeGradleProject(
            directory,
            at: ".",
            buildScript: "repositories { maven { url = uri(\"http://repo.example.com/maven\") } }\n"
        )
        let report = try audit(directory)
        let findings = report.findings(ruleID: "supply.insecure-repository")
        #expect(findings.count == 1)
        #expect(try #require(findings.first).componentID?.hasPrefix("gradle:") == true)
        #expect(Set(findings.map(\.fingerprint)).count == findings.count)
    }

    @Test("A Swift-only component does not claim a build-script rule at all")
    func swiftOnlyDoesNotClaim() throws {
        let directory = try TemporaryDirectory()
        try writeSwiftPackage(directory)
        let report = try audit(directory)
        let evaluations = report.evaluations.filter { $0.ruleID == "supply.insecure-repository" }
        #expect(evaluations.allSatisfy { $0.outcome == .notApplicable })
    }
}
