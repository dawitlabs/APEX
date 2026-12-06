import ApexCore
import Foundation

/// Why an archive, or one entry in it, must not be trusted.
///
/// Every one of these is decided from the central directory, before any byte of
/// any entry is read and without extracting anything, so a hostile archive is
/// refused rather than unpacked and then regretted.
public enum ArchiveDefect: String, Codable, Sendable, CaseIterable {
    /// An entry name escapes the archive root: `../` in any position.
    case pathTraversal = "path_traversal"
    /// An entry name is absolute, so extraction would write outside any
    /// destination.
    case absolutePath = "absolute_path"
    /// A Windows drive letter or a UNC path, which is absolute on the platform
    /// that cares and is never a legitimate bundle entry.
    case windowsAbsolutePath = "windows_absolute_path"
    /// Two entries share a name. Which one an extractor keeps is
    /// implementation-defined, so neither can be reported as the content.
    case duplicateEntry = "duplicate_entry"
    /// The entry is a symbolic link. A link in an archive is a redirection
    /// somebody else chose, and its target is not bounded by the archive.
    case symlink
    /// More entries than the bound allows.
    case entryCountExceeded = "entry_count_exceeded"
    /// The declared uncompressed total is over the bound.
    case uncompressedSizeExceeded = "uncompressed_size_exceeded"
    /// One entry's declared expansion ratio is over the bound: the shape of a
    /// decompression bomb.
    case compressionRatioExceeded = "compression_ratio_exceeded"
    /// An entry is itself an archive. Nested archives are inventoried and never
    /// descended into.
    case nestedArchive = "nested_archive"
    /// An entry name holds a NUL, a control character or a bidirectional
    /// override, so what a reader sees is not what an extractor would write.
    case unsafeEntryName = "unsafe_entry_name"
    /// The central directory does not parse: a truncated file, a bad
    /// signature, a length that runs past the end.
    case malformedMetadata = "malformed_metadata"
    /// The archive is over the bound APEX will read metadata from.
    case archiveTooLarge = "archive_too_large"
    /// The central directory claims a count or an offset the file cannot hold.
    case inconsistentMetadata = "inconsistent_metadata"

    /// True where the defect makes the archive unsafe to extract at all, as
    /// distinct from a property worth reporting. APEX extracts nothing either
    /// way; this is what a consumer of the report needs in order to decide.
    public var refusesExtraction: Bool {
        switch self {
        case .pathTraversal, .absolutePath, .windowsAbsolutePath, .symlink,
             .duplicateEntry, .entryCountExceeded, .uncompressedSizeExceeded,
             .compressionRatioExceeded, .unsafeEntryName, .malformedMetadata,
             .archiveTooLarge, .inconsistentMetadata:
            return true
        case .nestedArchive:
            return false
        }
    }
}

public struct ArchiveFinding: Codable, Sendable, Equatable {
    public var defect: ArchiveDefect
    /// The entry, as the archive spells it, where the finding is about one.
    public var entry: String?
    public var detail: String

    public init(defect: ArchiveDefect, entry: String? = nil, detail: String) {
        self.defect = defect
        self.entry = entry
        self.detail = detail
    }
}

/// One central directory record.
public struct ArchiveEntry: Codable, Sendable, Equatable {
    public var name: String
    /// 0 is stored, 8 is deflate. Any other value is recorded and not decoded.
    public var compressionMethod: UInt16
    public var compressedSize: Int
    public var uncompressedSize: Int
    public var crc32: UInt32
    /// The Unix mode, where the archive was made on a Unix host. Nil otherwise,
    /// which is why the symlink test can only ever be "this archive says so".
    public var unixMode: UInt16?
    public var localHeaderOffset: Int
    public var isDirectory: Bool

    public init(
        name: String,
        compressionMethod: UInt16,
        compressedSize: Int,
        uncompressedSize: Int,
        crc32: UInt32,
        unixMode: UInt16? = nil,
        localHeaderOffset: Int,
        isDirectory: Bool
    ) {
        self.name = name
        self.compressionMethod = compressionMethod
        self.compressedSize = compressedSize
        self.uncompressedSize = uncompressedSize
        self.crc32 = crc32
        self.unixMode = unixMode
        self.localHeaderOffset = localHeaderOffset
        self.isDirectory = isDirectory
    }

