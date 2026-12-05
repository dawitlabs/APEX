import ApexCore
import ApexDiscovery
import ApexKotlin
import ApexSwift
import ApexVerification
import Foundation
import Testing

/// What `apex init` records for a project, and what it refuses to record.
///
/// The defect these cover: a fixed `["swift.syntax"]` default, written into
/// every project including ones holding no Swift at all.
@Suite("Ecosystem-aware default checks")
struct DefaultCheckTests {
    /// Fixtures are scanned where they sit: discovery only reads.
    private func defaults(for fixture: String) throws -> [String] {
        let location = try ProjectLocation(path: Repository.fixtures.appendingPathComponent(fixture).path)
        let inventory = try ProjectScanner(
            location: location,
            configuration: ApexConfiguration.makeDefault(projectName: fixture)
        ).scan()
        return testRegistry.defaultChecks(for: inventory)
    }

    @Test("A Swift package keeps the Swift default and gains no Kotlin check")
    func swiftOnly() throws {
        let checks = try defaults(for: "SamplePackage")
        #expect(checks == ["swift.syntax"])
    }

    @Test("A Kotlin-only project is given Kotlin checks, never a Swift one")
    func kotlinOnly() throws {
        let checks = try defaults(for: "KotlinOnlyProject")
        #expect(checks.contains("kotlin.gradle.wrapper"))
        #expect(checks.contains("kotlin.compile"))
        #expect(checks.contains("swift.syntax") == false, "a project with no Swift source must not be given a Swift check")
    }

    @Test("A mixed repository is given both ecosystems' checks")
    func mixedRepository() throws {
        let checks = try defaults(for: "MixedRepository")
        #expect(checks.contains("swift.syntax"))
        #expect(checks.contains("kotlin.gradle.wrapper"))
    }

    @Test("An Android-like Gradle repository is given the Kotlin checks and no Swift check")
    func androidLike() throws {
        let checks = try defaults(for: "AndroidLikeProject")
        #expect(checks.contains("kotlin.gradle.wrapper"))
        #expect(checks.contains("swift.syntax") == false)
    }

    /// A Gradle build holding only Java has no APEX adapter. Naming a check for
    /// it would classify it as something APEX can verify.
    @Test("A Java-only Gradle build is given no check rather than a guessed one")
    func javaOnlyIsNotClassified() throws {
        let checks = try defaults(for: "GradleJavaOnlyProject")
        #expect(checks.isEmpty)
    }

    @Test("A project with nothing APEX recognises is given no check at all")
    func unknownProject() throws {
        let directory = try TemporaryDirectory()
        try directory.write("# nothing to verify\n", to: "README.md")
        let location = try ProjectLocation(path: directory.url.path)
        let inventory = try ProjectScanner(
            location: location,
            configuration: ApexConfiguration.makeDefault(projectName: "Unknown")
        ).scan()
        #expect(testRegistry.defaultChecks(for: inventory).isEmpty)
        #expect(testRegistry.defaultChecks(for: inventory).contains("swift.syntax") == false)
    }

    /// Loose sources with no manifest produce no component, and the Swift
    /// adapter verifies a bare root, so parsing still applies.
    @Test("Loose Swift sources with no manifest still get the Swift default")
    func looseSwiftSourcesWithNoManifest() throws {
        let directory = try TemporaryDirectory()
        try directory.write("struct A { let x: Int }\n", to: "Sources/Lib/A.swift")
        let location = try ProjectLocation(path: directory.url.path)
        let inventory = try ProjectScanner(
            location: location,
            configuration: ApexConfiguration.makeDefault(projectName: "Loose")
        ).scan()
        #expect(inventory.components.isEmpty)
        #expect(testRegistry.defaultChecks(for: inventory) == ["swift.syntax"])
    }

    /// Loose Kotlin files are not a Gradle build, and the Kotlin adapter does
    /// not claim a bare root, so a check that could never run is not recorded.
    @Test("Loose Kotlin sources with no Gradle build get no check")
    func looseKotlinSourcesWithNoBuild() throws {
        let directory = try TemporaryDirectory()
        try directory.write("fun a() = 1\n", to: "A.kt")
        let location = try ProjectLocation(path: directory.url.path)
        let inventory = try ProjectScanner(
            location: location,
            configuration: ApexConfiguration.makeDefault(projectName: "LooseKotlin")
        ).scan()
        #expect(testRegistry.defaultChecks(for: inventory).isEmpty)
    }

    /// The invariant that keeps detection separate from consent. Adding a
    /// build or test check to any adapter's defaults fails here.
    @Test("No adapter offers a default check that executes the project's own code")
    func noDefaultExecutesProjectCode() throws {
        for adapter in testRegistry.adapters {
            for id in adapter.defaultCheckIDs {
                let descriptor = try #require(adapter.descriptor(id), "\(id) must be a check its own adapter declares")
                #expect(descriptor.executesProjectCode == false, "\(id) executes project code and cannot be a default")
                #expect(descriptor.ecosystem == adapter.ecosystem)
            }
        }
    }

    @Test("Every default check id is one the registry knows")
    func defaultsAreRealChecks() {
        let known = Set(testRegistry.checkIDs)
        for adapter in testRegistry.adapters {
            for id in adapter.defaultCheckIDs { #expect(known.contains(id)) }
        }
    }
}
