import Foundation

/// Builds ZIP archives byte by byte, including ones no archiver would produce.
///
/// Test-only, and deliberately not part of any shipped target. The alternative
/// was committing a corpus of crafted `.zip` blobs, which is worse in three
/// ways: a reader cannot see what makes each one hostile, `zipfile` and `zip`
/// refuse to emit several of these shapes at all (a central directory name
/// that disagrees with its local header, an uncompressed size of 8 GiB behind
/// 40 bytes of data), and a binary fixture is a binary fixture.
///
/// Every entry is stored (method 0), because the point is the metadata.
struct HostileArchiveBuilder {
    struct Entry {
        var name: String
        var contents: Data
        /// Overrides the uncompressed size in the central directory, so an
        /// archive can declare an expansion it does not hold.
        var declaredUncompressedSize: Int?
        /// Overrides the compressed size, for a declared ratio.
        var declaredCompressedSize: Int?
        /// The Unix mode in the external attributes. `S_IFLNK` marks a symlink.
        var unixMode: UInt16?
        /// A different name in the local file header, which is the
        /// inconsistency a consumer trusting one of the two walks into.
        var localHeaderName: String?

        init(
            name: String,
            contents: Data = Data("hostile".utf8),
            declaredUncompressedSize: Int? = nil,
            declaredCompressedSize: Int? = nil,
            unixMode: UInt16? = nil,
            localHeaderName: String? = nil
        ) {
            self.name = name
            self.contents = contents
            self.declaredUncompressedSize = declaredUncompressedSize
            self.declaredCompressedSize = declaredCompressedSize
            self.unixMode = unixMode
            self.localHeaderName = localHeaderName
        }
    }

    var entries: [Entry] = []
    /// Truncates the finished archive by this many bytes, destroying the EOCD.
    var truncateTrailingBytes = 0
    /// Appends bytes after the EOCD, as an APK signing block would sit before
    /// the central directory in a real signed APK.
    var trailingData: Data?

    static func littleEndian(_ value: UInt16) -> Data {
        Data([UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)])
    }

    static func littleEndian(_ value: UInt32) -> Data {
        Data([
            UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF),
        ])
    }

    func data() -> Data {
        var archive = Data()
        var directory = Data()

        for entry in entries {
            let localName = Array((entry.localHeaderName ?? entry.name).utf8)
            let centralName = Array(entry.name.utf8)
            let offset = archive.count
            let crc = Self.crc32(entry.contents)
            let compressed = UInt32(entry.declaredCompressedSize ?? entry.contents.count)
            let uncompressed = UInt32(entry.declaredUncompressedSize ?? entry.contents.count)

            // Local file header.
            archive.append(Self.littleEndian(UInt32(0x0403_4B50)))
            archive.append(Self.littleEndian(UInt16(20)))       // version needed
            archive.append(Self.littleEndian(UInt16(0)))        // flags
            archive.append(Self.littleEndian(UInt16(0)))        // stored
            archive.append(Self.littleEndian(UInt16(0)))        // time
            archive.append(Self.littleEndian(UInt16(0)))        // date
            archive.append(Self.littleEndian(crc))
            archive.append(Self.littleEndian(compressed))
            archive.append(Self.littleEndian(uncompressed))
            archive.append(Self.littleEndian(UInt16(localName.count)))
            archive.append(Self.littleEndian(UInt16(0)))        // extra length
            archive.append(contentsOf: localName)
            archive.append(entry.contents)

            // Central directory record. Version-made-by's high byte is 3
            // (Unix) whenever a mode is given, because that is the only case
            // in which the external attributes carry one.
            let versionMadeBy: UInt16 = entry.unixMode == nil ? 20 : (3 << 8) | 20
            directory.append(Self.littleEndian(UInt32(0x0201_4B50)))
            directory.append(Self.littleEndian(versionMadeBy))
            directory.append(Self.littleEndian(UInt16(20)))
            directory.append(Self.littleEndian(UInt16(0)))
            directory.append(Self.littleEndian(UInt16(0)))
            directory.append(Self.littleEndian(UInt16(0)))
            directory.append(Self.littleEndian(UInt16(0)))
            directory.append(Self.littleEndian(crc))
            directory.append(Self.littleEndian(compressed))
            directory.append(Self.littleEndian(uncompressed))
            directory.append(Self.littleEndian(UInt16(centralName.count)))
            directory.append(Self.littleEndian(UInt16(0)))      // extra
            directory.append(Self.littleEndian(UInt16(0)))      // comment
            directory.append(Self.littleEndian(UInt16(0)))      // disk
            directory.append(Self.littleEndian(UInt16(0)))      // internal attrs
            directory.append(Self.littleEndian(UInt32(UInt32(entry.unixMode ?? 0o100644) << 16)))
            directory.append(Self.littleEndian(UInt32(offset)))
            directory.append(contentsOf: centralName)
        }

        let directoryOffset = archive.count
        archive.append(directory)
        archive.append(Self.littleEndian(UInt32(0x0605_4B50)))
        archive.append(Self.littleEndian(UInt16(0)))
        archive.append(Self.littleEndian(UInt16(0)))
        archive.append(Self.littleEndian(UInt16(entries.count)))
        archive.append(Self.littleEndian(UInt16(entries.count)))
        archive.append(Self.littleEndian(UInt32(directory.count)))
        archive.append(Self.littleEndian(UInt32(directoryOffset)))
        archive.append(Self.littleEndian(UInt16(0)))            // comment length
        if let trailingData { archive.append(trailingData) }
        if truncateTrailingBytes > 0 {
            archive = archive.prefix(max(0, archive.count - truncateTrailingBytes))
        }
        return archive
    }

    /// Writes the archive and returns its URL. The caller owns the directory.
    @discardableResult
    func write(to url: URL) throws -> URL {
        try data().write(to: url, options: .atomic)
        return url
    }

    static func crc32(_ data: Data) -> UInt32 {
        var table: [UInt32] = []
        table.reserveCapacity(256)
        for index in 0..<256 {
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) == 1 ? (value >> 1) ^ 0xEDB8_8320 : value >> 1
            }
            table.append(value)
        }
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

/// A directory that deletes itself when the test that made it ends, so no
/// test leaves bytes behind. A class, so it can be returned in a tuple and
/// still clean up when the last reference goes.
final class ScratchDirectory {
    let url: URL

    init(name: String = UUID().uuidString) throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("apex-certification-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