    public var isStored: Bool { compressionMethod == 0 }
    public var isDeflated: Bool { compressionMethod == 8 }

    /// `S_IFLNK`. Only meaningful where ``unixMode`` is set.
    public var isSymlink: Bool { (unixMode ?? 0) & 0xF000 == 0xA000 }

    /// Declared expansion. Nil for an empty or stored entry, where there is no
    /// ratio to speak of.
    public var declaredRatio: Double? {
        guard compressedSize > 0, uncompressedSize > compressedSize else { return nil }
        return Double(uncompressedSize) / Double(compressedSize)
    }
}

public struct ArchiveLimits: Sendable {
    /// Metadata is read from a file up to this size. An IPA is tens or
    /// hundreds of megabytes; two gigabytes is a bound, not a target.
    public var maximumArchiveBytes: Int
    /// The central directory itself. A real one is kilobytes.
    public var maximumCentralDirectoryBytes: Int
    public var maximumEntryCount: Int
    /// The sum of the declared uncompressed sizes.
    public var maximumUncompressedBytes: Int
    /// One entry's declared expansion. A 1000:1 text file is plausible; the
    /// classic bomb is 10^6:1 and above.
    public var maximumCompressionRatio: Double
    /// Bytes APEX will read out of a single stored entry.
    public var maximumEntryReadBytes: Int

    public init(
        maximumArchiveBytes: Int = 2 << 30,
        maximumCentralDirectoryBytes: Int = 16 << 20,
        maximumEntryCount: Int = 100_000,
        maximumUncompressedBytes: Int = 8 << 30,
        maximumCompressionRatio: Double = 2000,
        maximumEntryReadBytes: Int = 4 << 20
    ) {
        self.maximumArchiveBytes = maximumArchiveBytes
        self.maximumCentralDirectoryBytes = maximumCentralDirectoryBytes
        self.maximumEntryCount = maximumEntryCount
        self.maximumUncompressedBytes = maximumUncompressedBytes
        self.maximumCompressionRatio = maximumCompressionRatio
        self.maximumEntryReadBytes = maximumEntryReadBytes
    }
}

/// What APEX read out of an archive's central directory.
public struct ArchiveInventory: Codable, Sendable, Equatable {
    public var path: String
    public var byteCount: Int
    public var entries: [ArchiveEntry]
    public var findings: [ArchiveFinding]
    /// Set where the central directory could not be read at all, in which case
    /// ``entries`` is empty and that is not evidence of an empty archive.
    public var unreadable: Bool
    public var limitations: [String]

    public init(
        path: String,
        byteCount: Int,
        entries: [ArchiveEntry] = [],
        findings: [ArchiveFinding] = [],
        unreadable: Bool = false,
        limitations: [String] = []
    ) {
        self.path = path
        self.byteCount = byteCount
        self.entries = entries
        self.findings = findings
        self.unreadable = unreadable
        self.limitations = limitations
    }

    /// True where any finding makes extraction unsafe. APEX never extracts, so
    /// this is advice to whoever would.
    public var refusesExtraction: Bool {
        findings.contains { $0.defect.refusesExtraction }
    }

    public func entry(named name: String) -> ArchiveEntry? {
        entries.first { $0.name == name }
    }

    public func entries(withPrefix prefix: String) -> [ArchiveEntry] {
        entries.filter { $0.name.hasPrefix(prefix) }
    }

    public var declaredUncompressedBytes: Int {
        entries.reduce(0) { $0 + $1.uncompressedSize }
    }
}

