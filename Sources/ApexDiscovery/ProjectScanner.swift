import ApexCore
import Foundation

/// Read-only project discovery.
///
/// The scanner opens files for reading only, never executes anything the project
/// controls, and never leaves the project root. Symbolic links are not followed
/// by default; when they are, a link escaping the root is still refused and a
/// device/inode set stops traversal loops.
///
/// One walk covers every language. Each source file is assigned to exactly one
/// component, so a repository holding both an Xcode project and a Podfile in the
/// same directory cannot count its sources twice.
public struct ProjectScanner: Sendable {
    public let location: ProjectLocation
    public let options: ApexConfiguration.DiscoveryOptions
    public let projectName: String

    public init(location: ProjectLocation, options: ApexConfiguration.DiscoveryOptions, projectName: String) {
        self.location = location
        self.options = options
        self.projectName = projectName
    }

    public init(location: ProjectLocation, configuration: ApexConfiguration?) {
        self.init(
            location: location,
            options: configuration?.discovery ?? ApexConfiguration.DiscoveryOptions(),
            projectName: configuration?.project.name ?? location.displayName
        )
    }

    public func scan() throws -> ProjectInventory {
        var walker = Walker(root: location.root, options: options)
        let roots = options.sourceRoots.isEmpty
            ? [location.root]
            : options.sourceRoots.map { location.root.appendingPathComponent($0, isDirectory: true) }
        for root in roots {
            guard FileManager.default.fileExists(atPath: root.path) else {
                walker.notes.append("configured source root does not exist: \(relative(root))")
                continue
            }
            walker.walk(root)
        }

        let detector = ComponentDetector(root: location.root, walker: walker)
        var components = detector.detect()
        let assignment = detector.assignSources(walker.sources, to: components)
        for index in components.indices {
            components[index].sourceCounts = assignment.counts[components[index].id] ?? SourceCounts()
            components[index].languages = (assignment.languages[components[index].id] ?? []).sorted { $0.rawValue < $1.rawValue }
        }

        var kinds = Set(components.map(\.classification))
        if kinds.isEmpty { kinds.insert(.unknown) }

        var notes = walker.notes
        notes.append("Source classification is inferred from directory layout and file names; it is not read from any build system.")
        if kinds.contains(.swiftPackage) {
            notes.append("Declared package targets require executing Package.swift and are reported by the 'swiftpm.manifest' verification check, not by inspect.")
        }
        if components.contains(where: { $0.classification == .kotlinMultiplatformModule }) {
            notes.append("Kotlin Multiplatform source-set directories are a convention. They are not proof of registered Gradle targets, which would require evaluating the build script.")
        }
        if components.contains(where: { $0.buildSystems.contains(.gradle) }) {
            notes.append("Gradle plugin declarations were read from build scripts as text. A plugin applied from a convention plugin or a condition is invisible to inspection, so an absent marker is not proof of absence.")
        }
        if !walker.wrappers.isEmpty {
            notes.append("Gradle Wrapper metadata was read as a file. APEX does not run gradlew to ask its version: a wrapper script and its JAR are project-controlled executable content.")
        }
        if components.contains(where: { $0.ecosystem == nil }) {
            notes.append("Some components have no APEX adapter, so they are inventoried but cannot be verified.")
        }
        if walker.truncated {
            notes.append("Walk stopped at discovery.maximumFileCount (\(options.maximumFileCount)); the inventory is incomplete.")
        }

        return ProjectInventory(
            projectName: projectName,
            projectRoot: location.root.path,
            detectedKinds: kinds.sorted { $0.rawValue < $1.rawValue },
            manifests: walker.manifests.sorted { $0.path < $1.path },
            lockfiles: walker.lockfiles.sorted { $0.path < $1.path },
            configurationFiles: walker.configurationFiles.sorted { $0.path < $1.path },
            productionSources: assignment.production.sorted { $0.path < $1.path },
            testSources: assignment.test.sorted { $0.path < $1.path },
            unclassifiedSources: assignment.unclassified.sorted { $0.path < $1.path },
            excludedDirectories: walker.excluded.sorted(),
            unreadablePaths: walker.unreadable.sorted(),
            symlinksNotFollowed: walker.symlinks.sorted(),
            git: Self.readGitMetadata(root: location.root),
            components: components.sorted { $0.id < $1.id },
            gradleWrappers: detector.wrapperRecords().sorted { $0.propertiesPath < $1.propertiesPath },
            truncated: walker.truncated,
            notes: notes
        )
    }

