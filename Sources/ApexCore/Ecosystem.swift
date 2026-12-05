import Foundation

/// An ecosystem APEX has an adapter for.
///
/// This is an adapter identity, not a classification of a project: a repository
/// can contain components from several ecosystems, and a component's ecosystem
/// is recorded separately from its language, build system and target platform.
public enum Ecosystem: String, Codable, Sendable, CaseIterable {
    case swift
    case kotlin

    public static func parse(_ raw: String) throws -> Ecosystem {
        guard let ecosystem = Ecosystem(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown ecosystem '\(raw)'. Available: \(Ecosystem.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return ecosystem
    }
}

/// The language a source file is written in.
///
/// Kept apart from ecosystem on purpose: a `.kt` file does not imply Android,
/// and a `.swift` file does not imply an Apple platform.
public enum SourceLanguage: String, Codable, Sendable, CaseIterable {
    case swift
    case kotlin
    case java
    case unknown
}

/// The build system that owns a component's sources.
public enum BuildSystem: String, Codable, Sendable, CaseIterable {
    case swiftpm
    case xcode
    case cocoapods
    case carthage
    case gradle
    case maven
    case unknown
}

/// Where a component's output is meant to run. `unknown` is a real answer and is
/// never upgraded to a guess.
public enum TargetPlatform: String, Codable, Sendable, CaseIterable {
    case jvm
    case android
    case apple
    case linux
    case multiplatform
    case unknown
}

/// How a classification was reached. Observed facts and inferences are never merged.
public enum ClassificationBasis: String, Codable, Sendable {
    /// Taken directly from the filesystem, such as a manifest that exists.
    case observed
    /// Derived from a naming or layout convention and may be wrong.
    case inferred
}

/// One fact behind a classification, with the path it was read from.
public struct ClassificationEvidence: Codable, Sendable, Equatable {
    public var basis: ClassificationBasis
    public var path: String?
    public var detail: String

    public init(basis: ClassificationBasis, path: String? = nil, detail: String) {
        self.basis = basis
        self.path = path
        self.detail = detail
    }
}

/// What a component's sources look like, split by classification and language.
public struct SourceCounts: Codable, Sendable, Equatable {
    public var production: Int
    public var test: Int
    public var unclassified: Int
    /// Keyed by `SourceLanguage.rawValue`, counting every source regardless of
    /// its production/test classification.
    public var byLanguage: [String: Int]

    public init(production: Int = 0, test: Int = 0, unclassified: Int = 0, byLanguage: [String: Int] = [:]) {
        self.production = production
        self.test = test
        self.unclassified = unclassified
        self.byLanguage = byLanguage
    }

    public var total: Int { production + test + unclassified }
}

/// What a component is, as far as read-only inspection can tell.
///
/// `unknown` is used whenever the observable facts do not settle the question;
/// it is never replaced by the most likely answer.
public enum ComponentClassification: String, Codable, Sendable, CaseIterable {
    case swiftPackage = "swift_package"
    case xcodeProject = "xcode_project"
    case xcodeWorkspace = "xcode_workspace"
    case cocoaPods = "cocoapods"
    case carthage
    case gradleBuild = "gradle_build"
    case kotlinJVMModule = "kotlin_jvm_module"
    case javaJVMModule = "java_jvm_module"
    case androidApplication = "android_application"
    case androidLibrary = "android_library"
    case kotlinMultiplatformModule = "kotlin_multiplatform_module"
    case mavenProject = "maven_project"
    case unknown
}

/// One independently buildable part of a repository.
///
/// A component's `id` is derived from its build system and its path relative to
/// the project root, so it is stable across machines and comparable between two
/// evidence bundles.
public struct ProjectComponent: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    /// Component root, relative to the project root. `"."` is the project root itself.
    public var relativePath: String
    /// `nil` when no APEX adapter claims this component.
    public var ecosystem: Ecosystem?
    public var classification: ComponentClassification
    public var buildSystems: [BuildSystem]
    public var languages: [SourceLanguage]
    public var targetPlatforms: [TargetPlatform]
    public var evidence: [ClassificationEvidence]
    public var sourceCounts: SourceCounts

    public init(
        id: String,
        name: String,
        relativePath: String,
        ecosystem: Ecosystem?,
        classification: ComponentClassification,
        buildSystems: [BuildSystem],
        languages: [SourceLanguage],
        targetPlatforms: [TargetPlatform],
        evidence: [ClassificationEvidence],
        sourceCounts: SourceCounts
    ) {
        self.id = id
        self.name = name
        self.relativePath = relativePath
        self.ecosystem = ecosystem
        self.classification = classification
        self.buildSystems = buildSystems
        self.languages = languages
        self.targetPlatforms = targetPlatforms
        self.evidence = evidence
        self.sourceCounts = sourceCounts
    }

    /// `<build system>:<path>`, with a qualifier only where one directory holds
    /// two components of the same build system, as an `.xcodeproj` and an
    /// `.xcworkspace` side by side do.
    public static func identifier(buildSystem: BuildSystem, relativePath: String, qualifier: String? = nil) -> String {
        let base = "\(buildSystem.rawValue):\(relativePath)"
        guard let qualifier else { return base }
        return "\(base)#\(qualifier)"
    }
}

/// A component as recorded in an evidence bundle: enough to compare two runs
/// without carrying the whole inventory.
public struct ComponentSummary: Codable, Sendable, Equatable {
    public var id: String
    public var classification: String
    public var ecosystem: String?
    public var sourceCount: Int

    public init(id: String, classification: String, ecosystem: String?, sourceCount: Int) {
        self.id = id
        self.classification = classification
        self.ecosystem = ecosystem
        self.sourceCount = sourceCount
    }
}

/// A capability a check needs before it can run, named as `apex doctor` names it.
public struct RequiredCapability: Sendable, Equatable {
    public var id: String
    public var reason: String

    public init(id: String, reason: String) {
        self.id = id
        self.reason = reason
    }
}

/// What a check is, independent of running it.
///
/// The CLI builds its help, its authorization prompts and `apex doctor
/// --require` from these, so a new check cannot be added without declaring what
/// it needs and whether it runs code the inspected project controls.
public struct CheckDescriptor: Sendable, Equatable {
    public var id: String
    public var title: String
    /// `nil` for a check that belongs to no single ecosystem.
    public var ecosystem: Ecosystem?
    /// True when running the check executes code from the inspected project.
    public var executesProjectCode: Bool
    public var requiredCapabilities: [RequiredCapability]
    /// One line, used in `apex verify --help`.
    public var synopsis: String

    public init(
        id: String,
        title: String,
        ecosystem: Ecosystem?,
        executesProjectCode: Bool,
        requiredCapabilities: [RequiredCapability] = [],
        synopsis: String
    ) {
        self.id = id
        self.title = title
        self.ecosystem = ecosystem
        self.executesProjectCode = executesProjectCode
        self.requiredCapabilities = requiredCapabilities
        self.synopsis = synopsis
    }
}

/// Which operations a run is allowed to perform on the inspected project.
///
/// Every field defaults to `false`. Authorization is granted per run, never
/// inferred from the presence of a toolchain.
public struct ExecutionAuthorization: Sendable, Equatable {
    public var manifest: Bool
    public var build: Bool
    public var test: Bool

    public init(manifest: Bool = false, build: Bool = false, test: Bool = false) {
        self.manifest = manifest
        self.build = build
        self.test = test
    }

    public static let none = ExecutionAuthorization()
}
