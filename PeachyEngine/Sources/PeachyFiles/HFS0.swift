import Foundation

/// One entry in an HFS0 partition. `offset` is from the start of the partition's
/// data, not from the start of the file.
public struct HFS0Entry: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public let name: String
    public let offset: Int64
    public let size: Int64
    public let hashSize: Int

    public init(name: String, offset: Int64, size: Int64, hashSize: Int) {
        self.name = name
        self.offset = offset
        self.size = size
        self.hashSize = hashSize
    }
}

/// An HFS0 partition: a table of named blobs, each followed by a hash. XCI uses
/// it twice: a root partition holding `update`, `secure`, `normal` and `logo`,
/// and a nested HFS0 inside each of those.
public struct HFS0Partition: Sendable {
    public let headerOffset: Int64
    public let headerSize: Int64
    public let entries: [HFS0Entry]

    /// Where the entries' offsets are measured from.
    public var dataOffset: Int64 { headerOffset + headerSize }

    public init(headerOffset: Int64, headerSize: Int64, entries: [HFS0Entry]) {
        self.headerOffset = headerOffset
        self.headerSize = headerSize
        self.entries = entries
    }

    public func entry(named name: String) -> HFS0Entry? {
        entries.first { $0.name == name }
    }
}

public enum HFS0Reader {
    public static let magic = "HFS0"
    private static let headerSize = 0x10
    private static let entrySize = 0x40

    /// Reads the partition whose header starts at `headerOffset`.
    ///
    /// HFS0 entry offsets are measured from the end of the header. Some images
    /// pad that header to 0x200 and some do not, so the exact size is tried
    /// first and the padded size second. `fileSize` picks between them.
    public static func read(_ source: FileSource, at headerOffset: Int64) throws -> HFS0Partition {
        let header = ByteReader(bytes: try source.read(at: headerOffset, count: headerSize), base: headerOffset)

        let magicText = header.ascii(0, 4)
        guard magicText == magic else {
            throw ContainerError.badMagic(found: printable(magicText), expected: magic)
        }

        let fileCount = Int(try header.u32(4))
        let stringTableSize = Int(try header.u32(8))

        guard fileCount > 0, fileCount < 0x10_000 else {
            throw ContainerError.malformed("HFS0 holds \(fileCount) files")
        }
        guard stringTableSize < 0x100_0000 else {
            throw ContainerError.malformed("HFS0 string table is \(stringTableSize) bytes")
        }

        let tableSize = headerSize + fileCount * entrySize + stringTableSize
        let table = ByteReader(
            bytes: try source.read(at: headerOffset, count: tableSize),
            base: headerOffset
        )

        var entries: [HFS0Entry] = []
        entries.reserveCapacity(fileCount)

        for index in 0..<fileCount {
            let base = headerSize + index * entrySize
            let offset = Int64(try table.u64(base))
            let size = Int64(try table.u64(base + 8))
            let nameOffset = Int(try table.u32(base + 16))
            let hashSize = Int(try table.u32(base + 20))

            guard nameOffset < stringTableSize else {
                throw ContainerError.malformed("file \(index) has a name outside the string table")
            }
            guard offset >= 0, size >= 0 else {
                throw ContainerError.malformed("file \(index) has a negative offset or size")
            }
            guard hashSize <= 0x40 else {
                throw ContainerError.malformed("file \(index) has a \(hashSize)-byte hash")
            }

            let nameStart = headerSize + fileCount * entrySize + nameOffset
            let name = table.string(nameStart, stringTableSize - nameOffset)
            entries.append(HFS0Entry(name: name, offset: offset, size: size, hashSize: hashSize))
        }

        let exact = Int64(tableSize)
        let padded = aligned(exact, upTo: 0x200)
        let resolved = fits(entries, headerOffset: headerOffset, headerSize: exact, fileSize: source.size)
            ? exact
            : (fits(entries, headerOffset: headerOffset, headerSize: padded, fileSize: source.size) ? padded : exact)

        return HFS0Partition(headerOffset: headerOffset, headerSize: resolved, entries: entries)
    }

    private static func fits(
        _ entries: [HFS0Entry],
        headerOffset: Int64,
        headerSize: Int64,
        fileSize: Int64
    ) -> Bool {
        let dataStart = headerOffset + headerSize
        return entries.allSatisfy { dataStart + $0.offset + $0.size <= fileSize }
    }
}
