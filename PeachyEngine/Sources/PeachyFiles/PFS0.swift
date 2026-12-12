import Foundation

/// One file inside an NSP. `offset` is from the start of the NSP file.
public struct NSPEntry: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public let name: String
    public let offset: Int64
    public let size: Int64

    public init(name: String, offset: Int64, size: Int64) {
        self.name = name
        self.offset = offset
        self.size = size
    }
}

/// An NSP file: a PFS0 partition holding NCAs, a ticket, a certificate and
/// optionally a `.cnmt.xml`.
public struct NSPPackage: Sendable {
    public let entries: [NSPEntry]
    /// Where the first byte of content begins.
    public let dataOffset: Int64

    public var totalBytes: Int64 { entries.reduce(0) { $0 + $1.size } }

    public var ncaNames: [String] { entries.map(\.name).filter { $0.hasSuffix(".nca") } }
    public var hasTicket: Bool { entries.contains { $0.name.hasSuffix(".tik") } }

    /// The NCA the game's `main` program lives in. Without decrypting the
    /// content meta this is the largest NCA, which is the program NCA for every
    /// retail title seen so far. It is a hint for the UI, not a guarantee.
    public var likelyProgramNCA: NSPEntry? {
        entries.filter { $0.name.hasSuffix(".nca") }.max { $0.size < $1.size }
    }
}

public enum PFS0Reader {
    public static let magic = "PFS0"
    /// 4 magic, 4 file count, 4 string table size, 4 reserved.
    private static let headerSize = 0x10
    /// 8 offset, 8 size, 4 name offset, 4 reserved.
    private static let entrySize = 0x18

    public static func read(_ source: FileSource) throws -> NSPPackage {
        let header = ByteReader(bytes: try source.read(at: 0, count: headerSize))

        let magicText = header.ascii(0, 4)
        guard magicText == magic else {
            throw ContainerError.badMagic(
                found: printable(magicText),
                expected: magic
            )
        }

        let fileCount = Int(try header.u32(4))
        let stringTableSize = Int(try header.u32(8))

        guard fileCount > 0, fileCount < 0x100_000 else {
            throw ContainerError.malformed("PFS0 holds \(fileCount) files")
        }
        guard stringTableSize < 0x1000_0000 else {
            throw ContainerError.malformed("PFS0 string table is \(stringTableSize) bytes")
        }

        let tableSize = headerSize + fileCount * entrySize + stringTableSize
        let table = ByteReader(
            bytes: try source.read(at: 0, count: tableSize),
            base: 0
        )

        let dataOffset = Int64(tableSize)
        var entries: [NSPEntry] = []
        entries.reserveCapacity(fileCount)

        for index in 0..<fileCount {
            let base = headerSize + index * entrySize
            let offset = Int64(try table.u64(base))
            let size = Int64(try table.u64(base + 8))
            let nameOffset = Int(try table.u32(base + 16))
            let nameStart = headerSize + fileCount * entrySize + nameOffset

            guard nameOffset < stringTableSize else {
                throw ContainerError.malformed("file \(index) has a name outside the string table")
            }
            guard offset >= 0, size >= 0, dataOffset + offset + size <= source.size else {
                throw ContainerError.malformed("file \(index) runs past the end of the file")
            }

            let name = table.string(nameStart, stringTableSize - nameOffset)
            entries.append(NSPEntry(name: name, offset: dataOffset + offset, size: size))
        }

        return NSPPackage(entries: entries, dataOffset: dataOffset)
    }
}

func printable(_ text: String) -> String {
    let cleaned = text.unicodeScalars.filter { $0.value >= 0x20 && $0.value < 0x7f }
    return cleaned.isEmpty ? "binary" : String(String.UnicodeScalarView(cleaned))
}

/// Reads the name, author and version out of a `.nacp` control file.
public struct NACPInfo: Sendable, Hashable {
    public let name: String
    public let author: String
    public let version: String

    public init(name: String, author: String, version: String) {
        self.name = name
        self.author = author
        self.version = version
    }

    public static let size = 0x4000

    public static func parse(_ bytes: [UInt8]) -> NACPInfo? {
        guard bytes.count >= 0x3100 else { return nil }
        let reader = ByteReader(bytes: bytes)
        return NACPInfo(
            name: reader.string(0x0000, 0x200),
            author: reader.string(0x2000, 0x100),
            version: reader.string(0x3000, 0x10)
        )
    }
}
