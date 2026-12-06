import Foundation

/// What a Mach-O header says, read from the header alone.
///
/// ## Why this exists at all
///
/// §09 of the certification brief names the mistake: **arm64 does not
/// identify an iOS-device binary.** Apple silicon Macs are arm64, the iOS
/// simulator on them is arm64, visionOS is arm64, and an arm64 slice tells you
/// the instruction set and nothing about the operating system it was built
/// for. The target platform is a separate field, in `LC_BUILD_VERSION`, and
/// reading it is the only way to make the distinction honestly. Where the load
/// commands do not carry one, ``MachOSlice/platform`` is nil and the report
/// says the platform was not established rather than inferring it from the
/// architecture.
///
/// ## What is read, and what is not
///
/// The fat header, the Mach header, and the load-command list up to
/// `sizeofcmds`, looking at four command types. Nothing is relocated, no
/// symbol table is read, no section contents are touched and no code is
/// disassembled. Every offset is bounds-checked against the data actually
/// supplied, and the walk is capped, so a malformed or hostile header ends the
/// read rather than steering it.
public struct MachOSlice: Codable, Sendable, Equatable {
    /// `arm64`, `x86_64`, `arm64e`, or `cputype N` where the value is not one
    /// APEX has a name for. Never translated into a platform.
    public var architecture: String
    /// `MH_EXECUTE`, `MH_DYLIB`, `MH_BUNDLE`, or the raw value.
    public var fileType: String
    /// The platform from `LC_BUILD_VERSION` or a `LC_VERSION_MIN_*` command.
    /// **Nil where the load commands carry none**, which is the honest answer
    /// and not an invitation to guess from the architecture.
    public var platform: String?
    /// The minimum OS version the build command declares, verbatim. APEX
    /// states no platform version of its own anywhere; this is the binary's
    /// own field, read and printed.
    public var minimumOSVersion: String?
    public var is64Bit: Bool

    public init(
        architecture: String,
        fileType: String,
        platform: String? = nil,
        minimumOSVersion: String? = nil,
        is64Bit: Bool
    ) {
        self.architecture = architecture
        self.fileType = fileType
        self.platform = platform
        self.minimumOSVersion = minimumOSVersion
        self.is64Bit = is64Bit
    }
}

public struct MachOImage: Codable, Sendable, Equatable {
    /// True for a universal ("fat") binary carrying more than one slice.
    public var isUniversal: Bool
    public var slices: [MachOSlice]
    public var limitations: [String]

    public init(isUniversal: Bool, slices: [MachOSlice], limitations: [String] = []) {
        self.isUniversal = isUniversal
        self.slices = slices
        self.limitations = limitations
    }

    public var architectures: [String] { slices.map(\.architecture) }

    /// The platforms the slices declare, deduplicated. Empty where none
    /// declared one.
    public var platforms: [String] { Array(Set(slices.compactMap(\.platform))).sorted() }
}

public enum MachOReader {
    static let fatMagicBigEndian: UInt32 = 0xCAFE_BABE
    static let fatMagic64BigEndian: UInt32 = 0xCAFE_BABF
    static let magic32: UInt32 = 0xFEED_FACE
    static let magic64: UInt32 = 0xFEED_FACF

    /// `LC_VERSION_MIN_MACOSX`, `_IPHONEOS`, `_TVOS`, `_WATCHOS`,
    /// `LC_BUILD_VERSION`. `LC_REQ_DYLD` is masked off before comparison.
    static let lcVersionMinMacOS: UInt32 = 0x24
    static let lcVersionMinIPhoneOS: UInt32 = 0x25
    static let lcVersionMinTVOS: UInt32 = 0x2F
    static let lcVersionMinWatchOS: UInt32 = 0x30
    static let lcBuildVersion: UInt32 = 0x32

    /// A cap on the load-command walk, so a header declaring a million
    /// commands does not become a million iterations.
    static let maximumLoadCommands = 4096

    public static let headerOnlyLimitation =
        "Only the Mach-O header and its load-command list were read. No section contents, symbol table or relocation was touched, and nothing was disassembled."

