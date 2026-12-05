import ApexCore
import Foundation

/// Read-only project discovery.
///
/// The scanner opens files for reading only, never executes anything the project
/// controls, and never leaves the project root. Symbolic links are not followed
/// by default; when they are, a link escaping the root is still refused and a
/// device/inode set stops traversal loops.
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

        var kinds: Set<ProjectKind> = []
        for manifest in walker.manifests {
            let name = URL(fileURLWithPath: manifest.path).lastPathComponent
            if name.hasPrefix("Package") && name.hasSuffix(".swift") { kinds.insert(.swiftPackage) }
            if name == "Podfile" { kinds.insert(.cocoaPods) }
            if name == "Cartfile" { kinds.insert(.carthage) }
        }
        if !walker.xcodeProjects.isEmpty { kinds.insert(.xcodeProject) }
        if !walker.xcodeWorkspaces.isEmpty { kinds.insert(.xcodeWorkspace) }
        if kinds.isEmpty { kinds.insert(.unknown) }

        var notes = walker.notes
        notes.append("Source classification is inferred from directory layout and file names; it is not read from any build system.")
        if kinds.contains(.swiftPackage) {
            notes.append("Declared package targets require executing Package.swift and are reported by the 'swiftpm.manifest' verification check, not by inspect.")
        }
        if walker.truncated {
            notes.append("Walk stopped at discovery.maximumFileCount (\(options.maximumFileCount)); the inventory is incomplete.")
        }

        return ProjectInventory(
            projectName: projectName,
            projectRoot: location.root.path,
            detectedKinds: kinds.sorted { $0.rawValue < $1.rawValue },
            manifests: (walker.manifests + walker.xcodeProjects + walker.xcodeWorkspaces).sorted { $0.path < $1.path },
            lockfiles: walker.lockfiles.sorted { $0.path < $1.path },
            productionSources: walker.productionSources.sorted { $0.path < $1.path },
            testSources: walker.testSources.sorted { $0.path < $1.path },
            unclassifiedSources: walker.unclassifiedSources.sorted { $0.path < $1.path },
            excludedDirectories: walker.excluded.sorted(),
            unreadablePaths: walker.unreadable.sorted(),
            symlinksNotFollowed: walker.symlinks.sorted(),
            git: Self.readGitMetadata(root: location.root),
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

/// Mutable traversal state, kept separate from the scanner's configuration.
private struct Walker {
    let root: URL
    let options: ApexConfiguration.DiscoveryOptions

    var manifests: [DiscoveredFile] = []
    var lockfiles: [DiscoveredFile] = []
    var xcodeProjects: [DiscoveredFile] = []
    var xcodeWorkspaces: [DiscoveredFile] = []
    var productionSources: [SourceFile] = []
    var testSources: [SourceFile] = []
    var unclassifiedSources: [SourceFile] = []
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

        let isVersionedManifest = name.hasPrefix("Package@swift-") && name.hasSuffix(".swift")
        if ProjectScannerNames.manifests.contains(name) || isVersionedManifest {
            manifests.append(DiscoveredFile(path: relative, byteCount: byteCount))
            return
        }
        if ProjectScannerNames.lockfiles.contains(name) {
            lockfiles.append(DiscoveredFile(path: relative, byteCount: byteCount))
            return
        }
        if name.hasSuffix(".podspec") {
            manifests.append(DiscoveredFile(path: relative, byteCount: byteCount))
            return
        }
        guard name.hasSuffix(".swift") else { return }
        if !FileManager.default.isReadableFile(atPath: url.path) {
            unreadable.insert(relative)
            return
        }
        classify(relative: relative, name: name)
    }

    private mutating func classify(relative: String, name: String) {
        let components = relative.split(separator: "/").map(String.init).dropLast()
        if let directory = components.first(where: { ProjectScannerNames.testDirectories.contains($0) }) {
            testSources.append(SourceFile(path: relative, basis: .inferred, reason: "under a '\(directory)' directory"))
            return
        }
        if name.hasSuffix("Tests.swift") || name.hasSuffix("Test.swift") || name.hasSuffix("Spec.swift") {
            testSources.append(SourceFile(path: relative, basis: .inferred, reason: "file name suffix suggests a test source"))
            return
        }
        if let directory = components.first(where: { ProjectScannerNames.productionDirectories.contains($0) }) {
            productionSources.append(SourceFile(path: relative, basis: .inferred, reason: "under a '\(directory)' directory"))
            return
        }
        if components.isEmpty {
            productionSources.append(SourceFile(path: relative, basis: .inferred, reason: "Swift file at the project root"))
            return
        }
        unclassifiedSources.append(SourceFile(path: relative, basis: .inferred, reason: "no recognized source or test directory in its path"))
    }
}

/// Name tables shared between the scanner and its private walker.
enum ProjectScannerNames {
    static let manifests: Set<String> = ["Package.swift", "Podfile", "Cartfile", "Project.swift"]
    static let lockfiles: Set<String> = ["Package.resolved", "Podfile.lock", "Cartfile.resolved"]
    static let testDirectories: Set<String> = ["Tests", "tests", "test", "UITests", "XCTests"]
    static let productionDirectories: Set<String> = ["Sources", "Source", "src", "App", "lib"]
}
