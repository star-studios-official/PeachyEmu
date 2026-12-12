import Foundation

/// What a NUP package holds.
public enum NUPPackageKind: String, Sendable, CaseIterable {
    case base
    case update
    case addon
    case addonUpdate
    case system

    static func from(_ raw: UInt8) -> NUPPackageKind? {
        switch raw {
        case 0: .base
        case 1: .update
        case 2: .addon
        case 3: .addonUpdate
        case 4: .system
        default: nil
        }
    }
}

public struct NUPPackage: Sendable {
    public let titleID: String
    public let kind: NUPPackageKind
    public let version: UInt32
    public let metaOffset: Int64
    public let metaSize: Int64
    /// The package's NACP, when the container carries one.
    public let control: NACPInfo?
    /// The package's icon, when the container carries one.
    public let iconData: Data?

    public init(
        titleID: String,
        kind: NUPPackageKind,
        version: UInt32,
        metaOffset: Int64,
        metaSize: Int64,
        control: NACPInfo?,
        iconData: Data?
    ) {
        self.titleID = titleID
        self.kind = kind
        self.version = version
        self.metaOffset = metaOffset
        self.metaSize = metaSize
        self.control = control
        self.iconData = iconData
    }
}

/// A NUP container: the Switch 2 game format described by a55uka/nup, SPEC v1.
/// One file holds the base game, its updates and its DLC, with a SHA-256 per
/// file, and it is not encrypted.
public struct NUPImage: Sendable {
    public let formatVersion: Int
    public let fileSize: Int64
    public let packages: [NUPPackage]
    /// Every file name in the table of contents.
    public let fileNames: [String]

    public var basePackage: NUPPackage? { packages.first { $0.kind == .base } }
    public var applicationPackage: NUPPackage? {
        packages.first { $0.kind == .base } ?? packages.first { $0.kind == .update }
    }
}

public enum NUPReader {
    public static let magic = "NUP"
    private static let superblockSize = 0x80
    private static let tocHeaderSize = 0x30
    private static let packageRecordSize = 0x40
    private static let directoryRecordSize = 0x18
    private static let fileRecordSize = 0x50

    private static let noDirectory: UInt32 = 0xFFFF_FFFF

    // Metadata record numbers, SPEC section 5.
    private static let recordNACP: UInt16 = 2
    private static let recordIcon: UInt16 = 3

    public static func isNUP(_ source: FileSource) throws -> Bool {
        guard source.size >= 3 else { return false }
        return try source.read(at: 0, count: 3) == [0x4E, 0x55, 0x50] // "NUP"
    }

