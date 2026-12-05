import ApexCore
import ApexDiscovery
import Foundation
import Testing

/// Discovery across ecosystems, against the synthetic fixtures. Nothing here
/// executes a manifest, a build script or a wrapper.
@Suite("Multi-ecosystem discovery")
struct EcosystemDiscoveryTests {
    private func scan(fixture: String) throws -> (ProjectInventory, TemporaryDirectory) {
        let temporary = try TemporaryDirectory()
        let root = try Repository.copyFixture(fixture, into: temporary)
        let location = try ProjectLocation(path: root.path)
        let inventory = try ProjectScanner(
            location: location,
            configuration: ApexConfiguration.makeDefault(projectName: fixture)
        ).scan()
        return (inventory, temporary)
    }

    @Test("A Kotlin/JVM Gradle project is detected as one Kotlin component")
    func kotlinOnlyProject() throws {
        let (inventory, _) = try scan(fixture: "KotlinOnlyProject")
        #expect(inventory.components.count == 1)
        let component = try #require(inventory.components.first)
        #expect(component.id == "gradle:.")
        #expect(component.classification == .kotlinJVMModule)
        #expect(component.ecosystem == .kotlin)
        #expect(component.buildSystems == [.gradle])
        #expect(component.targetPlatforms.contains(.jvm))
        #expect(component.languages == [.kotlin])
        #expect(component.sourceCounts.production == 1)
        #expect(component.sourceCounts.test == 1)
        #expect(inventory.detectedEcosystems == [.kotlin])
    }

    @Test("A Gradle wrapper is recorded from its properties file, never executed")
    func recordsWrapperWithoutRunningIt() throws {
        let (inventory, _) = try scan(fixture: "KotlinOnlyProject")
        let wrapper = try #require(inventory.gradleWrappers.first)
        #expect(wrapper.distributionURL == "https://services.gradle.org/distributions/gradle-8.6-bin.zip")
        // Gradle's published SHA-256 for that distribution. Pinned here because
        // the fixture previously carried a value invented from the real one's
        // first ten hex digits, which a wrapper would have refused and which
        // this check reported as a well-formed checksum either way.
        #expect(wrapper.distributionChecksum == "9631d53cf3e74bfa726893aee1f8994fee4e060c401335946dba2156f440f24c")
        #expect(wrapper.jarByteCount ?? 0 > 0)
        #expect(wrapper.scriptPaths.contains { $0.hasSuffix("gradlew") })
        #expect(inventory.notes.contains { $0.contains("does not run gradlew") })
    }

    @Test("An Android application and library are told apart from their plugin declarations")
    func androidLikeProject() throws {
        let (inventory, _) = try scan(fixture: "AndroidLikeProject")
        let app = try #require(inventory.component(id: "gradle:app"))
        #expect(app.classification == .androidApplication)
        #expect(app.targetPlatforms.contains(.android))
        #expect(app.evidence.contains { $0.basis == .observed })

        let core = try #require(inventory.component(id: "gradle:core"))
        #expect(core.classification == .androidLibrary)

        // The instrumentation source set is a test source set, not production.
        #expect(app.sourceCounts.production == 1)
        #expect(app.sourceCounts.test == 2, "unit test plus instrumentation test")
    }

    @Test("A multiplatform project is detected, and the conventions are marked as conventions")
    func kmpLikeProject() throws {
        let (inventory, _) = try scan(fixture: "KMPLikeProject")
        let component = try #require(inventory.components.first)
        #expect(component.classification == .kotlinMultiplatformModule)
        #expect(component.targetPlatforms.contains(.multiplatform))
        #expect(inventory.notes.contains { $0.contains("source-set") || $0.contains("source set") })
        #expect(component.sourceCounts.production == 3, "commonMain, jvmMain, iosMain")
        #expect(component.sourceCounts.test == 1)
    }

    @Test("A Gradle project with no Kotlin is not claimed for the Kotlin ecosystem")
    func gradleWithoutKotlin() throws {
        let (inventory, _) = try scan(fixture: "GradleJavaOnlyProject")
        let component = try #require(inventory.components.first)
        #expect(component.classification == .javaJVMModule)
        #expect(component.ecosystem == nil, "APEX ships no Java adapter; detection is not support")
        #expect(component.languages == [.java])
        #expect(inventory.notes.contains { $0.contains("no APEX adapter") })
    }

