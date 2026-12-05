import ApexCore
import Foundation

/// What a project root turned out to contain, as classified by read-only
/// inspection. The classification vocabulary lives in ApexCore because evidence
/// and reporting both use it; this alias keeps the APEX 0.1 spelling working.
public typealias ProjectKind = ComponentClassification

public struct DiscoveredFile: Codable, Sendable, Equatable {
    public var path: String
    public var byteCount: Int?

    public init(path: String, byteCount: Int? = nil) {
        self.path = path
        self.byteCount = byteCount
    }
}

public struct SourceFile: Codable, Sendable, Equatable {
    public var path: String
    public var basis: ClassificationBasis
    public var reason: String
    /// Added in inventory schema 2. A record written by APEX 0.1 held Swift
    /// sources only, so an absent value decodes as Swift.
    public var language: SourceLanguage
    /// The component that owns this file, or nil when no component claims it.
    public var componentID: String?

    public init(
        path: String,
        basis: ClassificationBasis,
        reason: String,
        language: SourceLanguage = .swift,
        componentID: String? = nil
    ) {
        self.path = path
        self.basis = basis
        self.reason = reason
        self.language = language
        self.componentID = componentID
    }

    private enum CodingKeys: String, CodingKey { case path, basis, reason, language, componentID }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        path = try container.decode(String.self, forKey: .path)
        basis = try container.decode(ClassificationBasis.self, forKey: .basis)
        reason = try container.decode(String.self, forKey: .reason)
        language = try container.decodeIfPresent(SourceLanguage.self, forKey: .language) ?? .swift
        componentID = try container.decodeIfPresent(String.self, forKey: .componentID)
    }
}

/// Read from `.git` as plain files. APEX does not run `git` during inspection.
public struct GitMetadata: Codable, Sendable, Equatable {
    public var headRevision: String?
    public var branch: String?

    public init(headRevision: String?, branch: String?) {
        self.headRevision = headRevision
        self.branch = branch
    }
}

/// Targets a Swift package declares. Populating this requires executing
/// `Package.swift`, which is a verification operation, never part of `inspect`.
public struct DeclaredTargets: Codable, Sendable, Equatable {
    public var basis: ClassificationBasis
    public var targets: [String]
    public var testTargets: [String]
    public var platforms: [String]
    public var dependencies: [String]

    public init(
        basis: ClassificationBasis,
        targets: [String] = [],
        testTargets: [String] = [],
        platforms: [String] = [],
        dependencies: [String] = []
    ) {
        self.basis = basis
        self.targets = targets
        self.testTargets = testTargets
        self.platforms = platforms
        self.dependencies = dependencies
    }
}

/// A Gradle Wrapper as observed on disk. Nothing here is executed: a wrapper
/// script and its JAR are project-controlled executable content.
public struct GradleWrapperRecord: Codable, Sendable, Equatable {
    public var propertiesPath: String
    public var distributionURL: String?
    public var distributionChecksum: String?
    public var wrapperChecksum: String?
    public var jarPath: String?
    public var jarByteCount: Int?
    public var scriptPaths: [String]

    public init(
        propertiesPath: String,
        distributionURL: String? = nil,
        distributionChecksum: String? = nil,
        wrapperChecksum: String? = nil,
        jarPath: String? = nil,
        jarByteCount: Int? = nil,
        scriptPaths: [String] = []
    ) {
        self.propertiesPath = propertiesPath
        self.distributionURL = distributionURL
        self.distributionChecksum = distributionChecksum
        self.wrapperChecksum = wrapperChecksum
        self.jarPath = jarPath
        self.jarByteCount = jarByteCount
        self.scriptPaths = scriptPaths
    }
}

