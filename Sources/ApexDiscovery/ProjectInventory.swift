import ApexCore
import Foundation

public enum ProjectKind: String, Codable, Sendable, CaseIterable {
    case swiftPackage = "swift_package"
    case xcodeProject = "xcode_project"
    case xcodeWorkspace = "xcode_workspace"
    case cocoaPods = "cocoapods"
    case carthage
    case unknown
}

/// How a classification was reached. Observed facts and inferences are never merged.
public enum ClassificationBasis: String, Codable, Sendable {
    /// Taken directly from the filesystem, such as a manifest that exists.
    case observed
    /// Derived from a naming or layout convention and may be wrong.
    case inferred
}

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

    public init(path: String, basis: ClassificationBasis, reason: String) {
        self.path = path
        self.basis = basis
        self.reason = reason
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

public struct ProjectInventory: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var projectName: String
    public var projectRoot: String
    public var detectedKinds: [ProjectKind]
    public var manifests: [DiscoveredFile]
    public var lockfiles: [DiscoveredFile]
    public var productionSources: [SourceFile]
    public var testSources: [SourceFile]
    public var unclassifiedSources: [SourceFile]
    public var excludedDirectories: [String]
    public var unreadablePaths: [String]
    public var symlinksNotFollowed: [String]
    public var git: GitMetadata?
    public var declaredTargets: DeclaredTargets?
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
        productionSources: [SourceFile],
        testSources: [SourceFile],
        unclassifiedSources: [SourceFile],
        excludedDirectories: [String],
        unreadablePaths: [String],
        symlinksNotFollowed: [String],
        git: GitMetadata?,
        declaredTargets: DeclaredTargets? = nil,
        truncated: Bool,
        notes: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.projectName = projectName
        self.projectRoot = projectRoot
        self.detectedKinds = detectedKinds
        self.manifests = manifests
        self.lockfiles = lockfiles
        self.productionSources = productionSources
        self.testSources = testSources
        self.unclassifiedSources = unclassifiedSources
        self.excludedDirectories = excludedDirectories
        self.unreadablePaths = unreadablePaths
        self.symlinksNotFollowed = symlinksNotFollowed
        self.git = git
        self.declaredTargets = declaredTargets
        self.truncated = truncated
        self.notes = notes
    }

    public var totalSwiftFileCount: Int {
        productionSources.count + testSources.count + unclassifiedSources.count
    }

    public var summary: InventorySummary {
        InventorySummary(
            detectedKinds: detectedKinds.map(\.rawValue),
            productionSourceCount: productionSources.count,
            testSourceCount: testSources.count,
            unclassifiedSourceCount: unclassifiedSources.count,
            manifestCount: manifests.count,
            excludedDirectoryCount: excludedDirectories.count,
            truncated: truncated
        )
    }

    /// Absolute paths of production and unclassified sources, for checks that
    /// need to read files rather than report them.
    public func absoluteSourcePaths(root: URL, includeTests: Bool) -> [String] {
        var relatives = productionSources.map(\.path) + unclassifiedSources.map(\.path)
        if includeTests { relatives += testSources.map(\.path) }
        return relatives.sorted().map { root.appendingPathComponent($0).path }
    }
}
