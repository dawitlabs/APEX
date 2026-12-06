import ApexCore
import Foundation

/// Where an inspector reads an artifact's parts from.
///
/// Two cases, because an application bundle ships both ways: an `.ipa` and a
/// zipped `.xcarchive` are archives, and an `.app` or an unzipped `.xcarchive`
/// on disk is a directory. One small type with three operations keeps both
/// inspectors from growing two copies of every walk.
///
/// Both cases are read-only, bounded, and refuse to leave the artifact: the
/// archive case never extracts and the directory case never follows a symbolic
/// link out of the root.
public enum ArtifactSource {
    case archive(url: URL, inventory: ArchiveInventory, reader: ArchiveReader)
    case directory(root: URL, entries: [String])

    /// Every entry path, relative to the artifact root.
    public var entryNames: [String] {
        switch self {
        case .archive(_, let inventory, _): return inventory.entries.map(\.name)
        case .directory(_, let entries): return entries
        }
    }

    public var archiveInventory: ArchiveInventory? {
        switch self {
        case .archive(_, let inventory, _): return inventory
        case .directory: return nil
        }
    }

    public func exists(_ path: String) -> Bool {
        entryNames.contains(path)
    }

    /// Bytes of one entry, bounded, or the reason there are none.
    public func bytes(at path: String, limit: Int = 4 << 20) -> Result<Data, ArtifactReadFailure> {
        switch self {
        case .archive(let url, let inventory, let reader):
            guard let entry = inventory.entry(named: path) else {
                return .failure("the artifact holds no entry at '\(path)'")
            }
            return reader.storedEntryBytes(entry, at: url)
        case .directory(let root, _):
            guard let resolved = Self.resolve(path, under: root) else {
                return .failure("'\(path)' resolves outside the artifact root and was not read")
            }
            guard let handle = try? FileHandle(forReadingFrom: resolved) else {
                return .failure("'\(path)' could not be opened")
            }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: limit) else {
                return .failure("'\(path)' could not be read")
            }
            return .success(data)
        }
    }

    public func text(at path: String) -> Result<String, ArtifactReadFailure> {
        bytes(at: path).flatMap { data in
            guard let text = String(data: data, encoding: .utf8) else {
                return .failure("'\(path)' is not valid UTF-8, so it was not read as text")
            }
            return .success(text)
        }
    }

    /// Entry paths directly under `prefix`, with the prefix removed. Used for
    /// `Frameworks/`, `PlugIns/` and `lib/<abi>/`, where the interesting thing
    /// is the immediate child rather than everything beneath it.
    public func children(of prefix: String) -> [String] {
        var seen: Set<String> = []
        for name in entryNames where name.hasPrefix(prefix) && name.count > prefix.count {
            let remainder = name.dropFirst(prefix.count)
            guard let first = remainder.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true).first else {
                continue
            }
            seen.insert(String(first))
        }
        return seen.sorted()
    }

    // MARK: construction

    /// Walks a bundle directory, bounded by file count, and never follows a
    /// symbolic link: a link inside a bundle is content somebody else chose,
    /// and discovery already declines to follow one.
    public static func scanDirectory(
        at root: URL,
        maximumEntries: Int = 50_000
    ) -> Result<ArtifactSource, ArtifactReadFailure> {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .failure("there is no directory at this path")
        }
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return .failure("the directory could not be enumerated")
        }
        var entries: [String] = []
        let prefix = root.standardizedFileURL.path + "/"
        while let item = enumerator.nextObject() as? URL {
            if entries.count >= maximumEntries {
                return .failure("the bundle holds more than \(maximumEntries) entries, over the bound, and was not inspected")
            }
            let values = try? item.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values?.isDirectory == true { continue }
            let path = item.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { continue }
            // A hard link or a mount point could still leave the root; the
            // resolved parent is checked rather than assumed.
            guard item.resolvingSymlinksInPath().standardizedFileURL.path
                .hasPrefix(resolvedRoot.path + "/") else { continue }
            entries.append(String(path.dropFirst(prefix.count)))
        }
        return .success(.directory(root: root, entries: entries.sorted()))
    }

    static func resolve(_ path: String, under root: URL) -> URL? {
        guard !path.hasPrefix("/"), !ArchiveReader.traverses(path) else { return nil }
        let candidate = root.appendingPathComponent(path).standardizedFileURL
        let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
        let rootResolved = root.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.path.hasPrefix(rootResolved.path + "/") else { return nil }
        return candidate
    }
}