/// Reads a ZIP central directory, and nothing else.
///
/// ## What this is, and what it deliberately is not
///
/// This is **not a ZIP library**. It decodes the end-of-central-directory
/// record, the ZIP64 variants of it, and the central directory file headers;
/// it reads the bytes of an entry only where that entry is *stored*
/// uncompressed. There is no DEFLATE implementation here and there will not
/// be one: a hand-written inflate is the kind of code that produces confident
/// wrong answers and new memory-safety defects, and APEX has no vendor test
/// suite to validate one against. A deflated entry's contents are reported as
/// not read, with the reason, rather than guessed at
/// ([ADR 0021](Documentation/decisions/0021-certification-module-architecture.md)).
///
/// ## Why metadata alone is enough to refuse a hostile archive
///
/// Every property §14 of the certification brief asks about — a traversing
/// name, an absolute name, a duplicate name, a symbolic link, an excessive
/// entry count, an excessive decoded size, an implausible compression ratio, a
/// nested archive, malformed metadata — is declared in the central directory.
/// Deciding from it means an archive is refused **before** anything is
/// extracted, which is the only order in which the decision is worth
/// anything. Nothing read out of an archive is ever executed, and nothing is
/// written anywhere.
///
/// ## What the archive's own claims can and cannot establish
///
/// The sizes, the CRC and the Unix mode in a central directory are what the
/// *writer* put there. A declared uncompressed size can be a lie, so a
/// ratio-based refusal catches the ordinary bomb and not one that lies about
/// its own expansion; the actual expansion is unknown because nothing is
/// inflated. The symlink test reads the external attributes, which are present
/// only when the archive was made on a Unix host: an archive claiming a
/// non-Unix host carries no mode, and the limitation is recorded rather than
/// read as "no symlinks".
public struct ArchiveReader: Sendable {
    public static let endOfCentralDirectorySignature: UInt32 = 0x0605_4B50
    public static let zip64LocatorSignature: UInt32 = 0x0706_4B50
    public static let zip64EndSignature: UInt32 = 0x0606_4B50
    public static let centralFileHeaderSignature: UInt32 = 0x0201_4B50
    public static let localFileHeaderSignature: UInt32 = 0x0403_4B50

    /// Extensions APEX reports as a nested archive. Not descended into.
    public static let nestedArchiveExtensions: Set<String> = [
        "zip", "ipa", "apk", "aab", "jar", "aar", "war", "xcarchive",
        "gz", "tgz", "bz2", "xz", "7z", "rar", "tar",
    ]

    public static let noInflateLimitation =
        "APEX implements no DEFLATE decoder. A stored entry's bytes are read directly; a compressed entry's contents are reported as not read, naming the method, rather than decoded by hand."

    public static let declaredSizeLimitation =
        "Every size, CRC and permission bit here is what the archive's writer declared. A ratio-based refusal catches an archive that admits its expansion and not one that understates it, because nothing was inflated to check."

    public static let noExtractionLimitation =
        "Nothing was extracted and nothing was executed. APEX reads the central directory and, for stored entries only, bytes at a bounded offset; it writes no file and creates no temporary directory."

    public let limits: ArchiveLimits

    public init(limits: ArchiveLimits = ArchiveLimits()) {
        self.limits = limits
    }

    // MARK: reading

    public func inventory(at url: URL, displayPath: String? = nil) -> ArchiveInventory {
        let path = displayPath ?? url.lastPathComponent
        let limitations = [Self.noExtractionLimitation, Self.noInflateLimitation, Self.declaredSizeLimitation]

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return ArchiveInventory(
                path: path, byteCount: 0,
                findings: [ArchiveFinding(
                    defect: .malformedMetadata,
                    detail: "there is no file at this path, so no archive metadata was read"
                )],
                unreadable: true, limitations: limitations
            )
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let byteCount = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        if byteCount > limits.maximumArchiveBytes {
            return ArchiveInventory(
                path: path, byteCount: byteCount,
                findings: [ArchiveFinding(
                    defect: .archiveTooLarge,
                    detail: "the archive is \(byteCount) bytes, over the \(limits.maximumArchiveBytes)-byte metadata bound, and was not read"
                )],
                unreadable: true, limitations: limitations
            )
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return ArchiveInventory(
                path: path, byteCount: byteCount,
                findings: [ArchiveFinding(defect: .malformedMetadata, detail: "the archive could not be opened for reading")],
                unreadable: true, limitations: limitations
            )
        }
        defer { try? handle.close() }

        do {
            let directory = try readCentralDirectory(handle: handle, fileSize: byteCount)
            var inventory = ArchiveInventory(
                path: path, byteCount: byteCount,
                entries: directory, findings: [], unreadable: false, limitations: limitations
            )
            inventory.findings = validate(entries: directory, archiveByteCount: byteCount)
            return inventory
        } catch let defect as ArchiveFinding {
            return ArchiveInventory(
                path: path, byteCount: byteCount, findings: [defect],
                unreadable: true, limitations: limitations
            )
        } catch {
            return ArchiveInventory(
                path: path, byteCount: byteCount,
                findings: [ArchiveFinding(defect: .malformedMetadata, detail: String(describing: error))],
                unreadable: true, limitations: limitations
            )
        }
    }

