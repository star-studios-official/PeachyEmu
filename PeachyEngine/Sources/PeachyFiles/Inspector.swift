import Foundation
import PeachyCore

/// What a quick look at a game file found, before any core runs.
public struct ImportedGame: Sendable {
    public let container: ContainerFormat
    public let family: ConsoleFamily
    public let titleID: String?
    public let titleName: String
    public let fileSize: Int64
    public let iconData: Data?
    /// Human-readable lines for the game's detail screen.
    public let facts: [String]

    public init(
        container: ContainerFormat,
        family: ConsoleFamily,
        titleID: String?,
        titleName: String,
        fileSize: Int64,
        iconData: Data?,
        facts: [String]
    ) {
        self.container = container
        self.family = family
        self.titleID = titleID
        self.titleName = titleName
        self.fileSize = fileSize
        self.iconData = iconData
        self.facts = facts
    }

    public func entry(for url: URL) -> GameEntry {
        GameEntry(
            titleName: titleName,
            titleID: titleID,
            format: container,
            family: family,
            fileURL: url,
            fileSize: fileSize,
            iconData: iconData
        )
    }
}

public enum GameImporter {
    /// Reads the header of a game file and describes it. The file is opened, its
    /// header read and the handle closed; nothing is copied or decrypted.
    public static func inspect(url: URL, keys: GameKeys = .empty) throws -> ImportedGame {
        let source = try FileSource(url: url)
        defer { source.close() }

        let name = url.lastPathComponent
        let suffix = url.pathExtension.lowercased()

        if suffix == "nsz" || suffix == "xcz" {
            throw ContainerError.unsupported(
                "\(name) is a compressed \(suffix.uppercased()). Turn it back into an \(suffix == "nsz" ? "NSP" : "XCI") first."
            )
        }

        switch try detect(source) {
        case .nsp:
            return try inspectNSP(source, url: url, keys: keys)
        case .xci:
            return try inspectXCI(source, url: url, keys: keys)
        case .nup:
            return try inspectNUP(source, url: url)
        case nil:
            throw ContainerError.notAContainer(name)
        }
    }

    public static func detect(_ source: FileSource) throws -> ContainerFormat? {
        if source.size >= 4 {
            let head = try source.read(at: 0, count: 4)
            if String(decoding: head, as: UTF8.self) == "PFS0" { return .nsp }
            if String(decoding: head.prefix(3), as: UTF8.self) == "NUP" { return .nup }
        }
        if try XCIReader.hasCardHeader(source) { return .xci }
        return nil
    }

    // MARK: - Formats

    private static func inspectNSP(_ source: FileSource, url: URL, keys: GameKeys) throws -> ImportedGame {
        let package = try PFS0Reader.read(source)
        var facts = [
            "\(package.entries.count) files, \(package.ncaNames.count) NCA",
            "Ticket: \(package.hasTicket ? "present" : "missing")",
        ]
        if let program = package.likelyProgramNCA {
            facts.append("Program NCA: \(program.name.prefix(16))…, \(byteText(program.size))")
        }
        if keys.isEmpty {
            facts.append("No prod.keys loaded, so the game name stays the file name.")
        }
        facts.append("The game name and icon sit inside an encrypted NCA and are not read yet.")

        return ImportedGame(
            container: .nsp,
            family: .switchOne,
            titleID: titleIDFromName(url.lastPathComponent),
            titleName: displayName(from: url),
            fileSize: source.size,
            iconData: nil,
            facts: facts
        )
    }

    private static func inspectXCI(_ source: FileSource, url: URL, keys: GameKeys) throws -> ImportedGame {
        let image = try XCIReader.read(source)
        let secureCount = image.secure?.entries.count ?? 0
        var facts = [
            "Card header at 0x100, root partition at 0x\(String(image.rootHeaderOffset, radix: 16))",
            "Sections: \(image.sections.keys.sorted().joined(separator: ", "))",
            "Secure partition: \(secureCount) files, \(image.ncaEntries.count) NCA",
        ]
        if !keys.isEmpty {
            facts.append("Keys loaded, but NCA decryption is not part of this build.")
        }
        facts.append("The card header itself needs your header_key; the listing above is the clear-text partition table.")

        return ImportedGame(
            container: .xci,
            family: .switchOne,
            titleID: titleIDFromName(url.lastPathComponent),
            titleName: displayName(from: url),
            fileSize: source.size,
            iconData: nil,
            facts: facts
        )
    }

    private static func inspectNUP(_ source: FileSource, url: URL) throws -> ImportedGame {
        let image = try NUPReader.read(source)
        let application = image.applicationPackage

        var facts = [
            "NUP format version \(image.formatVersion)",
            "\(image.packages.count) packages, \(image.fileNames.count) files",
        ]
        for package in image.packages {
            var line = "\(package.kind.rawValue): \(package.titleID)"
            if package.kind == .update { line += ", version \(package.version)" }
            if let control = package.control { line += " — \(control.name)" }
            facts.append(line)
        }
        if image.basePackage == nil {
            facts.append("No base game: the update carries the whole game.")
        }

        let control = application?.control
        return ImportedGame(
            container: .nup,
            family: .switchTwo,
            titleID: application.map { $0.titleID } ?? titleIDFromName(url.lastPathComponent),
            titleName: control?.name.isEmpty == false ? control!.name : displayName(from: url),
            fileSize: source.size,
            iconData: application?.iconData,
            facts: facts
        )
    }

    // MARK: - Names

    /// The 16 hex digits in a dump's file name, as tools write them:
    /// `Game [010015100B514000][v0].nsp`.
    public static func titleIDFromName(_ name: String) -> String? {
        let scalars = Array(name.unicodeScalars)
        var index = 0
        while index + 16 <= scalars.count {
            let window = scalars[index..<(index + 16)]
            let isHex = window.allSatisfy { scalar in
                (scalar.value >= 0x30 && scalar.value <= 0x39)
                    || (scalar.value >= 0x41 && scalar.value <= 0x46)
                    || (scalar.value >= 0x61 && scalar.value <= 0x66)
            }
            if isHex {
                // Prefer a run that is not part of a longer hex string.
                let beforeIsHex = index > 0 && isHexScalar(scalars[index - 1])
                let afterIsHex = index + 16 < scalars.count && isHexScalar(scalars[index + 16])
                if !beforeIsHex, !afterIsHex {
                    return String(String.UnicodeScalarView(window)).uppercased()
                }
            }
            index += 1
        }
        return nil
    }

    private static func isHexScalar(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value >= 0x30 && scalar.value <= 0x39)
            || (scalar.value >= 0x41 && scalar.value <= 0x46)
            || (scalar.value >= 0x61 && scalar.value <= 0x66)
    }

    /// The part of the file name before the first bracket, without the extension.
    public static func displayName(from url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        if let bracket = stem.firstIndex(of: "[") {
            let trimmed = stem[stem.startIndex..<bracket].trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
        }
        return stem
    }

    static func byteText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
