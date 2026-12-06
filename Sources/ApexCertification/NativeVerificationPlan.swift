import ApexCore
import Foundation

/// Whether a step costs money to run.
///
/// The distinction §20 of the brief asks for. Everything APEX itself does is
/// free and local. A hosted macOS runner, a device farm and a paid developer
/// programme are not, and a plan that mixed them would be a plan somebody
/// followed into a bill.
public enum VerificationCost: String, Codable, Sendable, CaseIterable {
    /// Runs on a machine the owner already has, at no cost beyond time.
    case freeLocal = "free_local"
    /// Needs a hosted runner, a device farm or a paid programme membership.
    case paidService = "paid_service"
}

/// One thing that has to be true before a native verification can run.
public struct NativeRequirement: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var platform: CertificationPlatform
    /// The toolchain or resource needed, named as its vendor names it.
    public var requires: String
    /// True where this host has it. Decided by resolving an executable name
    /// against PATH, which is a lookup and not an execution.
    public var availableHere: Bool
    /// Why it is not available here, precisely. Never "not supported".
    public var blocker: String?
    /// The exact commands, in order. These are **not** validated against a
    /// toolchain: see ``argumentsUnverifiedLimitation``.
    public var commands: [String]
    /// What the owner has to do, in one sentence.
    public var ownerAction: String?
    /// Megabytes the owner would download. An estimate, and labelled one.
    public var estimatedDownloadMegabytes: Int?
    public var requiresPhysicalDevice: Bool
    public var requiresSigningMaterial: Bool
    public var cost: VerificationCost

    public init(
        id: String,
        title: String,
        platform: CertificationPlatform,
        requires: String,
        availableHere: Bool,
        blocker: String? = nil,
        commands: [String] = [],
        ownerAction: String? = nil,
        estimatedDownloadMegabytes: Int? = nil,
        requiresPhysicalDevice: Bool = false,
        requiresSigningMaterial: Bool = false,
        cost: VerificationCost = .freeLocal
    ) {
        self.id = id
        self.title = title
        self.platform = platform
        self.requires = requires
        self.availableHere = availableHere
        self.blocker = blocker
        self.commands = commands
        self.ownerAction = ownerAction
        self.estimatedDownloadMegabytes = estimatedDownloadMegabytes
        self.requiresPhysicalDevice = requiresPhysicalDevice
        self.requiresSigningMaterial = requiresSigningMaterial
        self.cost = cost
    }
}

/// What genuine native verification would take, and what this host can do.
///
/// ## Why this is a document rather than an attempt
///
/// APEX installs nothing, downloads nothing and dispatches nothing. On a host
/// with no Xcode and no Android build-tools the honest output is not a failed
/// build: it is the exact list of what is missing, the exact commands, and who
/// has to do what. That list is this.
public struct NativeVerificationPlan: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var apexVersion: String
    public var generatedAt: Date
    public var projectName: String
    public var hostPlatform: String
    public var requirements: [NativeRequirement]
    public var limitations: [String]

    public init(
        schemaVersion: Int = NativeVerificationPlan.currentSchemaVersion,
        apexVersion: String = Apex.version,
        generatedAt: Date,
        projectName: String,
        hostPlatform: String,
        requirements: [NativeRequirement],
        limitations: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.apexVersion = apexVersion
        self.generatedAt = generatedAt
        self.projectName = projectName
        self.hostPlatform = hostPlatform
        self.requirements = requirements
        self.limitations = limitations
    }

    public var available: [NativeRequirement] { requirements.filter(\.availableHere) }
    public var blocked: [NativeRequirement] { requirements.filter { !$0.availableHere } }

    /// A plan is a plan. It exits 0 whatever it finds, because listing what is
    /// missing is the command doing its job.
    public var exitCode: ApexExitCode { .success }
}

public enum NativeVerificationPlanner {
    public static let argumentsUnverifiedLimitation =
        "The commands here were written from vendor documentation and have not been validated against an installed toolchain, because this host has none. Treat each one as a starting point to check with 'xcodebuild -help' or 'gradle tasks' on a machine that has it, not as a verified invocation."

    public static let noDispatchLimitation =
        "APEX dispatched nothing. It installs no toolchain, downloads no SDK, starts no hosted runner and submits nothing to any store. Every step here is for the owner to run."

    public static let downloadEstimateLimitation =
        "Download sizes are order-of-magnitude estimates from vendor documentation, not measurements. Check the current figures before planning around them."

    public static let gradleWrapperLimitation =
        "A Gradle wrapper is a script and a jar the project controls, so running './gradlew' executes project code. APEX will not run one without explicit authorization, and a wrapper with no distributionSha256Sum downloads a distribution it does not verify."

