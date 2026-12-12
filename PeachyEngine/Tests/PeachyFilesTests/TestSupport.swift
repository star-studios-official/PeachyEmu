import Foundation

/// Builds container bytes for the tests. Little endian, like every Switch format.
struct Bytes {
    var storage: [UInt8] = []

    var count: Int { storage.count }

    mutating func u8(_ value: UInt8) {
        storage.append(value)
    }

    mutating func u16(_ value: UInt16) {
        storage.append(UInt8(value & 0xff))
        storage.append(UInt8((value >> 8) & 0xff))
    }

    mutating func u32(_ value: UInt32) {
        for index in 0..<4 {
            storage.append(UInt8((value >> (8 * UInt32(index))) & 0xff))
        }
    }

    mutating func u64(_ value: UInt64) {
        for index in 0..<8 {
            storage.append(UInt8((value >> (8 * UInt64(index))) & 0xff))
        }
    }

    mutating func ascii(_ text: String) {
        storage.append(contentsOf: Array(text.utf8))
    }

    mutating func zeros(_ count: Int) {
        storage.append(contentsOf: [UInt8](repeating: 0, count: count))
    }

    mutating func pad(to length: Int, with byte: UInt8 = 0) {
        while storage.count < length {
            storage.append(byte)
        }
    }

    mutating func set(_ offset: Int, _ value: UInt32) {
        for index in 0..<4 {
            storage[offset + index] = UInt8((value >> (8 * UInt32(index))) & 0xff)
        }
    }

    func write(to url: URL) throws {
        try Data(storage).write(to: url)
    }
}

func temporaryFile(named name: String) -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("PeachyEmuTests-\(UUID().uuidString)")
        .appendingPathComponent(name)
}

func makeFolderFor(_ url: URL) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
}

/// An NSP body: PFS0 header, entry table, string table, then the file contents.
func buildPFS0(files: [(name: String, contents: [UInt8])]) -> Bytes {
    var names = Bytes()
    var nameOffsets: [UInt32] = []
    for file in files {
        nameOffsets.append(UInt32(names.count))
        names.ascii(file.name)
        names.u8(0)
    }

    let headerSize = 0x10
    let entrySize = 0x18
    let tableSize = headerSize + files.count * entrySize + names.count

    var out = Bytes()
    out.ascii("PFS0")
    out.u32(UInt32(files.count))
    out.u32(UInt32(names.count))
    out.u32(0)

    var dataOffset: UInt64 = 0
    var payload = Bytes()
    for (index, file) in files.enumerated() {
        out.u64(dataOffset)
        out.u64(UInt64(file.contents.count))
        out.u32(nameOffsets[index])
        out.u32(0)
        payload.storage.append(contentsOf: file.contents)
        dataOffset += UInt64(file.contents.count)
    }

    out.storage.append(contentsOf: names.storage)
    assert(out.count == tableSize)
    out.storage.append(contentsOf: payload.storage)
    return out
}

/// An HFS0 partition header plus its data, at `base` in the returned file.
/// Each entry's data is placed back to back after the header.
func buildHFS0(entries: [(name: String, data: [UInt8])]) -> Bytes {
    var names = Bytes()
    var nameOffsets: [UInt32] = []
    for entry in entries {
        nameOffsets.append(UInt32(names.count))
        names.ascii(entry.name)
        names.u8(0)
    }

    let headerSize = 0x10
    let entrySize = 0x40
    let tableSize = headerSize + entries.count * entrySize + names.count

    var out = Bytes()
    out.ascii("HFS0")
    out.u32(UInt32(entries.count))
    out.u32(UInt32(names.count))
    out.u32(0)

    var dataOffset: UInt64 = 0
    for (index, entry) in entries.enumerated() {
        out.u64(dataOffset)
        out.u64(UInt64(entry.data.count))
        out.u32(nameOffsets[index])
        out.u32(0x20)
        out.zeros(8)      // reserved
        out.zeros(0x20)   // the entry's SHA-256
        dataOffset += UInt64(entry.data.count)
    }

    out.storage.append(contentsOf: names.storage)
    assert(out.count == tableSize)

    for entry in entries {
        out.storage.append(contentsOf: entry.data)
    }
    return out
}