    public static let architectureIsNotPlatformLimitation =
        "An architecture is not a platform. arm64 is the instruction set of Apple silicon Macs, the iOS simulator on them, iOS devices and visionOS alike, so the target platform is reported only where a load command declares one."

    public static func architectureName(cpuType: UInt32, cpuSubtype: UInt32) -> String {
        switch cpuType {
        case 7: return "i386"
        case 0x0100_0007: return "x86_64"
        case 12: return "arm"
        case 0x0100_000C:
            // Subtype 2 is arm64e, which is a different ABI and worth naming.
            return (cpuSubtype & 0x00FF_FFFF) == 2 ? "arm64e" : "arm64"
        case 0x0200_000C: return "arm64_32"
        default: return "cputype \(cpuType)"
        }
    }

    static func fileTypeName(_ value: UInt32) -> String {
        switch value {
        case 2: return "MH_EXECUTE"
        case 6: return "MH_DYLIB"
        case 8: return "MH_BUNDLE"
        case 1: return "MH_OBJECT"
        case 7: return "MH_DYLINKER"
        case 10: return "MH_DSYM"
        default: return "filetype \(value)"
        }
    }

    /// The `platform` field of `LC_BUILD_VERSION`. The simulator platforms are
    /// distinct values, which is precisely the distinction `arm64` cannot make.
    static func platformName(_ value: UInt32) -> String {
        switch value {
        case 1: return "macos"
        case 2: return "ios"
        case 3: return "tvos"
        case 4: return "watchos"
        case 5: return "bridgeos"
        case 6: return "mac_catalyst"
        case 7: return "ios_simulator"
        case 8: return "tvos_simulator"
        case 9: return "watchos_simulator"
        case 10: return "driverkit"
        case 11: return "visionos"
        case 12: return "visionos_simulator"
        default: return "platform \(value)"
        }
    }

    /// An `X.Y.Z` version packed into 32 bits as `xxxx.yy.zz`.
    static func version(_ packed: UInt32) -> String {
        "\(packed >> 16).\((packed >> 8) & 0xFF).\(packed & 0xFF)"
    }

    /// Reads whatever the supplied bytes support.
    ///
    /// `data` may be a prefix of the file: a slice whose header lies past the
    /// end is reported as not read rather than read from whatever is there.
    public static func read(_ data: Data) -> MachOImage? {
        guard data.count >= 4 else { return nil }
        let leadingBigEndian = readUInt32(data, 0, bigEndian: true)
        if leadingBigEndian == fatMagicBigEndian || leadingBigEndian == fatMagic64BigEndian {
            return readFat(data, is64: leadingBigEndian == fatMagic64BigEndian)
        }
        if let slice = readThin(data, at: 0) {
            return MachOImage(
                isUniversal: false,
                slices: [slice],
                limitations: [headerOnlyLimitation, architectureIsNotPlatformLimitation]
            )
        }
        return nil
    }

    private static func readFat(_ data: Data, is64: Bool) -> MachOImage? {
        let count = Int(readUInt32(data, 4, bigEndian: true))
        guard count > 0, count <= 64 else { return nil }
        let entrySize = is64 ? 32 : 20
        var slices: [MachOSlice] = []
        var truncated = false
        for index in 0..<count {
            let base = 8 + index * entrySize
            guard base + entrySize <= data.count else { truncated = true; break }
            let cpuType = readUInt32(data, base, bigEndian: true)
            let cpuSubtype = readUInt32(data, base + 4, bigEndian: true)
            let offset = is64
                ? Int(readUInt64(data, base + 8, bigEndian: true))
                : Int(readUInt32(data, base + 8, bigEndian: true))
            if let slice = readThin(data, at: offset) {
                slices.append(slice)
            } else {
                truncated = true
                slices.append(MachOSlice(
                    architecture: architectureName(cpuType: cpuType, cpuSubtype: cpuSubtype),
                    fileType: "not read",
                    is64Bit: cpuType & 0x0100_0000 != 0
                ))
            }
        }
        guard !slices.isEmpty else { return nil }
        var limitations = [headerOnlyLimitation, architectureIsNotPlatformLimitation]
        if truncated {
            limitations.append(
                "At least one slice's header lies past the bytes APEX read, so its file type and platform were not established. The architecture comes from the fat header, which does carry it."
            )
        }
        return MachOImage(isUniversal: true, slices: slices, limitations: limitations)
    }

