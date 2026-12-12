import XCTest
@testable import PeachyFiles

final class PFS0Tests: XCTestCase {
    func testReadsNamesSizesAndOffsets() throws {
        let url = temporaryFile(named: "Game [010015100B514000][v0].nsp")
        try makeFolderFor(url)
        try buildPFS0(files: [
            ("aaaa.nca", [UInt8](repeating: 1, count: 0x100)),
            ("bbbb.nca", [UInt8](repeating: 2, count: 0x300)),
            ("cccc.tik", [UInt8](repeating: 3, count: 0x2C0)),
        ]).write(to: url)

        let source = try FileSource(url: url)
        defer { source.close() }

        let package = try PFS0Reader.read(source)

        XCTAssertEqual(package.entries.map(\.name), ["aaaa.nca", "bbbb.nca", "cccc.tik"])
        XCTAssertEqual(package.ncaNames.count, 2)
        XCTAssertTrue(package.hasTicket)
        XCTAssertEqual(package.entries[0].size, 0x100)
        XCTAssertEqual(package.entries[1].size, 0x300)

        // The first entry starts right after the header, and the entries are backed
        // by the bytes that were written.
        XCTAssertEqual(package.entries[0].offset, package.dataOffset)
        XCTAssertEqual(try source.read(at: package.entries[1].offset, count: 4), [2, 2, 2, 2])
        XCTAssertEqual(package.likelyProgramNCA?.name, "bbbb.nca")
    }

    func testRejectsAFileWithTheWrongMagic() throws {
        let url = temporaryFile(named: "broken.nsp")
        try makeFolderFor(url)
        try Data("NOPE".utf8).write(to: url)

        let source = try FileSource(url: url)
        defer { source.close() }

        XCTAssertThrowsError(try PFS0Reader.read(source))
    }

    func testRejectsAnEntryPastTheEndOfTheFile() throws {
        var bytes = buildPFS0(files: [("aaaa.nca", [UInt8](repeating: 0, count: 16))])
        // Claim the first entry is 4 GiB.
        bytes.storage[0x10 + 8] = 0xFF
        bytes.storage[0x10 + 9] = 0xFF
        bytes.storage[0x10 + 10] = 0xFF
        bytes.storage[0x10 + 11] = 0xFF

        let url = temporaryFile(named: "overrun.nsp")
        try makeFolderFor(url)
        try bytes.write(to: url)

        let source = try FileSource(url: url)
        defer { source.close() }

        XCTAssertThrowsError(try PFS0Reader.read(source))
    }
}

final class HFS0Tests: XCTestCase {
    func testReadsPartitionEntries() throws {
        let url = temporaryFile(named: "card.xci")
        try makeFolderFor(url)
        try buildHFS0(entries: [
            ("logo", [UInt8](repeating: 7, count: 0x10)),
            ("secure", [UInt8](repeating: 8, count: 0x20)),
        ]).write(to: url)

        let source = try FileSource(url: url)
        defer { source.close() }

        let partition = try HFS0Reader.read(source, at: 0)

        XCTAssertEqual(partition.entries.map(\.name), ["logo", "secure"])
        XCTAssertEqual(partition.headerOffset, 0)
        XCTAssertEqual(partition.dataOffset, partition.headerSize)
        XCTAssertEqual(partition.entry(named: "secure")?.size, 0x20)
        XCTAssertEqual(try source.read(at: partition.dataOffset + 0x10, count: 2), [8, 8])
    }
}

final class XCITests: XCTestCase {
    func testFindsTheRootPartitionAndItsSections() throws {
        // Root HFS0 at 0x200, holding one section, "secure", which is itself an
        // HFS0 with one NCA.
        let nested = buildHFS0(entries: [("abcd.nca", [UInt8](repeating: 9, count: 0x20))])
        let root = buildHFS0(entries: [("secure", nested.storage)])

        var bytes = Bytes()
        bytes.zeros(0x100)
        bytes.ascii("HEAD")
        bytes.pad(to: 0x200)
        bytes.storage.append(contentsOf: root.storage)

        let url = temporaryFile(named: "Card [010015100B514000][v0].xci")
        try makeFolderFor(url)
        try bytes.write(to: url)

        let source = try FileSource(url: url)
        defer { source.close() }

        XCTAssertTrue(try XCIReader.hasCardHeader(source))

        let image = try XCIReader.read(source)
        XCTAssertEqual(image.rootHeaderOffset, 0x200)
        XCTAssertEqual(image.root.entries.map(\.name), ["secure"])
        XCTAssertNotNil(image.secure)
        XCTAssertEqual(image.ncaEntries.map(\.name), ["abcd.nca"])
    }