public struct ProjectInventory: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 3
    /// Versions 1 and 2 are read unchanged: every field added since is
    /// optional with a documented default
    /// (ADR 0009).
    public static let supportedSchemaVersions = [1, 2, 3]

    public var schemaVersion: Int
    public var projectName: String
    public var projectRoot: String
    public var detectedKinds: [ProjectKind]
    public var manifests: [DiscoveredFile]
    public var lockfiles: [DiscoveredFile]
    /// Property lists, entitlements and Android network security configuration,
    /// which policy rules read. Added in schema 3; absent in an older record,
    /// where it decodes as empty and a rule needing one reports
    /// `not_applicable` rather than a pass.
    public var configurationFiles: [DiscoveredFile]
    public var productionSources: [SourceFile]
    public var testSources: [SourceFile]
    public var unclassifiedSources: [SourceFile]
    public var excludedDirectories: [String]
    public var unreadablePaths: [String]
    public var symlinksNotFollowed: [String]
    public var git: GitMetadata?
    public var declaredTargets: DeclaredTargets?
    /// Independently buildable parts of the repository. Added in schema 2.
    public var components: [ProjectComponent]
    public var gradleWrappers: [GradleWrapperRecord]
    /// True when `discovery.maximumFileCount` stopped the walk early.
    public var truncated: Bool
    public var notes: [String]

    public init(
        schemaVersion: Int = ProjectInventory.currentSchemaVersion,
        projectName: String,
        projectRoot: String,
        detectedKinds: [ProjectKind],
        manifests: [DiscoveredFile],
        lockfiles: [DiscoveredFile],
        configurationFiles: [DiscoveredFile] = [],
        productionSources: [SourceFile],
        testSources: [SourceFile],
        unclassifiedSources: [SourceFile],
        excludedDirectories: [String],
        unreadablePaths: [String],
        symlinksNotFollowed: [String],
        git: GitMetadata?,
        declaredTargets: DeclaredTargets? = nil,
        components: [ProjectComponent] = [],
        gradleWrappers: [GradleWrapperRecord] = [],
        truncated: Bool,
        notes: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.projectName = projectName
        self.projectRoot = projectRoot
        self.detectedKinds = detectedKinds
        self.manifests = manifests
        self.lockfiles = lockfiles
        self.configurationFiles = configurationFiles
        self.productionSources = productionSources
        self.testSources = testSources
        self.unclassifiedSources = unclassifiedSources
        self.excludedDirectories = excludedDirectories
        self.unreadablePaths = unreadablePaths
        self.symlinksNotFollowed = symlinksNotFollowed
        self.git = git
        self.declaredTargets = declaredTargets
        self.components = components
        self.gradleWrappers = gradleWrappers
        self.truncated = truncated
        self.notes = notes
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, projectName, projectRoot, detectedKinds, manifests, lockfiles, configurationFiles
        case productionSources, testSources, unclassifiedSources, excludedDirectories
        case unreadablePaths, symlinksNotFollowed, git, declaredTargets, components
        case gradleWrappers, truncated, notes
    }

    /// Decodes a schema-1 inventory as well as a schema-2 one: the fields added
    /// in 2 are absent from an APEX 0.1 record and default to empty.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        guard Self.supportedSchemaVersions.contains(schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: schemaVersion, supported: Self.currentSchemaVersion)
        }
        projectName = try container.decode(String.self, forKey: .projectName)
        projectRoot = try container.decode(String.self, forKey: .projectRoot)
        detectedKinds = try container.decode([ProjectKind].self, forKey: .detectedKinds)
        manifests = try container.decode([DiscoveredFile].self, forKey: .manifests)
        lockfiles = try container.decode([DiscoveredFile].self, forKey: .lockfiles)
        configurationFiles = try container.decodeIfPresent([DiscoveredFile].self, forKey: .configurationFiles) ?? []
        productionSources = try container.decode([SourceFile].self, forKey: .productionSources)
        testSources = try container.decode([SourceFile].self, forKey: .testSources)
        unclassifiedSources = try container.decode([SourceFile].self, forKey: .unclassifiedSources)
        excludedDirectories = try container.decode([String].self, forKey: .excludedDirectories)
        unreadablePaths = try container.decode([String].self, forKey: .unreadablePaths)
        symlinksNotFollowed = try container.decode([String].self, forKey: .symlinksNotFollowed)
        git = try container.decodeIfPresent(GitMetadata.self, forKey: .git)
        declaredTargets = try container.decodeIfPresent(DeclaredTargets.self, forKey: .declaredTargets)
        components = try container.decodeIfPresent([ProjectComponent].self, forKey: .components) ?? []
        gradleWrappers = try container.decodeIfPresent([GradleWrapperRecord].self, forKey: .gradleWrappers) ?? []
        truncated = try container.decode(Bool.self, forKey: .truncated)
        notes = try container.decode([String].self, forKey: .notes)
    }

    public var allSources: [SourceFile] {
        productionSources + testSources + unclassifiedSources
    }

    /// Every source file counted once, regardless of language.
    public var totalSourceFileCount: Int {
        productionSources.count + testSources.count + unclassifiedSources.count
    }

    /// Swift sources only, preserving the APEX 0.1 meaning of this name.
    public var totalSwiftFileCount: Int {
        allSources.filter { $0.language == .swift }.count
    }

    public var sourceCountsByLanguage: [String: Int] {
        var counts: [String: Int] = [:]
        for source in allSources {
            counts[source.language.rawValue, default: 0] += 1
        }
        return counts
    }

    public func component(id: String) -> ProjectComponent? {
        components.first { $0.id == id }
    }

    public func components(ecosystem: Ecosystem) -> [ProjectComponent] {
        components.filter { $0.ecosystem == ecosystem }
    }

    public var detectedEcosystems: [Ecosystem] {
        var seen: [Ecosystem] = []
        for component in components {
            guard let ecosystem = component.ecosystem, !seen.contains(ecosystem) else { continue }
            seen.append(ecosystem)
        }
        return seen.sorted { $0.rawValue < $1.rawValue }
    }

    public var summary: InventorySummary {
        InventorySummary(
            detectedKinds: detectedKinds.map(\.rawValue),
            productionSourceCount: productionSources.count,
            testSourceCount: testSources.count,
            unclassifiedSourceCount: unclassifiedSources.count,
            manifestCount: manifests.count,
            excludedDirectoryCount: excludedDirectories.count,
            truncated: truncated,
            sourceCountsByLanguage: sourceCountsByLanguage,
            components: components.map {
                ComponentSummary(
                    id: $0.id,
                    classification: $0.classification.rawValue,
                    ecosystem: $0.ecosystem?.rawValue,
                    sourceCount: $0.sourceCounts.total
                )
            }
        )
    }

    /// Absolute paths of production and unclassified sources, for checks that
    /// need to read files rather than report them.
    public func absoluteSourcePaths(
        root: URL,
        includeTests: Bool,
        language: SourceLanguage? = .swift,
        componentID: String? = nil
    ) -> [String] {
        var sources = productionSources + unclassifiedSources
        if includeTests { sources += testSources }
        if let language { sources = sources.filter { $0.language == language } }
        if let componentID { sources = sources.filter { $0.componentID == componentID } }
        return sources.map(\.path).sorted().map { root.appendingPathComponent($0).path }
    }
}