    private func relative(_ url: URL) -> String {
        Walker.relativePath(of: url, root: location.root)
    }

    /// Reads `.git/HEAD` and the ref it points at. No subprocess, so inspection
    /// stays read-only even on a repository with hostile hooks configured.
    static func readGitMetadata(root: URL) -> GitMetadata? {
        let gitPath = root.appendingPathComponent(".git")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: gitPath.path, isDirectory: &isDirectory) else { return nil }
        let gitDirectory: URL
        if isDirectory.boolValue {
            gitDirectory = gitPath
        } else if let pointer = try? String(contentsOf: gitPath, encoding: .utf8),
                  let suffix = pointer.split(separator: ":").last {
            let target = suffix.trimmingCharacters(in: .whitespacesAndNewlines)
            gitDirectory = target.hasPrefix("/")
                ? URL(fileURLWithPath: target, isDirectory: true)
                : root.appendingPathComponent(target, isDirectory: true)
        } else {
            return nil
        }
        guard let head = try? String(contentsOf: gitDirectory.appendingPathComponent("HEAD"), encoding: .utf8) else {
            return nil
        }
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("ref: ") {
            let ref = String(trimmed.dropFirst(5))
            let branch = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
            if let revision = try? String(contentsOf: gitDirectory.appendingPathComponent(ref), encoding: .utf8) {
                return GitMetadata(
                    headRevision: revision.trimmingCharacters(in: .whitespacesAndNewlines),
                    branch: branch
                )
            }
            if let packed = try? String(contentsOf: gitDirectory.appendingPathComponent("packed-refs"), encoding: .utf8) {
                for line in packed.split(separator: "\n") where line.hasSuffix(" " + ref) {
                    return GitMetadata(headRevision: String(line.prefix(40)), branch: branch)
                }
            }
            return GitMetadata(headRevision: nil, branch: branch)
        }
        return GitMetadata(headRevision: trimmed, branch: nil)
    }
}

/// A source file as found, before it is assigned to a component.
struct FoundSource {
    var relativePath: String
    var name: String
    var language: SourceLanguage
}

/// A manifest as found, keyed by the build system it proves is in use.
struct FoundManifest {
    var relativePath: String
    var directory: String
    var name: String
    var buildSystem: BuildSystem
    var absoluteURL: URL
}

/// Mutable traversal state, kept separate from the scanner's configuration.
struct Walker {
    let root: URL
    let options: ApexConfiguration.DiscoveryOptions

    var manifests: [DiscoveredFile] = []
    var lockfiles: [DiscoveredFile] = []
    var configurationFiles: [DiscoveredFile] = []
    var foundManifests: [FoundManifest] = []
    var sources: [FoundSource] = []
    var xcodeProjects: [DiscoveredFile] = []
    var xcodeWorkspaces: [DiscoveredFile] = []
    /// Absolute URLs of `gradle-wrapper.properties` files.
    var wrappers: [URL] = []
    var wrapperScripts: Set<String> = []
    var wrapperJARs: [String: Int] = [:]
    var excluded: Set<String> = []
    var unreadable: Set<String> = []
    var symlinks: Set<String> = []
    var notes: [String] = []
    var truncated = false

    private var filesSeen = 0
    private var visitedDirectories: Set<String> = []

    init(root: URL, options: ApexConfiguration.DiscoveryOptions) {
        self.root = root
        self.options = options
    }

    static func relativePath(of url: URL, root: URL) -> String {
        let path = url.standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path
        if path == rootPath { return "." }
        if path.hasPrefix(rootPath + "/") { return String(path.dropFirst(rootPath.count + 1)) }
        return path
    }

    static func parentDirectory(of relativePath: String) -> String {
        guard let slash = relativePath.lastIndex(of: "/") else { return "." }
        return String(relativePath[relativePath.startIndex..<slash])
    }

    private func isExcluded(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        let relative = Self.relativePath(of: url, root: root)
        for pattern in options.excludedDirectories {
            if pattern.contains("/") {
                if relative == pattern || relative.hasPrefix(pattern + "/") { return true }
            } else if name == pattern {
                return true
            }
        }
        return false
    }