/// A NUP with one package per entry. Each package's metadata block holds a NACP
/// and, when given, an icon.
func buildNUP(
    packages: [(titleID: UInt64, kind: UInt8, version: UInt32, nacp: [UInt8]?, icon: [UInt8]?)]
) -> Bytes {
    var metaBlocks: [[UInt8]] = []
    for package in packages {
        var block: [UInt8] = []
        if let nacp = package.nacp {
            var record = Bytes()
            record.u16(2)
            record.u16(0)
            record.u32(UInt32(nacp.count))
            block.append(contentsOf: record.storage)
            block.append(contentsOf: nacp)
        }
        if let icon = package.icon {
            var record = Bytes()
            record.u16(3)
            record.u16(0)
            record.u32(UInt32(icon.count))
            block.append(contentsOf: record.storage)
            block.append(contentsOf: icon)
        }
        metaBlocks.append(block)
    }

    let tocHeaderSize = 0x30
    let packageRecordSize = 0x40
    let required = tocHeaderSize + packages.count * packageRecordSize

    var toc = Bytes()
    toc.ascii("TOC")
    toc.u8(1)
    toc.u32(UInt32(packages.count))
    toc.u64(0)                 // directories
    toc.u64(0)                 // files
    toc.u64(UInt64(required))  // name pool offset
    toc.u64(0)                 // name pool size
    toc.u64(0)

    let blob = (0x80 + required + 15) / 16 * 16
    var metaOffset = blob
    var metaOffsets: [Int] = []
    for block in metaBlocks {
        metaOffsets.append(metaOffset)
        metaOffset += block.count
    }
    let fileSize = metaOffset

    for (index, package) in packages.enumerated() {
        toc.u64(package.titleID)
        toc.u32(0xFFFF_FFFF)   // root folder: none
        toc.u32(0xFFFF_FFFF)   // ExeFS folder: none
        toc.u32(0xFFFF_FFFF)   // RomFS folder: none
        toc.u32(package.version)
        toc.u8(package.kind)
        toc.u8(0)
        toc.u16(0)
        toc.u32(0)
        toc.u64(UInt64(metaOffsets[index]))
        toc.u32(UInt32(metaBlocks[index].count))
        toc.zeros(20)
    }

    assert(toc.count == required)
    let digest = sha256(toc.storage)

    var out = Bytes()
    out.ascii("NUP")
    out.u8(1)
    out.u16(0x80)
    out.u16(1)
    out.u64(0x80)
    out.u64(UInt64(toc.count))
    out.storage.append(contentsOf: digest)
    out.u64(UInt64(blob))
    out.u64(UInt64(fileSize))
    out.u32(UInt32(packages.count))
    out.u32(0)
    out.zeros(16)
    out.zeros(32)
    assert(out.count == 0x80)

    out.storage.append(contentsOf: toc.storage)
    out.pad(to: blob)
    for block in metaBlocks {
        out.storage.append(contentsOf: block)
    }
    assert(out.count == fileSize)
    return out
}

/// SHA-256 for the test builders. Independent of the reader under test: it is
/// checked against the standard test vectors in `SHA256Tests`.
func sha256(_ message: [UInt8]) -> [UInt8] {
    let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    func rotate(_ value: UInt32, _ amount: UInt32) -> UInt32 {
        (value >> amount) | (value << (32 - amount))
    }

    var state: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]

    var padded = message
    let bits = UInt64(message.count) &* 8
    padded.append(0x80)
    while padded.count % 64 != 56 { padded.append(0) }
    for shift in (0..<8).reversed() {
        padded.append(UInt8((bits >> (UInt64(shift) * 8)) & 0xff))
    }

    var schedule = [UInt32](repeating: 0, count: 64)
    var offset = 0
    while offset < padded.count {
        for index in 0..<16 {
            let base = offset + index * 4
            schedule[index] = (UInt32(padded[base]) << 24)
                | (UInt32(padded[base + 1]) << 16)
                | (UInt32(padded[base + 2]) << 8)
                | UInt32(padded[base + 3])
        }
        for index in 16..<64 {
            let s0 = rotate(schedule[index - 15], 7) ^ rotate(schedule[index - 15], 18) ^ (schedule[index - 15] >> 3)
            let s1 = rotate(schedule[index - 2], 17) ^ rotate(schedule[index - 2], 19) ^ (schedule[index - 2] >> 10)
            schedule[index] = schedule[index - 16] &+ s0 &+ schedule[index - 7] &+ s1
        }

        var a = state[0], b = state[1], c = state[2], d = state[3]
        var e = state[4], f = state[5], g = state[6], h = state[7]

        for index in 0..<64 {
            let s1 = rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25)
            let choice = (e & f) ^ (~e & g)
            let temp1 = h &+ s1 &+ choice &+ k[index] &+ schedule[index]
            let s0 = rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22)
            let majority = (a & b) ^ (a & c) ^ (b & c)
            h = g; g = f; f = e
            e = d &+ temp1
            d = c; c = b; b = a
            a = temp1 &+ (s0 &+ majority)
        }

        state[0] = state[0] &+ a
        state[1] = state[1] &+ b
        state[2] = state[2] &+ c
        state[3] = state[3] &+ d
        state[4] = state[4] &+ e
        state[5] = state[5] &+ f
        state[6] = state[6] &+ g
        state[7] = state[7] &+ h
        offset += 64
    }

    var digest: [UInt8] = []
    for word in state {
        digest.append(UInt8((word >> 24) & 0xff))
        digest.append(UInt8((word >> 16) & 0xff))
        digest.append(UInt8((word >> 8) & 0xff))
        digest.append(UInt8(word & 0xff))
    }
    return digest
}