    /// Bytes of one entry, for a **stored** entry only.
    ///
    /// Returns nil, with a reason, for a compressed entry, an entry over the
    /// read bound, or an archive whose metadata was refused. The local header
    /// is re-read and its name checked against the central directory's, because
    /// the two disagreeing is itself a reason not to trust either.
    public func storedEntryBytes(
        _ entry: ArchiveEntry,
        at url: URL
    ) -> Result<Data, ArtifactReadFailure> {
        guard entry.isStored else {
            return .failure("entry is compressed (method \(entry.compressionMethod)) and APEX implements no decoder for it, so its contents were not read")
        }
        guard entry.uncompressedSize <= limits.maximumEntryReadBytes else {
            return .failure("entry is \(entry.uncompressedSize) bytes, over the \(limits.maximumEntryReadBytes)-byte entry read bound")
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return .failure("the archive could not be reopened")
        }
        defer { try? handle.close() }
        guard let header = read(handle: handle, at: entry.localHeaderOffset, count: 30), header.count == 30 else {
            return .failure("the local header is not at the offset the central directory gives")
        }
        guard readUInt32(header, 0) == Self.localFileHeaderSignature else {
            return .failure("no local file header signature at the offset the central directory gives")
        }
        let nameLength = Int(readUInt16(header, 26))
        let extraLength = Int(readUInt16(header, 28))
        guard let nameBytes = read(handle: handle, at: entry.localHeaderOffset + 30, count: nameLength),
              nameBytes.count == nameLength,
              String(decoding: nameBytes, as: UTF8.self) == entry.name else {
            return .failure("the local header names a different entry than the central directory, so neither was trusted")
        }
        let dataOffset = entry.localHeaderOffset + 30 + nameLength + extraLength
        guard let data = read(handle: handle, at: dataOffset, count: entry.uncompressedSize),
              data.count == entry.uncompressedSize else {
            return .failure("the entry's declared size runs past the end of the archive")
        }
        return .success(data)
    }

    /// Text of a stored entry, for the property lists and manifests this
    /// module reads. A non-UTF-8 entry is a failure, not mojibake.
    public func storedEntryText(_ entry: ArchiveEntry, at url: URL) -> Result<String, ArtifactReadFailure> {
        storedEntryBytes(entry, at: url).flatMap { data in
            guard let text = String(data: data, encoding: .utf8) else {
                return .failure("entry is not valid UTF-8, so it was not read as text")
            }
            return .success(text)
        }
    }

    // MARK: validation