    /// The acceptance criterion for mixed repositories: every source file
    /// belongs to exactly one component, so no file is counted twice.
    @Test("A mixed Swift and Kotlin repository yields two components and counts each file once")
    func mixedRepository() throws {
        let (inventory, _) = try scan(fixture: "MixedRepository")
        // Three: the Swift package, the Gradle build root under android/, and
        // the Android module it includes. The build root owns no sources.
        #expect(inventory.components.map(\.id).sorted() == ["gradle:android", "gradle:android/app", "swiftpm:."])
        let swift = try #require(inventory.component(id: "swiftpm:."))
        let android = try #require(inventory.component(id: "gradle:android/app"))
        let buildRoot = try #require(inventory.component(id: "gradle:android"))
        #expect(swift.ecosystem == .swift)
        #expect(android.ecosystem == .kotlin)
        #expect(android.classification == .androidApplication)
        #expect(buildRoot.sourceCounts.total == 0, "a settings-only build root owns nothing itself")

        let assigned = inventory.allSources.compactMap(\.componentID)
        #expect(assigned.count == inventory.allSources.count, "every source has exactly one owner")
        #expect(Set(assigned).count <= inventory.components.count)
        let perComponent = inventory.components.map(\.sourceCounts.total).reduce(0, +)
        #expect(perComponent == inventory.totalSourceFileCount, "no file is counted twice and none is lost")
        #expect(swift.sourceCounts.total == 2)
        #expect(android.sourceCounts.total == 2)
        #expect(inventory.sourceCountsByLanguage["swift"] == 2)
        #expect(inventory.sourceCountsByLanguage["kotlin"] == 2)
        #expect(Set(inventory.detectedEcosystems) == [.swift, .kotlin])
    }

    /// A settings-only Gradle root must be classified from what it declares,
    /// not from the modules below it. Inheriting a child's sources made the
    /// build root in MixedRepository read as a Kotlin JVM module, and its
    /// child's AndroidManifest made it read as an Android library.
    @Test("A Gradle build root is not classified from the modules beneath it")
    func buildRootIsNotClassifiedFromItsChildren() throws {
        let (inventory, _) = try scan(fixture: "MixedRepository")
        let buildRoot = try #require(inventory.component(id: "gradle:android"))
        #expect(buildRoot.classification == .gradleBuild)
        #expect(buildRoot.classification != .kotlinJVMModule)
        #expect(buildRoot.classification != .androidLibrary)
        #expect(buildRoot.languages.isEmpty)
        #expect(buildRoot.targetPlatforms == [.unknown])
        #expect(buildRoot.evidence.contains { $0.detail.contains("what it builds is unknown") })
    }

    @Test("A module's AndroidManifest belongs to that module alone")
    func manifestBelongsToTheNearestModule() throws {
        let (inventory, _) = try scan(fixture: "MixedRepository")
        let app = try #require(inventory.component(id: "gradle:android/app"))
        let buildRoot = try #require(inventory.component(id: "gradle:android"))
        #expect(app.evidence.contains { $0.detail.contains("AndroidManifest.xml exists under this component") })
        #expect(buildRoot.evidence.contains { $0.detail.contains("AndroidManifest") } == false)
    }

    @Test("Component ids are deterministic across repeated scans")
    func deterministicIdentifiers() throws {
        let (first, _) = try scan(fixture: "MixedRepository")
        let (second, _) = try scan(fixture: "MixedRepository")
        #expect(first.components.map(\.id) == second.components.map(\.id))
        #expect(first.allSources.map { "\($0.path)|\($0.componentID ?? "")" }
            == second.allSources.map { "\($0.path)|\($0.componentID ?? "")" })
    }

    @Test("A Swift package still reports exactly what Round 01 reported")
    func swiftPackageUnchanged() throws {
        let (inventory, _) = try scan(fixture: "SamplePackage")
        #expect(inventory.detectedKinds == [.swiftPackage])
        #expect(inventory.totalSwiftFileCount == inventory.totalSourceFileCount)
        #expect(inventory.productionSources.isEmpty == false)
        #expect(inventory.testSources.isEmpty == false)
        #expect(inventory.sourceCountsByLanguage.keys.sorted() == ["swift"])
    }

    @Test("Kotlin and Java files are classified by source set, with the basis recorded")
    func classificationBasisIsRecorded() throws {
        let (inventory, _) = try scan(fixture: "AndroidLikeProject")
        let all = inventory.productionSources + inventory.testSources + inventory.unclassifiedSources
        #expect(all.isEmpty == false)
        #expect(all.allSatisfy { $0.basis == .inferred })
        #expect(all.allSatisfy { !$0.reason.isEmpty })
        #expect(all.allSatisfy { $0.language == .kotlin })
    }

    @Test("A configured source exclusion removes files from the counts")
    func excludedSourceSuffixes() throws {
        let temporary = try TemporaryDirectory()
        let root = try Repository.copyFixture("KotlinOnlyProject", into: temporary)
        var configuration = ApexConfiguration.makeDefault(projectName: "KotlinOnlyProject")
        configuration.discovery.excludedSourceSuffixes = ["Test.kt"]
        let inventory = try ProjectScanner(
            location: try ProjectLocation(path: root.path),
            configuration: configuration
        ).scan()
        #expect(inventory.testSources.isEmpty)
        #expect(inventory.totalSourceFileCount == 1)
    }

    @Test("Build scripts are read as text, and the inventory says so")
    func buildScriptsAreReadAsText() throws {
        let (inventory, _) = try scan(fixture: "AndroidLikeProject")
        #expect(inventory.notes.contains { $0.contains("as text") })
        #expect(inventory.notes.contains { $0.contains("convention") || $0.contains("conditionally") })
    }
}
