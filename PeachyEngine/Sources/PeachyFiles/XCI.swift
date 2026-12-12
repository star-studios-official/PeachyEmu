import Foundation

/// A gamecard image. The root partition holds the named sections, and each
/// section is itself an HFS0 partition.
public struct XCIImage: Sendable {
    public let rootHeaderOffset: Int64
    public let root: HFS0Partition
    /// Section name to its partition, for the sections that exist.
    public let sections: [String: HFS0Partition]

    public init(rootHeaderOffset: Int64, root: HFS0Partition, sections: [String: HFS0Partition]) {
        self.rootHeaderOffset = rootHeaderOffset
        self.root = root
        self.sections = sections
    }

    /// The section that holds the game's NCAs.
    public var secure: HFS0Partition? { sections["secure"] }
    public var update: HFS0Partition? { sections["update"] }
    public var normal: HFS0Partition? { sections["normal"] }
    public var logo: HFS0Partition? { sections["logo"] }

    public var ncaEntries: [HFS0Entry] {
        (secure?.entries ?? []).filter { $0.name.hasSuffix(".nca") }
    }
}

public enum XCIReader {
    /// "HEAD" sits at 0x100 in the card header.
    public static let magicOffset: Int64 = 0x100
    public static let magic = "HEAD"

    /// How far into the file the root partition search goes. The root table sits
    /// near the front of every retail image; a 64 MiB search covers it with room
    /// to spare and costs one read.
    private static let scanWindow: Int64 = 64 * 1024 * 1024
    private static let scanStep: Int64 = 0x200

    public static func hasCardHeader(_ source: FileSource) throws -> Bool {
        guard source.size >= magicOffset + 4 else { return false }
        let bytes = try source.read(at: magicOffset, count: 4)
        return String(decoding: bytes, as: UTF8.self) == magic
    }

    /// Reads the image. The card header itself is encrypted with the user's
    /// `header_key`; this reader locates the clear-text root partition table
    /// instead, so a listing works without a key.
    public static func read(_ source: FileSource) throws -> XCIImage {
        guard try hasCardHeader(source) else {
            throw ContainerError.badMagic(found: "no HEAD at 0x100", expected: magic)
        }

        let window = Int(min(scanWindow, source.size))
        let buffer = try source.read(at: 0, count: window)

        var rootOffset: Int64?
        var cursor: Int64 = 0
        while cursor + 4 <= Int64(buffer.count) {
            let index = Int(cursor)
            if buffer[index] == 0x48, // H
               buffer[index + 1] == 0x46, // F
               buffer[index + 2] == 0x53, // S
               buffer[index + 3] == 0x30  // 0
            {
                rootOffset = cursor
                break
            }
            cursor += scanStep
        }

        guard let rootOffset else {
            throw ContainerError.malformed("no HFS0 partition table in the first \(window) bytes")
        }

        let root = try HFS0Reader.read(source, at: rootOffset)
        var sections: [String: HFS0Partition] = [:]

        for entry in root.entries {
            // A section entry is a nested HFS0 header at headerOffset + headerSize + entry.offset.
            let candidate = root.dataOffset + entry.offset
            guard let nested = try? HFS0Reader.read(source, at: candidate) else { continue }
            sections[entry.name] = nested
        }

        return XCIImage(rootHeaderOffset: rootOffset, root: root, sections: sections)
    }
}