    static func resolves(_ executable: String, environment: [String: String]) -> Bool {
        SystemProcessRunner.resolve(executable: executable, environment: environment) != nil
    }

    public static func plan(
        projectName: String,
        hostPlatform: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        now: Date = Date()
    ) -> NativeVerificationPlan {
        #if os(macOS)
        let onMacOS = true
        #else
        let onMacOS = false
        #endif

        let hasXcodebuild = resolves("xcodebuild", environment: environment)
        let hasCodesign = resolves("codesign", environment: environment)
        let hasXcresulttool = resolves("xcrun", environment: environment)
        let hasJava = resolves("java", environment: environment)
        let hasKotlinc = resolves("kotlinc", environment: environment)
        let hasGradle = resolves("gradle", environment: environment)
        let hasAapt2 = resolves("aapt2", environment: environment)
        let hasApksigner = resolves("apksigner", environment: environment)
        let hasBundletool = resolves("bundletool", environment: environment)
        let hasApkanalyzer = resolves("apkanalyzer", environment: environment)
        let hasAdb = resolves("adb", environment: environment)
        let hasDigest = ArtifactHasher.availableBackend(environment: environment) != nil

        var requirements: [NativeRequirement] = []

        // MARK: Apple
        requirements.append(NativeRequirement(
            id: "apple.host",
            title: "A macOS host",
            platform: .apple,
            requires: "macOS 14 or later on Apple hardware, or a hosted macOS runner",
            availableHere: onMacOS,
            blocker: onMacOS ? nil : "this host is \(hostPlatform). Xcode runs only on macOS, and no amount of configuration changes that",
            commands: ["sw_vers"],
            ownerAction: onMacOS ? nil : "run the Apple lane on a Mac the owner controls, or on a hosted macOS runner. A hosted runner is billed per minute",
            cost: onMacOS ? .freeLocal : .paidService
        ))
        requirements.append(NativeRequirement(
            id: "apple.xcode",
            title: "Xcode with the iOS SDK and a simulator runtime",
            platform: .apple,
            requires: "Xcode 16 or later, its command line tools, and one iOS simulator runtime",
            availableHere: hasXcodebuild,
            blocker: hasXcodebuild ? nil : "no 'xcodebuild' on PATH",
            commands: [
                "xcode-select -p",
                "xcodebuild -version",
                "xcodebuild -showsdks",
                "xcrun simctl list runtimes",
            ],
            ownerAction: hasXcodebuild ? nil : "install Xcode from the App Store or developer.apple.com, then 'sudo xcode-select -s /Applications/Xcode.app'",
            estimatedDownloadMegabytes: hasXcodebuild ? nil : 12_000,
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "apple.scheme-discovery",
            title: "The project's schemes, destinations and configurations",
            platform: .apple,
            requires: "Xcode, and the project or workspace",
            availableHere: hasXcodebuild,
            blocker: hasXcodebuild ? nil : "no 'xcodebuild' on PATH, so no scheme list was obtained",
            commands: [
                "xcodebuild -list -json -project <project>.xcodeproj",
                "xcodebuild -list -json -workspace <workspace>.xcworkspace",
                "xcodebuild -showdestinations -scheme <scheme>",
            ],
            ownerAction: "run these and record the scheme, configuration and destination the release uses; APEX takes them as arguments rather than guessing",
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "apple.cocoapods",
            title: "Resolved CocoaPods dependencies, where the project uses them",
            platform: .apple,
            requires: "CocoaPods, and a committed Podfile.lock",
            availableHere: resolves("pod", environment: environment),
            blocker: resolves("pod", environment: environment) ? nil : "no 'pod' on PATH",
            commands: [
                "pod --version",
                "pod install --repo-update",
                "xcodebuild -workspace <name>.xcworkspace -scheme <scheme>",
            ],
            ownerAction: "run 'pod install' yourself. APEX does not install pods, does not resolve dependencies implicitly and does not migrate a CocoaPods project to SwiftPM: all three change the project",
            estimatedDownloadMegabytes: 500,
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "apple.build",
            title: "Native compilation",
            platform: .apple,
            requires: "Xcode, a scheme and a destination",
            availableHere: hasXcodebuild,
            blocker: hasXcodebuild ? nil : "no 'xcodebuild' on PATH, so nothing was compiled and the build requirement reports unsupported rather than passing",
            commands: [
                "xcodebuild build -scheme <scheme> -configuration Release -destination 'generic/platform=iOS' -resultBundlePath build.xcresult",
            ],
            ownerAction: "an Xcode build phase or project script is executable code the project controls; run this only on a project you trust, and APEX requires --allow-build before it will run one",
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "apple.test",
            title: "XCTest execution and a result bundle",
            platform: .apple,
            requires: "Xcode and a simulator runtime, or a provisioned device",
            availableHere: hasXcodebuild,
            blocker: hasXcodebuild ? nil : "no 'xcodebuild' on PATH, so no test ran and no result bundle exists",
            commands: [
                "xcodebuild test -scheme <scheme> -destination 'platform=iOS Simulator,name=iPhone 16' -resultBundlePath test.xcresult",
                "xcrun xcresulttool get test-report summary --path test.xcresult --format json",
            ],
            ownerAction: "capture the .xcresult and hand it to 'apex certify import'. APEX parses no XCResult format it has not run against a real bundle",
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "apple.xcresulttool",
            title: "Structured XCResult extraction",
            platform: .apple,
            requires: "xcrun xcresulttool, whose output format differs between Xcode versions",
            availableHere: hasXcresulttool && onMacOS,
            blocker: (hasXcresulttool && onMacOS) ? nil : "no 'xcrun' on a macOS host, so no result bundle has ever been read by this build of APEX",
            commands: [
                "xcrun xcresulttool version",
                "xcrun xcresulttool get test-report summary --path <bundle>.xcresult --format json",
                "xcrun xcresulttool get test-report tests --path <bundle>.xcresult --format json",
            ],
            ownerAction: "record 'xcresulttool version' with the first bundle: the JSON APEX would parse is version-dependent, and APEX claims support for no format it has not seen",
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "apple.signature",
            title: "Signature and entitlement verification",
            platform: .apple,
            requires: "codesign and security, on macOS",
            availableHere: hasCodesign && onMacOS,
            blocker: (hasCodesign && onMacOS) ? nil : "no 'codesign' on a macOS host, so signature verification reports unsupported and the presence of a _CodeSignature directory is all APEX can observe",
            commands: [
                "codesign --verify --deep --strict --verbose=2 <app>",
                "codesign -d --entitlements :- <app>",
                "codesign -dvv <app>",
                "security cms -D -i <app>/embedded.mobileprovision",
            ],
            ownerAction: "run these on the signed artifact. APEX reads no private key, creates no certificate and changes no signing setting",
            requiresSigningMaterial: true,
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "apple.device",
            title: "Physical-device testing",
            platform: .apple,
            requires: "a provisioned iOS device, or a device farm",
            availableHere: false,
            blocker: "APEX has no device and does not look for one. A simulator result is a simulator result and the gate's physicalDeviceTesting requirement will not accept it",
            commands: [
                "xcrun devicectl list devices",
                "xcodebuild test -scheme <scheme> -destination 'platform=iOS,id=<udid>'",
            ],
            ownerAction: "run the suite on a device the owner holds, or on a device farm. A farm is billed per device-minute and an Apple Developer Program membership is 99 USD a year",
            requiresPhysicalDevice: true,
            requiresSigningMaterial: true,
            cost: .paidService
        ))

        // MARK: Kotlin and Android
        requirements.append(NativeRequirement(
            id: "android.jdk",
            title: "A JDK",
            platform: .android,
            requires: "JDK 17 or 21",
            availableHere: hasJava,
            blocker: hasJava ? nil : "no 'java' on PATH",
            commands: ["java -version", "javac -version"],
            ownerAction: hasJava ? nil : "install a JDK 17 or 21 build",
            estimatedDownloadMegabytes: hasJava ? nil : 200,
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "android.kotlinc",
            title: "The Kotlin compiler",
            platform: .android,
            requires: "kotlinc 2.x",
            availableHere: hasKotlinc,
            blocker: hasKotlinc ? nil : "no 'kotlinc' on PATH. This is the blocker that keeps four Kotlin tests reporting as skipped and the Kotlin lane conditional",
            commands: ["kotlinc -version", "kotlinc <sources> -d out"],
            ownerAction: hasKotlinc ? nil : "install the Kotlin compiler, or run the Kotlin lane in a container that ships it. APEX downloads no toolchain",
            estimatedDownloadMegabytes: hasKotlinc ? nil : 120,
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "android.gradle",
            title: "A Gradle distribution and the project's real task names",
            platform: .android,
            requires: "Gradle, or the project's wrapper",
            availableHere: hasGradle,
            blocker: hasGradle ? nil : "no 'gradle' on PATH, and APEX will not run a project's './gradlew' without authorization",
            commands: [
                "gradle --version",
                "gradle -q tasks --all",
                "gradle :<module>:compile<Variant>Kotlin",
                "gradle :<module>:test<Variant>UnitTest",
                "gradle :<module>:assemble<Variant>",
                "gradle :<module>:bundle<Variant>",
                "gradle :<module>:connectedAndroidTest",
            ],
            ownerAction: "list the real task names with 'gradle tasks --all' and name them explicitly. No two Android projects have the same variants, and APEX assumes none. A cached, skipped, up-to-date or NO-SOURCE task is not a fresh execution and APEX will not count one",
            estimatedDownloadMegabytes: hasGradle ? nil : 150,
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "android.sdk",
            title: "Android SDK platform and build-tools",
            platform: .android,
            requires: "an Android SDK with one platform and one build-tools release",
            availableHere: hasAapt2,
            blocker: hasAapt2 ? nil : "no 'aapt2' on PATH. Command-line tools alone are not enough: 'apkanalyzer' exits with 'Cannot locate latest build tools' until a build-tools package is installed",
            commands: [
                "sdkmanager --list_installed",
                "sdkmanager 'platform-tools' 'platforms;android-35' 'build-tools;35.0.0'",
                "aapt2 dump badging <apk>",
                "apkanalyzer manifest print <apk>",
            ],
            ownerAction: "install the SDK packages yourself. This is the action that would let APEX read an application id, version code, version name and debuggable flag out of an APK's binary manifest, which it otherwise reports as not decoded",
            estimatedDownloadMegabytes: hasAapt2 ? nil : 800,
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "android.signature",
            title: "APK signature verification",
            platform: .android,
            requires: "apksigner, from the Android SDK build-tools",
            availableHere: hasApksigner,
            blocker: hasApksigner ? nil : "no 'apksigner' on PATH, so APK signature verification reports unsupported and only the presence of signing structures is observed",
            commands: [
                "apksigner verify --verbose --print-certs <apk>",
            ],
            ownerAction: "run this on the APK a device would install. An AAB is a separate operation: Play re-signs it, so verify the APKs bundletool generates rather than the bundle",
            requiresSigningMaterial: true,
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "android.bundle",
            title: "App bundle validation",
            platform: .android,
            requires: "bundletool",
            availableHere: hasBundletool,
            blocker: hasBundletool ? nil : "no 'bundletool' on PATH",
            commands: [
                "bundletool validate --bundle <aab>",
                "bundletool build-apks --bundle <aab> --output out.apks --mode universal",
                "apksigner verify --verbose out/universal.apk",
            ],
            ownerAction: "validate the bundle and verify the generated APKs separately. Local inspection establishes nothing about Play acceptance",
            estimatedDownloadMegabytes: hasBundletool ? nil : 50,
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "android.device",
            title: "Instrumentation tests on a device or emulator",
            platform: .android,
            requires: "adb, and a device or an emulator image",
            availableHere: hasAdb,
            blocker: hasAdb ? nil : "no 'adb' on PATH and no device",
            commands: [
                "adb devices -l",
                "gradle :<module>:connectedAndroidTest",
            ],
            ownerAction: "connect a device, or install a system image for the emulator. An emulator destination will not satisfy the gate's physicalDeviceTesting requirement",
            estimatedDownloadMegabytes: hasAdb ? nil : 1_500,
            requiresPhysicalDevice: true,
            cost: .freeLocal
        ))

        // MARK: portable
        requirements.append(NativeRequirement(
            id: "portable.digest",
            title: "Artifact digest verification",
            platform: .portable,
            requires: "one of sha256sum, shasum or openssl",
            availableHere: hasDigest,
            blocker: hasDigest ? nil : ArtifactHasher.unavailableReason,
            commands: ["sha256sum <artifact>", "shasum -a 256 <artifact>", "openssl dgst -sha256 -r <artifact>"],
            ownerAction: hasDigest ? nil : "install coreutils, perl's shasum or openssl. Without one, every declared digest is checked for shape only",
            cost: .freeLocal
        ))
        requirements.append(NativeRequirement(
            id: "portable.apkanalyzer-note",
            title: "APK inspection without the SDK",
            platform: .portable,
            requires: "nothing: this is what APEX does on any host",
            availableHere: true,
            commands: ["apex certify inspect <artifact> --json"],
            ownerAction: "the DEX inventory, ABI inventory, resource count, signing-structure presence and archive safety are read portably. The application id, version code, version name and debuggable flag are not, because they live in a binary manifest APEX does not decode"
                + (hasApkanalyzer && !hasAapt2 ? ". 'apkanalyzer' is on PATH here and cannot run: it needs build-tools" : ""),
            cost: .freeLocal
        ))

        return NativeVerificationPlan(
            generatedAt: now,
            projectName: projectName,
            hostPlatform: hostPlatform,
            requirements: requirements,
            limitations: [
                noDispatchLimitation,
                argumentsUnverifiedLimitation,
                downloadEstimateLimitation,
                gradleWrapperLimitation,
            ]
        )
    }
}