    private static func readThin(_ data: Data, at offset: Int) -> MachOSlice? {
        guard offset >= 0, offset + 28 <= data.count else { return nil }
        let magic = readUInt32(data, offset, bigEndian: false)
        let is64: Bool
        switch magic {
        case magic64: is64 = true
        case magic32: is64 = false
        default: return nil
        }
        let cpuType = readUInt32(data, offset + 4, bigEndian: false)
        let cpuSubtype = readUInt32(data, offset + 8, bigEndian: false)
        let fileType = readUInt32(data, offset + 12, bigEndian: false)
        let commandCount = Int(readUInt32(data, offset + 16, bigEndian: false))
        let commandsSize = Int(readUInt32(data, offset + 20, bigEndian: false))
        let headerSize = is64 ? 32 : 28

        var platform: String?
        var minimumVersion: String?
        var cursor = offset + headerSize
        let commandsEnd = min(cursor + max(0, commandsSize), data.count)
        var walked = 0
        while walked < min(commandCount, maximumLoadCommands), cursor + 8 <= commandsEnd {
            let command = readUInt32(data, cursor, bigEndian: false) & 0x7FFF_FFFF
            let size = Int(readUInt32(data, cursor + 4, bigEndian: false))
            // A command of size 0 or one that runs backwards would loop for
            // ever; a hostile header is the reason to check rather than trust.
            guard size >= 8, cursor + size <= commandsEnd else { break }
            switch command {
            case lcBuildVersion where cursor + 16 <= commandsEnd:
                platform = platformName(readUInt32(data, cursor + 8, bigEndian: false))
                minimumVersion = version(readUInt32(data, cursor + 12, bigEndian: false))
            case lcVersionMinIPhoneOS where platform == nil && cursor + 12 <= commandsEnd:
                platform = "ios"
                minimumVersion = version(readUInt32(data, cursor + 8, bigEndian: false))
            case lcVersionMinMacOS where platform == nil && cursor + 12 <= commandsEnd:
                platform = "macos"
                minimumVersion = version(readUInt32(data, cursor + 8, bigEndian: false))
            case lcVersionMinTVOS where platform == nil && cursor + 12 <= commandsEnd:
                platform = "tvos"
                minimumVersion = version(readUInt32(data, cursor + 8, bigEndian: false))
            case lcVersionMinWatchOS where platform == nil && cursor + 12 <= commandsEnd:
                platform = "watchos"
                minimumVersion = version(readUInt32(data, cursor + 8, bigEndian: false))
            default:
                break
            }
            cursor += size
            walked += 1
        }

        return MachOSlice(
            architecture: architectureName(cpuType: cpuType, cpuSubtype: cpuSubtype),
            fileType: fileTypeName(fileType),
            platform: platform,
            minimumOSVersion: minimumVersion,
            is64Bit: is64
        )
    }

    // MARK: bounded little-endian and big-endian reads

    static func readUInt32(_ data: Data, _ offset: Int, bigEndian: Bool) -> UInt32 {
        let base = data.startIndex + offset
        guard offset >= 0, base + 3 < data.endIndex else { return 0 }
        let bytes = (UInt32(data[base]), UInt32(data[base + 1]), UInt32(data[base + 2]), UInt32(data[base + 3]))
        return bigEndian
            ? (bytes.0 << 24) | (bytes.1 << 16) | (bytes.2 << 8) | bytes.3
            : (bytes.3 << 24) | (bytes.2 << 16) | (bytes.1 << 8) | bytes.0
    }

    static func readUInt64(_ data: Data, _ offset: Int, bigEndian: Bool) -> UInt64 {
        let high = UInt64(readUInt32(data, offset, bigEndian: bigEndian))
        let low = UInt64(readUInt32(data, offset + 4, bigEndian: bigEndian))
        return bigEndian ? (high << 32) | low : (low << 32) | high
    }
}
