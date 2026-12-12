import Foundation

/// The two console generations PeachyEmu targets.
public enum ConsoleFamily: String, Codable, Sendable, CaseIterable, Identifiable {
    case switchOne
    case switchTwo

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .switchOne: "Switch 1"
        case .switchTwo: "Switch 2"
        }
    }

    public var shortName: String {
        switch self {
        case .switchOne: "NX"
        case .switchTwo: "NX2"
        }
    }
}

/// A game file format that PeachyEmu can open.
public enum ContainerFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case nsp
    case xci
    case nup

    public var id: String { rawValue }

    public var displayName: String { rawValue.uppercased() }

    /// The formats this build reads. `.nsz` and `.xcz` are compressed NSP and
    /// XCI files; they are recognised and named, but not unpacked yet.
    public static let readable: [ContainerFormat] = [.nsp, .xci, .nup]
}

/// One imported game. This is a library record, not a loaded program: the game
/// data stays in the user's own file.
public struct GameEntry: Identifiable, Codable, Sendable, Hashable {
    public var id: UUID
    public var titleName: String
    /// 16 hexadecimal digits, when it is known.
    public var titleID: String?
    public var format: ContainerFormat
    public var family: ConsoleFamily
    public var fileURL: URL
    public var fileSize: Int64
    public var addedAt: Date
    /// A JPEG or PNG icon, for NUP files only. Empty for NSP and XCI, whose
    /// icons sit inside an encrypted NCA.
    public var iconData: Data?

    public init(
        id: UUID = UUID(),
        titleName: String,
        titleID: String? = nil,
        format: ContainerFormat,
        family: ConsoleFamily,
        fileURL: URL,
        fileSize: Int64,
        addedAt: Date = Date(),
        iconData: Data? = nil
    ) {
        self.id = id
        self.titleName = titleName
        self.titleID = titleID
        self.format = format
        self.family = family
        self.fileURL = fileURL
        self.fileSize = fileSize
        self.addedAt = addedAt
        self.iconData = iconData
    }
}

/// Choices a core gets when it boots a game.
public struct CoreOptions: Codable, Sendable, Hashable {
    public enum PictureMode: String, Codable, Sendable, CaseIterable {
        case fit
        case fill
        case stretch
    }

    /// Docked (television) mode gives the game more pixels and more clocks.
    public var docked: Bool
    public var renderScale: Double
    public var pictureMode: PictureMode
    public var frameCap: Int
    public var vsync: Bool

    public init(
        docked: Bool = false,
        renderScale: Double = 1.0,
        pictureMode: PictureMode = .fit,
        frameCap: Int = 60,
        vsync: Bool = true
    ) {
        self.docked = docked
        self.renderScale = renderScale
        self.pictureMode = pictureMode
        self.frameCap = frameCap
        self.vsync = vsync
    }
}