    /// Identity of a directory, used to stop symlink loops revisiting it.
    private static func identity(of url: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else { return nil }
        return "\(device.uint64Value):\(inode.uint64Value)"
    }

    mutating func walk(_ directory: URL) {
        if truncated { return }
        if let identity = Self.identity(of: directory) {
            guard visitedDirectories.insert(identity).inserted else {
                symlinks.insert(Self.relativePath(of: directory, root: root) + " (already visited; traversal loop avoided)")
                return
            }
        }

        let contents: [URL]
        do {
            contents = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
                options: []
            )
        } catch {
            unreadable.insert(Self.relativePath(of: directory, root: root))
            return
        }

        for url in contents.sorted(by: { $0.path < $1.path }) {
            if truncated { return }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
            let isSymbolicLink = values?.isSymbolicLink ?? false
            let isDirectory = values?.isDirectory ?? false

            if isSymbolicLink {
                guard options.followSymlinks else {
                    symlinks.insert(Self.relativePath(of: url, root: root) + " (symlink; discovery.followSymlinks is false)")
                    continue
                }
                let resolved = url.resolvingSymlinksInPath().standardizedFileURL
                let rootPath = root.standardizedFileURL.path
                guard resolved.path == rootPath || resolved.path.hasPrefix(rootPath + "/") else {
                    symlinks.insert(Self.relativePath(of: url, root: root) + " (symlink target is outside the project root)")
                    continue
                }
            }

            if isDirectory {
                if isExcluded(url) {
                    excluded.insert(Self.relativePath(of: url, root: root))
                    continue
                }
                let name = url.lastPathComponent
                if name.hasSuffix(".xcodeproj") {
                    xcodeProjects.append(DiscoveredFile(path: Self.relativePath(of: url, root: root)))
                    continue
                }
                if name.hasSuffix(".xcworkspace") {
                    xcodeWorkspaces.append(DiscoveredFile(path: Self.relativePath(of: url, root: root)))
                    continue
                }
                walk(url)
                continue
            }

            filesSeen += 1
            if filesSeen > options.maximumFileCount {
                truncated = true
                return
            }
            record(file: url, byteCount: values?.fileSize)
        }
    }

    private mutating func record(file url: URL, byteCount: Int?) {
        let relative = Self.relativePath(of: url, root: root)
        let name = url.lastPathComponent

        if name == EcosystemSignatures.wrapperProperties {
            wrappers.append(url)
            manifests.append(DiscoveredFile(path: relative, byteCount: byteCount))
            return
        }
        if name == EcosystemSignatures.wrapperJAR {
            wrapperJARs[relative] = byteCount
            return
        }
        if EcosystemSignatures.wrapperScripts.contains(name) {
            wrapperScripts.insert(relative)
            return
        }

        let isVersionedManifest = name.hasPrefix("Package@swift-") && name.hasSuffix(".swift")
        if let buildSystem = EcosystemSignatures.manifestBuildSystems[name] {
            manifests.append(DiscoveredFile(path: relative, byteCount: byteCount))
            foundManifests.append(FoundManifest(
                relativePath: relative,
                directory: Self.parentDirectory(of: relative),
                name: name,
                buildSystem: buildSystem,
                absoluteURL: url
            ))
            return
        }
        if isVersionedManifest {
            manifests.append(DiscoveredFile(path: relative, byteCount: byteCount))
            return
        }
        if EcosystemSignatures.lockfiles.contains(name) {
            lockfiles.append(DiscoveredFile(path: relative, byteCount: byteCount))
            return
        }
        if name.hasSuffix(".podspec") {
            manifests.append(DiscoveredFile(path: relative, byteCount: byteCount))
            return
        }
        if EcosystemSignatures.isConfigurationFile(name) {
            configurationFiles.append(DiscoveredFile(path: relative, byteCount: byteCount))
            return
        }
        guard let language = EcosystemSignatures.language(forFileNamed: name) else { return }
        if let suffixes = options.excludedSourceSuffixes, suffixes.contains(where: { name.hasSuffix($0) }) {
            return
        }
        if !FileManager.default.isReadableFile(atPath: url.path) {
            unreadable.insert(relative)
            return
        }
        sources.append(FoundSource(relativePath: relative, name: name, language: language))
    }
}
