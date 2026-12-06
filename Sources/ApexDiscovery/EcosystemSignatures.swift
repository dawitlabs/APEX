import ApexCore
import Foundation

/// The file-level facts APEX recognizes, as plain data.
///
/// Discovery is one shared walk rather than one walk per adapter, so a file in a
/// repository containing both Swift and Kotlin is counted once and belongs to
/// exactly one component. Adding a language means adding entries here and an
/// adapter for verification; it does not mean another traversal.
public enum EcosystemSignatures {
    // MARK: Sources

    /// File extension to language. A language says nothing about the ecosystem,
    /// the build system or the target platform.
    public static let sourceLanguages: [String: SourceLanguage] = [
        "swift": .swift,
        "kt": .kotlin,
        "kts": .kotlin,
        "java": .java,
    ]

    /// Directory names that mark test sources, across both ecosystems.
    public static let testDirectories: Set<String> = [
        "Tests", "tests", "test", "UITests", "XCTests",
        "androidTest", "commonTest", "jvmTest", "iosTest", "nativeTest", "jsTest",
        "testFixtures", "integrationTest",
    ]

    /// Directory names that mark production sources.
    public static let productionDirectories: Set<String> = [
        "Sources", "Source", "src", "App", "lib",
        "main", "commonMain", "jvmMain", "androidMain", "iosMain", "nativeMain", "jsMain",
    ]

    /// Test-source file-name suffixes, excluding the extension.
    public static let testFileStems: [String] = ["Tests", "Test", "Spec"]

    // MARK: Manifests

    /// Exact manifest file names and the build system each proves is in use.
    public static let manifestBuildSystems: [String: BuildSystem] = [
        "Package.swift": .swiftpm,
        "Podfile": .cocoapods,
        "Cartfile": .carthage,
        "Project.swift": .xcode,
        "settings.gradle": .gradle,
        "settings.gradle.kts": .gradle,
        "build.gradle": .gradle,
        "build.gradle.kts": .gradle,
        "gradle.properties": .gradle,
        "pom.xml": .maven,
        "AndroidManifest.xml": .gradle,
        "libs.versions.toml": .gradle,
    ]

    /// Configuration documents that are neither a manifest nor a source, and
    /// that a policy rule reads: an Apple property list, an entitlements file,
    /// an Android network security configuration. Recorded by name in the one
    /// shared walk, so no rule has to go looking for them and no file is
    /// visited twice.
    ///
    /// A name here is not a claim about the built product. A source
    /// `Info.plist` is an input to a build that may override it, which every
    /// rule reading one states as a limitation.
    public static let configurationFileNames: Set<String> = [
        "Info.plist", "network_security_config.xml", "PrivacyInfo.xcprivacy",
    ]

    /// Configuration documents matched by extension rather than exact name.
    public static let configurationFileSuffixes: [String] = [".entitlements"]

    public static func isConfigurationFile(_ name: String) -> Bool {
        configurationFileNames.contains(name) || configurationFileSuffixes.contains { name.hasSuffix($0) }
    }

    public static let lockfiles: Set<String> = [
        "Package.resolved", "Podfile.lock", "Cartfile.resolved", "gradle.lockfile",
    ]

    /// Files that declare a component root rather than merely belonging to one.
    public static let swiftPackageManifest = "Package.swift"
    public static let gradleSettingsNames: Set<String> = ["settings.gradle", "settings.gradle.kts"]
    public static let gradleBuildNames: Set<String> = ["build.gradle", "build.gradle.kts"]
    public static let mavenManifest = "pom.xml"
    public static let androidManifest = "AndroidManifest.xml"
    public static let wrapperProperties = "gradle-wrapper.properties"
    public static let wrapperJAR = "gradle-wrapper.jar"
    public static let wrapperScripts: Set<String> = ["gradlew", "gradlew.bat"]

    // MARK: Statically observable plugin declarations

    /// Substrings APEX looks for in a Gradle build script. Reading a build
    /// script is not evaluating it: a declaration applied conditionally, or from
    /// a convention plugin, is invisible here, so a negative result is never
    /// reported as proof of absence.
    public static let androidApplicationMarkers = [
        "com.android.application",
        "id(\"com.android.application\")",
        "alias(libs.plugins.android.application)",
        "alias(libs.plugins.androidApplication)",
    ]

    public static let androidLibraryMarkers = [
        "com.android.library",
        "id(\"com.android.library\")",
        "alias(libs.plugins.android.library)",
        "alias(libs.plugins.androidLibrary)",
    ]

    public static let multiplatformMarkers = [
        "kotlin(\"multiplatform\")",
        "org.jetbrains.kotlin.multiplatform",
        "alias(libs.plugins.kotlin.multiplatform)",
        "alias(libs.plugins.kotlinMultiplatform)",
    ]

    public static let kotlinJVMMarkers = [
        "kotlin(\"jvm\")",
        "org.jetbrains.kotlin.jvm",
        "alias(libs.plugins.kotlin.jvm)",
        "alias(libs.plugins.kotlinJvm)",
        "kotlin-android",
        "org.jetbrains.kotlin.android",
    ]

    /// Source-set directories that suggest a Kotlin Multiplatform layout. These
    /// are conventions, not registered Gradle targets, and are recorded as
    /// inferred.
    public static let multiplatformSourceSets: Set<String> = [
        "commonMain", "commonTest", "jvmMain", "jvmTest", "androidMain", "androidTest",
        "iosMain", "iosTest", "iosArm64Main", "iosSimulatorArm64Main", "iosX64Main",
        "jsMain", "jsTest", "nativeMain", "nativeTest", "linuxX64Main", "macosArm64Main",
        "wasmJsMain", "desktopMain",
    ]

    /// Maximum bytes read from a build script when looking for a marker. A build
    /// script is project-controlled input; it is read, never executed, and the
    /// read is bounded.
    public static let maximumManifestReadBytes = 512 * 1024

    public static func language(forFileNamed name: String) -> SourceLanguage? {
        guard let dot = name.lastIndex(of: ".") else { return nil }
        let suffix = String(name[name.index(after: dot)...]).lowercased()
        return sourceLanguages[suffix]
    }

    /// Reads up to `maximumManifestReadBytes` of a text file. Returns nil when
    /// the file cannot be read, so a missing marker and an unreadable script are
    /// never confused.
    public static func readBoundedText(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximumManifestReadBytes) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public static func containsAnyMarker(_ text: String, _ markers: [String]) -> Bool {
        markers.contains { text.contains($0) }
    }
}