    func validate(entries: [ArchiveEntry], archiveByteCount: Int) -> [ArchiveFinding] {
        var findings: [ArchiveFinding] = []

        if entries.count > limits.maximumEntryCount {
            findings.append(ArchiveFinding(
                defect: .entryCountExceeded,
                detail: "the archive declares \(entries.count) entries, over the bound of \(limits.maximumEntryCount)"
            ))
        }

        var seen: Set<String> = []
        var reportedDuplicates: Set<String> = []
        var totalUncompressed = 0

        for entry in entries {
            let name = entry.name
            totalUncompressed += entry.uncompressedSize

            if !seen.insert(name).inserted, reportedDuplicates.insert(name).inserted {
                findings.append(ArchiveFinding(
                    defect: .duplicateEntry, entry: name,
                    detail: "two entries share this name, so which one an extractor would keep is not defined and neither can be reported as the content"
                ))
            }
            if name.hasPrefix("/") {
                findings.append(ArchiveFinding(
                    defect: .absolutePath, entry: name,
                    detail: "the entry name is absolute, so extracting it would write outside any destination"
                ))
            }
            if Self.looksWindowsAbsolute(name) {
                findings.append(ArchiveFinding(
                    defect: .windowsAbsolutePath, entry: name,
                    detail: "the entry name is a drive-letter or UNC path, which is absolute and is never a legitimate bundle entry"
                ))
            }
            if Self.traverses(name) {
                findings.append(ArchiveFinding(
                    defect: .pathTraversal, entry: name,
                    detail: "the entry name escapes the archive root, so extracting it would write outside the destination"
                ))
            }
            if let unsafe = Self.unsafeNameReason(name) {
                findings.append(ArchiveFinding(defect: .unsafeEntryName, entry: name, detail: unsafe))
            }
            if entry.isSymlink {
                findings.append(ArchiveFinding(
                    defect: .symlink, entry: name,
                    detail: "the entry is a symbolic link, whose target is chosen by whoever wrote the archive and is not bounded by it"
                ))
            }
            if let ratio = entry.declaredRatio, ratio > limits.maximumCompressionRatio {
                findings.append(ArchiveFinding(
                    defect: .compressionRatioExceeded, entry: name,
                    detail: "the entry declares \(entry.compressedSize) compressed bytes expanding to \(entry.uncompressedSize), a ratio of \(Int(ratio)):1, over the bound of \(Int(limits.maximumCompressionRatio)):1"
                ))
            }
            if entry.localHeaderOffset < 0 || entry.localHeaderOffset >= archiveByteCount {
                findings.append(ArchiveFinding(
                    defect: .inconsistentMetadata, entry: name,
                    detail: "the entry's local header offset \(entry.localHeaderOffset) is outside the \(archiveByteCount)-byte archive"
                ))
            }
            if !entry.isDirectory, Self.nestedArchiveExtensions.contains((name as NSString).pathExtension.lowercased()) {
                findings.append(ArchiveFinding(
                    defect: .nestedArchive, entry: name,
                    detail: "the entry is itself an archive. It is inventoried and never descended into, so nothing inside it was read"
                ))
            }
        }

        if totalUncompressed > limits.maximumUncompressedBytes {
            findings.append(ArchiveFinding(
                defect: .uncompressedSizeExceeded,
                detail: "the entries declare \(totalUncompressed) uncompressed bytes in total, over the bound of \(limits.maximumUncompressedBytes)"
            ))
        }
        return findings
    }

    /// `..` as a whole path component, in either separator, after collapsing
    /// backslashes. A name such as `a..b` is not traversal and a name such as
    /// `a/../../b` is, whatever it normalizes to.
    public static func traverses(_ name: String) -> Bool {
        name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains("..")
    }

    public static func looksWindowsAbsolute(_ name: String) -> Bool {
        if name.hasPrefix("\\\\") { return true }
        let scalars = Array(name.unicodeScalars)
        guard scalars.count >= 3, scalars[1] == ":" else { return false }
        let drive = Character(scalars[0])
        guard drive.isLetter, drive.isASCII else { return false }
        return scalars[2] == "/" || scalars[2] == "\\"
    }

    /// A name holding a NUL, a C0 or C1 control character, a DEL or a
    /// bidirectional override. Any of them makes the name a reader sees
    /// different from the name an extractor would write, which is the point of
    /// putting one there.
    public static func unsafeNameReason(_ name: String) -> String? {
        for scalar in name.unicodeScalars {
            switch scalar.value {
            case 0x00:
                return "the entry name holds a NUL byte, which truncates the name for anything using a C string"
            case 0x01...0x1F, 0x7F, 0x80...0x9F:
                return "the entry name holds a control character (U+\(String(format: "%04X", scalar.value))), so the name shown and the name written are not the same"
            case 0x202A...0x202E, 0x2066...0x2069, 0x200E, 0x200F:
                return "the entry name holds a bidirectional override (U+\(String(format: "%04X", scalar.value))), which reverses how the name reads while staying invisible"
            default:
                continue
            }
        }
        return nil
    }

    // MARK: ZIP structures

    private func read(handle: FileHandle, at offset: Int, count: Int) -> Data? {
        guard offset >= 0, count >= 0 else { return nil }
        guard count > 0 else { return Data() }
        do {
            try handle.seek(toOffset: UInt64(offset))
            return try handle.read(upToCount: count)
        } catch {
            return nil
        }
    }

