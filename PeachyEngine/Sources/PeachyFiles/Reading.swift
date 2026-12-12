import Foundation

public enum ContainerError: Error, LocalizedError, Equatable {
    case notAContainer(String)
    case truncated(offset: Int64, wanted: Int, got: Int)
    case badMagic(found: String, expected: String)
    case malformed(String)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .notAContainer(let name):
            "\(name) is not an NSP, XCI or NUP file."
        case .truncated(let offset, let wanted, let got):
            "The file ends early at \(offset): wanted \(wanted) bytes, got \(got)."
        case .badMagic(let found, let expected):
            "Bad header: expected \(expected), found \(found)."
        case .malformed(let message):
            "The container is malformed: \(message)."
        case .unsupported(let message):
            message
        }
    }
}

/// Reads whole files and byte ranges from a file without loading it into memory.
/// A Switch game is many gigabytes, so every read here is bounded.
public final class FileSource {
    public let url: URL
    public let size: Int64

    private let handle: FileHandle
    private var closed = false

    public init(url: URL) throws {
        self.handle = try FileHandle(forReadingFrom: url)
        self.url = url

        let end = try handle.seekToEnd()
        self.size = Int64(end)
        try handle.seek(toOffset: 0)
    }

    /// `count` bytes at `offset`. Throws if the file is shorter.
    public func read(at offset: Int64, count: Int) throws -> [UInt8] {
        guard offset >= 0, count >= 0 else {
            throw ContainerError.malformed("negative read at \(offset)")
        }
        guard offset + Int64(count) <= size else {
            throw ContainerError.truncated(offset: offset, wanted: count, got: Int(max(0, size - offset)))
        }
        guard count > 0 else { return [] }

        try handle.seek(toOffset: UInt64(offset))
        let data = try handle.read(upToCount: count) ?? Data()
        guard data.count == count else {
            throw ContainerError.truncated(offset: offset, wanted: count, got: data.count)
        }
        return Array(data)
    }

    /// Up to `count` bytes at `offset`, stopping at the end of the file.
    public func readUpTo(at offset: Int64, count: Int) throws -> [UInt8] {
        guard offset < size else { return [] }
        let wanted = Int(min(Int64(count), size - offset))
        return try read(at: offset, count: wanted)
    }

    public func close() {
        guard !closed else { return }
        closed = true
        try? handle.close()
    }

    deinit {
        try? handle.close()
    }
}

/// A reader over a small header block held in memory.
public struct ByteReader: Sendable {
    public let bytes: [UInt8]
    /// The file offset of `bytes[0]`, so errors can name a real file position.
    public let base: Int64

    public init(bytes: [UInt8], base: Int64 = 0) {
        self.bytes = bytes
        self.base = base
    }

    public var count: Int { bytes.count }

    public func u8(_ offset: Int) throws -> UInt8 {
        guard offset >= 0, offset + 1 <= bytes.count else {
            throw ContainerError.truncated(offset: base + Int64(offset), wanted: 1, got: 0)
        }
        return bytes[offset]
    }

    public func u16(_ offset: Int) throws -> UInt16 {
        let raw = try slice(offset, 2)
        return UInt16(raw[0]) | (UInt16(raw[1]) << 8)
    }

    public func u32(_ offset: Int) throws -> UInt32 {
        let raw = try slice(offset, 4)
        return UInt32(raw[0])
            | (UInt32(raw[1]) << 8)
            | (UInt32(raw[2]) << 16)
            | (UInt32(raw[3]) << 24)
    }

    public func u64(_ offset: Int) throws -> UInt64 {
        let raw = try slice(offset, 8)
        var value: UInt64 = 0
        for index in (0..<8).reversed() {
            value = (value << 8) | UInt64(raw[index])
        }
        return value
    }

    public func slice(_ offset: Int, _ count: Int) throws -> [UInt8] {
        guard offset >= 0, count >= 0, offset + count <= bytes.count else {
            let got = max(0, bytes.count - offset)
            throw ContainerError.truncated(offset: base + Int64(offset), wanted: count, got: got)
        }
        return Array(bytes[offset..<(offset + count)])
    }

    /// A NUL-terminated or fixed-length string, decoded as UTF-8 with a lossy
    /// fallback so a damaged name never stops a listing.
    public func string(_ offset: Int, _ count: Int) -> String {
        guard let raw = try? slice(offset, count), !raw.isEmpty else { return "" }
        let trimmed = raw.prefix { $0 != 0 }
        return String(decoding: trimmed, as: UTF8.self)
    }

    public func ascii(_ offset: Int, _ count: Int) -> String {
        guard let raw = try? slice(offset, count) else { return "" }
        return String(decoding: raw, as: UTF8.self)
    }
}

public func aligned(_ value: Int64, upTo alignment: Int64) -> Int64 {
    guard alignment > 0 else { return value }
    let remainder = value % alignment
    return remainder == 0 ? value : value + (alignment - remainder)
}