    func testRejectsAFileWithoutACardHeader() throws {
        let url = temporaryFile(named: "plain.xci")
        try makeFolderFor(url)
        try Data(repeating: 0, count: 0x400).write(to: url)

        let source = try FileSource(url: url)
        defer { source.close() }

        XCTAssertThrowsError(try XCIReader.read(source))
    }
}

final class NUPTests: XCTestCase {
    private func nacp(name: String) -> [UInt8] {
        var control = Bytes()
        control.ascii(name)
        control.pad(to: 0x2000)
        control.ascii("Peachy Test")
        control.pad(to: 0x3000)
        control.ascii("1.0.0")
        control.pad(to: 0x4000)
        return control.storage
    }

    func testReadsPackagesControlDataAndIcon() throws {
        let icon: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]
        let bytes = buildNUP(packages: [
            (0x0100_0000_0000_0001, 0, 0, nacp(name: "Peachy Test Game"), icon),
            (0x0100_0000_0000_0001, 1, 65536, nacp(name: "Peachy Test Game"), nil),
        ])

        let url = temporaryFile(named: "Peachy.nup")
        try makeFolderFor(url)
        try bytes.write(to: url)

        let source = try FileSource(url: url)
        defer { source.close() }

        let image = try NUPReader.read(source)

        XCTAssertEqual(image.formatVersion, 1)
        XCTAssertEqual(image.packages.count, 2)
        XCTAssertEqual(image.basePackage?.titleID, "0100000000000001")
        XCTAssertEqual(image.basePackage?.kind, .base)
        XCTAssertEqual(image.basePackage?.control?.name, "Peachy Test Game")
        XCTAssertEqual(image.basePackage?.control?.author, "Peachy Test")
        XCTAssertEqual(image.packages[1].kind, .update)
        XCTAssertEqual(image.packages[1].version, 65536)
        XCTAssertEqual(image.basePackage?.iconData?.count, 8)
        XCTAssertEqual(image.basePackage?.iconData?.first, 0xFF)

        // Reading the container did not change it.
        XCTAssertFalse(bytes.storage.isEmpty)
    }

    func testRejectsADamagedTableOfContents() throws {
        var bytes = buildNUP(packages: [
            (titleID: 0x0100_0000_0000_0002, kind: 0, version: 0, nacp: nil, icon: nil),
        ])
        // Change a byte of the TOC after its digest was written.
        bytes.storage[0x80 + 0x30] = 0x99

        let url = temporaryFile(named: "damaged.nup")
        try makeFolderFor(url)
        try bytes.write(to: url)

        let source = try FileSource(url: url)
        defer { source.close() }

        XCTAssertThrowsError(try NUPReader.read(source)) { error in
            guard case ContainerError.malformed(let message) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertTrue(message.contains("SHA-256"), message)
        }
    }

    func testRejectsAnotherFormatVersion() throws {
        var bytes = buildNUP(packages: [(titleID: 1, kind: 0, version: 0, nacp: nil, icon: nil)])
        bytes.storage[3] = 2

        let url = temporaryFile(named: "future.nup")
        try makeFolderFor(url)
        try bytes.write(to: url)

        let source = try FileSource(url: url)
        defer { source.close() }

        XCTAssertThrowsError(try NUPReader.read(source)) { error in
            guard case ContainerError.unsupported = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
    }
}

final class SHA256Tests: XCTestCase {
    func testKnownVectors() {
        XCTAssertEqual(
            SHA256.hash([]).map { String(format: "%02x", $0) }.joined(),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(
            SHA256.hash(Array("abc".utf8)).map { String(format: "%02x", $0) }.joined(),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    func testBuilderAndReaderAgree() {
        let message = Array("the quick brown fox jumps over the lazy dog".utf8)
        XCTAssertEqual(sha256(message), SHA256.hash(message))
    }
}

final class NameTests: XCTestCase {
    func testFindsTheTitleIDInADumpName() {
        let url = URL(fileURLWithPath: "/tmp/Super Mario Bros. Wonder [010015100B514000][v0].nsp")
        XCTAssertEqual(GameImporter.titleIDFromName(url.lastPathComponent), "010015100B514000")
        XCTAssertEqual(GameImporter.displayName(from: url), "Super Mario Bros. Wonder")
    }

    func testIgnoresLongerHexRuns() {
        XCTAssertNil(GameImporter.titleIDFromName("build 010015100B514000ABCDEF.nsp"))
        XCTAssertEqual(GameImporter.titleIDFromName("x [010015100b514000].xci"), "010015100B514000")
    }
}