    public static func read(_ source: FileSource) throws -> NUPImage {
        guard source.size >= Int64(superblockSize) else {
            throw ContainerError.malformed("too short for a NUP header")
        }

        let header = ByteReader(bytes: try source.read(at: 0, count: superblockSize))

        let magicBytes = try header.slice(0, 4)
        let magicText = String(decoding: magicBytes, as: UTF8.self)
        guard magicText.hasPrefix(magic) else {
            throw ContainerError.badMagic(found: printable(magicText), expected: "NUP\\x01")
        }
        let formatVersion = Int(magicBytes[3])
        guard formatVersion == 1 else {
            throw ContainerError.unsupported("NUP format version \(formatVersion); this build reads version 1.")
        }

        let headerSize = Int64(try header.u16(4))
        let tocOffset = Int64(try header.u64(8))
        let tocSize = Int64(try header.u64(16))
        let tocDigest = try header.slice(24, 32)
        let blobOffset = Int64(try header.u64(56))
        let declaredSize = Int64(try header.u64(64))
        let packageCount = Int(try header.u32(72))
        let flags = try header.u32(76)

        guard headerSize >= Int64(superblockSize), tocOffset == headerSize, flags == 0 else {
            throw ContainerError.malformed("unsupported NUP header")
        }
        guard declaredSize == source.size else {
            throw ContainerError.malformed(
                "the header says \(declaredSize) bytes, the file is \(source.size) (a partial copy?)"
            )
        }
        guard blobOffset >= tocOffset + tocSize, blobOffset % 16 == 0, blobOffset <= source.size else {
            throw ContainerError.malformed("the table of contents and the data overlap")
        }
        guard tocSize > 0, tocSize < 0x4000_0000 else {
            throw ContainerError.malformed("table of contents is \(tocSize) bytes")
        }

        let toc = ByteReader(
            bytes: try source.read(at: tocOffset, count: Int(tocSize)),
            base: tocOffset
        )

        guard SHA256.hash(toc.bytes) == tocDigest else {
            throw ContainerError.malformed("the table of contents does not match its SHA-256")
        }

        let tocMagic = toc.ascii(0, 4)
        guard tocMagic == "TOC\u{01}" else {
            throw ContainerError.badMagic(found: printable(tocMagic), expected: "TOC\\x01")
        }

        let tablePackages = Int(try toc.u32(4))
        let directoryCount = Int(try toc.u64(8))
        let fileCount = Int(try toc.u64(16))
        let poolOffset = Int(try toc.u64(24))
        let poolSize = Int(try toc.u64(32))

        guard tablePackages == packageCount, packageCount > 0 else {
            throw ContainerError.malformed("header and table disagree on the package count")
        }
        guard directoryCount >= 0, fileCount >= 0,
              directoryCount < 0x100_000, fileCount < 0x100_0000
        else {
            throw ContainerError.malformed("implausible entry counts")
        }

        let entriesStart = tocHeaderSize
        let required = entriesStart
            + packageCount * packageRecordSize
            + directoryCount * directoryRecordSize
            + fileCount * fileRecordSize

        guard toc.count >= required,
              poolOffset >= required,
              poolOffset + poolSize <= toc.count,
              (poolOffset - required) % 4 == 0
        else {
            throw ContainerError.malformed("malformed table of contents")
        }

        let poolStart = poolOffset
        func name(offset: Int, length: Int) throws -> String {
            guard length > 0, offset >= 0, offset + length <= poolSize else {
                throw ContainerError.malformed("a name runs past the name pool")
            }
            return toc.string(poolStart + offset, length)
        }

        // Packages.
        var packages: [NUPPackage] = []
        packages.reserveCapacity(packageCount)

        for index in 0..<packageCount {
            let base = entriesStart + index * packageRecordSize
            let titleID = try toc.u64(base)
            let exefs = try toc.u32(base + 12)
            let romfs = try toc.u32(base + 16)
            let version = try toc.u32(base + 20)
            let kindRaw = try toc.u8(base + 24)
            let packageFlags = try toc.u8(base + 25)
            let metaOffset = Int64(try toc.u64(base + 32))
            let metaSize = Int64(try toc.u32(base + 40))

            guard let kind = NUPPackageKind.from(kindRaw) else {
                throw ContainerError.malformed("package \(index) has unknown kind \(kindRaw)")
            }
            guard packageFlags == 0 else {
                throw ContainerError.malformed("package \(index) has flags \(packageFlags)")
            }
            guard (exefs == noDirectory || exefs < UInt32(directoryCount)),
                  (romfs == noDirectory || romfs < UInt32(directoryCount))
            else {
                throw ContainerError.malformed("package \(index) points outside the folder table")
            }
            guard metaSize >= 0, metaOffset >= 0, metaOffset + metaSize <= source.size else {
                throw ContainerError.malformed("package \(index) has metadata outside the file")
            }

            let records = try metadataRecords(
                source: source,
                offset: metaOffset,
                size: metaSize
            )

            packages.append(NUPPackage(
                titleID: String(format: "%016llX", titleID),
                kind: kind,
                version: version,
                metaOffset: metaOffset,
                metaSize: metaSize,
                control: records.control,
                iconData: records.icon
            ))
        }

        // Files, for a listing only. Bounds are checked so a damaged table
        // cannot produce a name that escapes the pool.
        let filesStart = entriesStart + packageCount * packageRecordSize + directoryCount * directoryRecordSize
        var fileNames: [String] = []
        fileNames.reserveCapacity(fileCount)

        for index in 0..<fileCount {
            let base = filesStart + index * fileRecordSize
            let nameOffset = Int(try toc.u32(base))
            let nameLength = Int(try toc.u32(base + 4))
            let size = Int64(try toc.u64(base + 8))
            let extentOffset = Int64(try toc.u64(base + 16))
            let extentSize = Int64(try toc.u64(base + 24))
            let codec = try toc.u8(base + 56)

            guard codec <= 2 else {
                throw ContainerError.malformed("file \(index) uses unknown codec \(codec)")
            }
            if size > 0 {
                guard extentOffset >= blobOffset,
                      extentOffset + extentSize <= source.size,
                      extentOffset % 16 == 0,
                      extentSize > 0,
                      codec != 0 || extentSize == size
                else {
                    throw ContainerError.malformed("file \(index) has data outside the file")
                }
            }
            fileNames.append(try name(offset: nameOffset, length: nameLength))
        }

        return NUPImage(
            formatVersion: formatVersion,
            fileSize: source.size,
            packages: packages,
            fileNames: fileNames
        )
    }

    private struct MetadataRecords {
        let control: NACPInfo?
        let icon: Data?
    }

    /// Reads the small TLV block a package may carry: type `u16`, reserved `u16`,
    /// length `u32`, then the payload. A packer that numbered the types from zero
    /// instead of one (upstream nup PR #20) is detected and read one type up.
    private static func metadataRecords(source: FileSource, offset: Int64, size: Int64) throws -> MetadataRecords {
        guard size > 0 else { return MetadataRecords(control: nil, icon: nil) }
        guard size < 0x100_0000 else {
            throw ContainerError.malformed("metadata block is \(size) bytes")
        }

        let block = try source.read(at: offset, count: Int(size))
        var records: [UInt16: [UInt8]] = [:]

        var cursor = 0
        while cursor + 8 <= block.count {
            let reader = ByteReader(bytes: block)
            let type = try reader.u16(cursor)
            let length = Int(try reader.u32(cursor + 4))
            cursor += 8
            guard cursor + length <= block.count else {
                throw ContainerError.malformed("metadata record \(type) runs past its block")
            }
            if records[type] == nil {
                records[type] = Array(block[cursor..<(cursor + length)])
            }
            cursor += length
        }

        func isNACPLike(_ payload: [UInt8]?) -> Bool {
            guard let payload, payload.count == NACPInfo.size, !isImage(payload) else { return false }
            return true
        }

        var controlPayload = records[recordNACP]
        var iconPayload = records[recordIcon]

        if !isNACPLike(controlPayload), isNACPLike(records[recordNACP - 1]) {
            controlPayload = records[recordNACP - 1]
            iconPayload = records[recordIcon - 1]
        }

        let control = controlPayload.flatMap(NACPInfo.parse)
        let icon = iconPayload.flatMap { isImage($0) ? Data($0) : nil }

        return MetadataRecords(control: control, icon: icon)
    }

    private static func isImage(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 4 else { return false }
        let jpeg = bytes[0] == 0xFF && bytes[1] == 0xD8
        let png = bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47
        return jpeg || png
    }
}