    private func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        guard base + 1 < data.endIndex else { return 0 }
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    private func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        guard base + 3 < data.endIndex else { return 0 }
        return UInt32(data[base]) | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16) | (UInt32(data[base + 3]) << 24)
    }

    private func readUInt64(_ data: Data, _ offset: Int) -> UInt64 {
        UInt64(readUInt32(data, offset)) | (UInt64(readUInt32(data, offset + 4)) << 32)
    }

    private func readCentralDirectory(handle: FileHandle, fileSize: Int) throws -> [ArchiveEntry] {
        // The EOCD is at the end, after a comment of up to 65535 bytes.
        let tailLength = min(fileSize, 65_535 + 22)
        guard tailLength >= 22, let tail = read(handle: handle, at: fileSize - tailLength, count: tailLength) else {
            throw ArchiveFinding(
                defect: .malformedMetadata,
                detail: "the file is \(fileSize) bytes, too short to hold a ZIP end-of-central-directory record"
            )
        }
        guard let eocdInTail = lastIndex(of: Self.endOfCentralDirectorySignature, in: tail, minimumRemaining: 22) else {
            throw ArchiveFinding(
                defect: .malformedMetadata,
                detail: "no ZIP end-of-central-directory signature in the last \(tailLength) bytes, so this is not a ZIP archive APEX can read"
            )
        }
        let eocd = tail.subdata(in: (tail.startIndex + eocdInTail)..<tail.endIndex)
        var entryCount = Int(readUInt16(eocd, 10))
        var directorySize = Int(readUInt32(eocd, 12))
        var directoryOffset = Int(readUInt32(eocd, 16))

        // ZIP64: the 32-bit fields saturate and the real values are in the
        // ZIP64 end record, found through the locator that precedes the EOCD.
        let saturated = entryCount == 0xFFFF || directorySize == 0xFFFF_FFFF || directoryOffset == 0xFFFF_FFFF
        if saturated {
            let locatorOffset = fileSize - tailLength + eocdInTail - 20
            guard let locator = read(handle: handle, at: locatorOffset, count: 20),
                  locator.count == 20,
                  readUInt32(locator, 0) == Self.zip64LocatorSignature else {
                throw ArchiveFinding(
                    defect: .malformedMetadata,
                    detail: "the end-of-central-directory record saturates its 32-bit fields but no ZIP64 locator precedes it"
                )
            }
            let zip64Offset = Int(readUInt64(locator, 8))
            guard let zip64 = read(handle: handle, at: zip64Offset, count: 56), zip64.count == 56,
                  readUInt32(zip64, 0) == Self.zip64EndSignature else {
                throw ArchiveFinding(
                    defect: .malformedMetadata,
                    detail: "the ZIP64 locator points at offset \(zip64Offset), where there is no ZIP64 end-of-central-directory record"
                )
            }
            entryCount = Int(readUInt64(zip64, 32))
            directorySize = Int(readUInt64(zip64, 40))
            directoryOffset = Int(readUInt64(zip64, 48))
        }

        guard entryCount >= 0, directorySize >= 0, directoryOffset >= 0,
              directoryOffset + directorySize <= fileSize else {
            throw ArchiveFinding(
                defect: .inconsistentMetadata,
                detail: "the central directory is declared at offset \(directoryOffset) for \(directorySize) bytes, which does not fit in a \(fileSize)-byte file"
            )
        }
        guard directorySize <= limits.maximumCentralDirectoryBytes else {
            throw ArchiveFinding(
                defect: .archiveTooLarge,
                detail: "the central directory is \(directorySize) bytes, over the \(limits.maximumCentralDirectoryBytes)-byte bound, and was not read"
            )
        }
        guard entryCount <= limits.maximumEntryCount else {
            throw ArchiveFinding(
                defect: .entryCountExceeded,
                detail: "the central directory declares \(entryCount) entries, over the bound of \(limits.maximumEntryCount), and was not read"
            )
        }
        guard let directory = read(handle: handle, at: directoryOffset, count: directorySize),
              directory.count == directorySize else {
            throw ArchiveFinding(
                defect: .malformedMetadata,
                detail: "the central directory could not be read in full at the declared offset"
            )
        }

        var entries: [ArchiveEntry] = []
        entries.reserveCapacity(min(entryCount, 4096))
        var cursor = 0
        while cursor + 46 <= directory.count {
            let header = directory.subdata(in: (directory.startIndex + cursor)..<directory.endIndex)
            guard readUInt32(header, 0) == Self.centralFileHeaderSignature else { break }
            let nameLength = Int(readUInt16(header, 28))
            let extraLength = Int(readUInt16(header, 30))
            let commentLength = Int(readUInt16(header, 32))
            let recordLength = 46 + nameLength + extraLength + commentLength
            guard cursor + recordLength <= directory.count else {
                throw ArchiveFinding(
                    defect: .malformedMetadata,
                    detail: "a central directory record at offset \(cursor) declares \(recordLength) bytes, which runs past the end of the directory"
                )
            }
            let nameData = header.subdata(in: (header.startIndex + 46)..<(header.startIndex + 46 + nameLength))
            let name = String(decoding: nameData, as: UTF8.self)
            let versionMadeBy = readUInt16(header, 4)
            // The high byte of version-made-by is the host system; 3 is Unix,
            // and only then do the external attributes carry a mode.
            let unixMode: UInt16? = (versionMadeBy >> 8) == 3
                ? UInt16(truncatingIfNeeded: readUInt32(header, 38) >> 16)
                : nil

            var compressed = Int(readUInt32(header, 20))
            var uncompressed = Int(readUInt32(header, 24))
            var localOffset = Int(readUInt32(header, 42))
            if compressed == 0xFFFF_FFFF || uncompressed == 0xFFFF_FFFF || localOffset == 0xFFFF_FFFF {
                let extra = header.subdata(
                    in: (header.startIndex + 46 + nameLength)..<(header.startIndex + 46 + nameLength + extraLength)
                )
                let zip64 = zip64Extra(extra)
                if uncompressed == 0xFFFF_FFFF, let value = zip64.uncompressed { uncompressed = value }
                if compressed == 0xFFFF_FFFF, let value = zip64.compressed { compressed = value }
                if localOffset == 0xFFFF_FFFF, let value = zip64.localOffset { localOffset = value }
            }

            entries.append(ArchiveEntry(
                name: name,
                compressionMethod: readUInt16(header, 10),
                compressedSize: compressed,
                uncompressedSize: uncompressed,
                crc32: readUInt32(header, 16),
                unixMode: unixMode,
                localHeaderOffset: localOffset,
                isDirectory: name.hasSuffix("/")
            ))
            cursor += recordLength
        }
        return entries
    }

    /// The ZIP64 extended information extra field, header id 0x0001. Its
    /// values appear in a fixed order and only for the fields that saturated,
    /// so they are taken in order and only as far as the field is long.
    private func zip64Extra(_ extra: Data) -> (uncompressed: Int?, compressed: Int?, localOffset: Int?) {
        var cursor = 0
        while cursor + 4 <= extra.count {
            let block = extra.subdata(in: (extra.startIndex + cursor)..<extra.endIndex)
            let id = readUInt16(block, 0)
            let size = Int(readUInt16(block, 2))
            guard cursor + 4 + size <= extra.count else { return (nil, nil, nil) }
            if id == 0x0001 {
                var uncompressed: Int?
                var compressed: Int?
                var localOffset: Int?
                if size >= 8 { uncompressed = Int(readUInt64(block, 4)) }
                if size >= 16 { compressed = Int(readUInt64(block, 12)) }
                if size >= 24 { localOffset = Int(readUInt64(block, 20)) }
                return (uncompressed, compressed, localOffset)
            }
            cursor += 4 + size
        }
        return (nil, nil, nil)
    }

    private func lastIndex(of signature: UInt32, in data: Data, minimumRemaining: Int) -> Int? {
        guard data.count >= minimumRemaining else { return nil }
        let bytes: [UInt8] = [
            UInt8(signature & 0xFF),
            UInt8((signature >> 8) & 0xFF),
            UInt8((signature >> 16) & 0xFF),
            UInt8((signature >> 24) & 0xFF),
        ]
        var index = data.count - minimumRemaining
        while index >= 0 {
            let base = data.startIndex + index
            if data[base] == bytes[0], data[base + 1] == bytes[1],
               data[base + 2] == bytes[2], data[base + 3] == bytes[3] {
                return index
            }
            index -= 1
        }
        return nil
    }
}

extension ArchiveFinding: Error {}
