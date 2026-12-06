import ApexCertification
import ApexCore
import Foundation
import Testing

/// The archive reader against archives built to be hostile.
///
/// One structural fact makes most of this cheap to be sure of: APEX never
/// extracts. There is no `unzip`, no write to a path taken from an entry name,
/// no symbolic link followed. So a traversing name cannot escape anywhere,
/// and these tests are about the thing that remains possible — a consumer
/// reading the inventory and believing it, or APEX itself reading an entry's
/// bytes under a name that lies about what they are.
@Suite("Archive security")
struct ArchiveSecurityTests {
    private let reader = ArchiveReader()

    private func inventory(
        _ builder: HostileArchiveBuilder,
        limits: ArchiveLimits = ArchiveLimits(),
        file: String = #function
    ) throws -> (inventory: ArchiveInventory, url: URL, scratch: ScratchDirectory) {
        let scratch = try ScratchDirectory()
        let url = scratch.url.appendingPathComponent("hostile.zip")
        try builder.write(to: url)
        let inventory = ArchiveReader(limits: limits).inventory(at: url, displayPath: "hostile.zip")
        return (inventory, url, scratch)
    }

    @Test("A traversing entry name is a defect that refuses extraction, and the archive is still inventoried")
    func traversal() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [
            .init(name: "Payload/App.app/Info.plist"),
            .init(name: "../../../../etc/passwd"),
        ]
        let result = try inventory(builder)
        #expect(result.inventory.entries.count == 2)
        #expect(result.inventory.refusesExtraction)
        let traversal = result.inventory.findings.filter { $0.defect == .pathTraversal }
        #expect(traversal.count == 1)
        #expect(traversal.first?.entry == "../../../../etc/passwd")
        // The inventory is the product: refusing to extract does not mean
        // refusing to describe.
        #expect(result.inventory.entry(named: "Payload/App.app/Info.plist") != nil)
    }

    @Test("A traversal hidden mid-path is caught, and a name merely containing two dots is not")
    func traversalMidPath() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [
            .init(name: "Payload/App.app/../../../evil"),
            .init(name: "Payload/App.app/file..name.txt"),
            .init(name: "Payload/App.app/..hidden"),
        ]
        let result = try inventory(builder)
        let traversing = result.inventory.findings.filter { $0.defect == .pathTraversal }.map(\.entry)
        #expect(traversing == ["Payload/App.app/../../../evil"])
    }

    @Test("An absolute name, a Windows absolute name and a UNC name are each refused")
    func absoluteNames() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [
            .init(name: "/etc/cron.d/backdoor"),
            .init(name: "C:\\Windows\\System32\\evil.dll"),
            .init(name: "\\\\server\\share\\evil"),
        ]
        let result = try inventory(builder)
        #expect(result.inventory.refusesExtraction)
        let defects = Set(result.inventory.findings.map(\.defect))
        #expect(defects.contains(.absolutePath))
        #expect(defects.contains(.windowsAbsolutePath))
    }

    @Test("A symbolic link entry is reported from its Unix mode and refuses extraction")
    func symlink() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [
            .init(
                name: "Payload/App.app/Frameworks/libevil.dylib",
                contents: Data("/etc/shadow".utf8),
                // S_IFLNK | 0777. A ZIP symlink's "contents" are its target,
                // which is why the target here is a path and not code.
                unixMode: 0xA1FF
            ),
        ]
        let result = try inventory(builder)
        #expect(result.inventory.entries.first?.isSymlink == true)
        #expect(result.inventory.findings.contains { $0.defect == .symlink })
        #expect(result.inventory.refusesExtraction)
    }

    @Test("A mode on an archive that does not declare a Unix host is not read as a symlink")
    func modeWithoutUnixHost() throws {
        var builder = HostileArchiveBuilder()
        // No unixMode, so version-made-by stays 20 and the external
        // attributes are not a mode. Reading them anyway is how a reader
        // invents a symlink out of a DOS attribute word.
        builder.entries = [.init(name: "Payload/App.app/Info.plist")]
        let result = try inventory(builder)
        #expect(result.inventory.entries.first?.unixMode == nil)
        #expect(result.inventory.entries.first?.isSymlink == false)
        #expect(!result.inventory.refusesExtraction)
    }

    @Test("Two entries with the same name are a defect: which one a consumer gets is undefined")
    func duplicates() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [
            .init(name: "Payload/App.app/Info.plist", contents: Data("first".utf8)),
            .init(name: "Payload/App.app/Info.plist", contents: Data("second".utf8)),
        ]
        let result = try inventory(builder)
        #expect(result.inventory.findings.contains { $0.defect == .duplicateEntry })
        #expect(result.inventory.refusesExtraction)
    }

    @Test("A declared expansion over the bound is reported without reading a byte of it")
    func declaredExpansion() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [
            .init(
                name: "bomb",
                contents: Data(repeating: 0x41, count: 64),
                declaredUncompressedSize: 64 * 1024 * 1024,
                declaredCompressedSize: 64
            ),
        ]
        let limits = ArchiveLimits(maximumUncompressedBytes: 1024, maximumCompressionRatio: 2000)
        let result = try inventory(builder, limits: limits)
        let defects = Set(result.inventory.findings.map(\.defect))
        #expect(defects.contains(.uncompressedSizeExceeded))
        #expect(defects.contains(.compressionRatioExceeded))
        #expect(result.inventory.refusesExtraction)
        // The declared total is reported as declared, and the archive on disk
        // is 200-odd bytes: the number is the archive's claim about itself.
        #expect(result.inventory.declaredUncompressedBytes == 64 * 1024 * 1024)
        #expect(result.inventory.byteCount < 1024)
        #expect(result.inventory.limitations.contains(ArchiveReader.declaredSizeLimitation))
    }

    @Test("An entry count over the bound stops the read rather than allocating for it")
    func entryCountBound() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = (0..<12).map { .init(name: "entry-\($0)") }
        let result = try inventory(builder, limits: ArchiveLimits(maximumEntryCount: 4))
        #expect(result.inventory.unreadable)
        #expect(result.inventory.findings.contains { $0.defect == .entryCountExceeded })
        #expect(result.inventory.entries.isEmpty)
    }

    @Test("A nested archive is reported, because APEX does not descend into one")
    func nestedArchive() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [
            .init(name: "Payload/App.app/Info.plist"),
            .init(name: "Payload/App.app/inner.zip"),
        ]
        let result = try inventory(builder)
        let nested = result.inventory.findings.filter { $0.defect == .nestedArchive }
        #expect(nested.count == 1)
        #expect(nested.first?.entry == "Payload/App.app/inner.zip")
        // A nested archive is an observation, not a reason to refuse: an AAB
        // legitimately holds none, but a plugin bundle may.
        #expect(!(result.inventory.findings.first { $0.defect == .nestedArchive }?.defect.refusesExtraction ?? true))
    }

    @Test("An entry name carrying a control character or a newline is unsafe")
    func unsafeNames() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [
            .init(name: "Payload/App.app/ok\u{001B}[31mred"),
            .init(name: "Payload/App.app/two\nlines"),
        ]
        let result = try inventory(builder)
        #expect(result.inventory.findings.filter { $0.defect == .unsafeEntryName }.count == 2)
        #expect(result.inventory.refusesExtraction)
    }

    @Test("A truncated archive is unreadable and says so, rather than yielding a partial inventory")
    func truncated() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [.init(name: "Payload/App.app/Info.plist")]
        builder.truncateTrailingBytes = 10
        let result = try inventory(builder)
        #expect(result.inventory.unreadable)
        #expect(result.inventory.entries.isEmpty)
        #expect(result.inventory.findings.first?.defect == .malformedMetadata)
    }

    @Test("Reading a stored entry re-reads the local header and refuses when the two names disagree")
    func inconsistentLocalHeader() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [
            .init(
                name: "Payload/App.app/Info.plist",
                contents: Data("<plist/>".utf8),
                localHeaderName: "Payload/App.app/something-else"
            ),
        ]
        let result = try inventory(builder)
        let entry = try #require(result.inventory.entry(named: "Payload/App.app/Info.plist"))
        // The inventory is produced from the central directory, which is the
        // authority on what is in an archive. The bytes come from the local
        // header, so reading them checks the two agree.
        switch reader.storedEntryBytes(entry, at: result.url) {
        case .success:
            Issue.record("the bytes were read although the local header names a different entry")
        case .failure(let failure):
            #expect(failure.reason.contains("local"))
        }
    }

    @Test("A stored entry's bytes are read and bounded; a compressed one is refused rather than guessed")
    func storedAndCompressed() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [.init(name: "a.txt", contents: Data("hello".utf8))]
        let result = try inventory(builder)
        let entry = try #require(result.inventory.entry(named: "a.txt"))
        #expect(entry.isStored)
        switch reader.storedEntryBytes(entry, at: result.url) {
        case .success(let data): #expect(String(decoding: data, as: UTF8.self) == "hello")
        case .failure(let failure): Issue.record("stored entry not read: \(failure.reason)")
        }

        var deflated = entry
        deflated.compressionMethod = 8
        switch reader.storedEntryBytes(deflated, at: result.url) {
        case .success:
            Issue.record("a deflated entry was read although APEX implements no inflater")
        case .failure(let failure):
            #expect(failure.reason.contains("compress") || failure.reason.contains("method"))
        }
    }

    @Test("An entry larger than the read bound is refused instead of being loaded")
    func readBound() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [.init(name: "big", contents: Data(repeating: 0x41, count: 4096))]
        let result = try inventory(builder, limits: ArchiveLimits(maximumEntryReadBytes: 64))
        let entry = try #require(result.inventory.entry(named: "big"))
        switch ArchiveReader(limits: ArchiveLimits(maximumEntryReadBytes: 64))
            .storedEntryBytes(entry, at: result.url) {
        case .success: Issue.record("a 4096-byte entry was read under a 64-byte bound")
        case .failure(let failure): #expect(failure.reason.contains("64"))
        }
    }

    @Test("Every limitation the reader states is on every inventory it produces, clean ones included")
    func limitationsAlwaysStated() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [.init(name: "Payload/App.app/Info.plist")]
        let result = try inventory(builder)
        #expect(!result.inventory.refusesExtraction)
        #expect(result.inventory.findings.isEmpty)
        for limitation in [
            ArchiveReader.noInflateLimitation,
            ArchiveReader.declaredSizeLimitation,
            ArchiveReader.noExtractionLimitation,
        ] {
            #expect(result.inventory.limitations.contains(limitation))
        }
    }

    @Test("A hostile archive is inventoried and its contents are not read")
    func inspectionRefusesHostileArtifact() throws {
        var builder = HostileArchiveBuilder()
        builder.entries = [
            .init(name: "Payload/App.app/Info.plist"),
            .init(name: "../../../../etc/passwd"),
        ]
        let scratch = try ScratchDirectory()
        let url = scratch.url.appendingPathComponent("Hostile.ipa")
        try builder.write(to: url)
        let inspection = ArtifactInspector.inspect(
            at: url, displayPath: "Hostile.ipa", digest: .absent(), now: Date(timeIntervalSince1970: 0)
        )
        let refusal = try #require(inspection.refusal)
        #expect(refusal.contains("path_traversal"))
        #expect(inspection.artifact.archive?.entries.count == 2)
        // Nothing was read out of it, so no identity was invented for it.
        #expect(inspection.artifact.identity == nil)
        #expect(inspection.exitCode != .success)
    }
}
