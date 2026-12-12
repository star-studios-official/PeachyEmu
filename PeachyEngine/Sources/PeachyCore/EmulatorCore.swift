import Foundation

public enum CoreError: Error, LocalizedError, Equatable {
    case noCoreForFamily(ConsoleFamily)
    case gameMissing(String)
    case unsupportedContainer(String)
    case notImplemented(String)
    case coreFailure(String)

    public var errorDescription: String? {
        switch self {
        case .noCoreForFamily(let family):
            "No emulator core is installed for \(family.displayName)."
        case .gameMissing(let name):
            "The game file \(name) is not readable any more."
        case .unsupportedContainer(let name):
            "PeachyEmu cannot read \(name)."
        case .notImplemented(let what):
            "\(what) is not implemented yet."
        case .coreFailure(let message):
            message
        }
    }
}

/// A CPU and system-service emulator for one console generation.
///
/// PeachyEmu ships no implementation of this protocol. A real core is a large
/// separate project: Ryujinx (C#, MIT) for Switch 1, Eglantine (C++, MIT) for
/// Switch 2. Both must first be built as an iOS framework, then wrapped by a
/// small adapter of about a hundred lines that implements the four methods
/// below and forwards `FrameResult.commands`.
@MainActor
public protocol EmulatorCore: AnyObject {
    static var identifier: String { get }
    static var displayName: String { get }
    static var supportedFamilies: Set<ConsoleFamily> { get }

    func boot(game: GameEntry, options: CoreOptions) throws
    func stepFrame() throws -> FrameResult
    func feed(input: ControllerState)
    func shutdown()
}

/// The buttons a game can read. Values are analogue, 0 to 1 for a trigger,
/// -1 to 1 for a stick axis, so one type serves touch, a controller and a
/// recorded replay.
public struct ControllerState: Sendable, Hashable {
    public var leftStick: (x: Float, y: Float)
    public var rightStick: (x: Float, y: Float)
    public var buttons: Set<ControllerButton>

    public init(
        leftStick: (x: Float, y: Float) = (0, 0),
        rightStick: (x: Float, y: Float) = (0, 0),
        buttons: Set<ControllerButton> = []
    ) {
        self.leftStick = leftStick
        self.rightStick = rightStick
        self.buttons = buttons
    }

    public static let neutral = ControllerState()

    public func hash(into hasher: inout Hasher) {
        hasher.combine(leftStick.x)
        hasher.combine(leftStick.y)
        hasher.combine(rightStick.x)
        hasher.combine(rightStick.y)
        hasher.combine(buttons)
    }

    public static func == (lhs: ControllerState, rhs: ControllerState) -> Bool {
        lhs.leftStick == rhs.leftStick
            && lhs.rightStick == rhs.rightStick
            && lhs.buttons == rhs.buttons
    }
}

public enum ControllerButton: String, Sendable, CaseIterable, Hashable {
    case a, b, x, y
    case dpadUp, dpadDown, dpadLeft, dpadRight
    case l, r, zl, zr
    case plus, minus, home, capture
    case leftStick, rightStick
}

/// How an app names a core it can build.
public struct CoreDescriptor: Sendable {
    public let identifier: String
    public let displayName: String
    public let families: Set<ConsoleFamily>
    public let make: @MainActor @Sendable () -> any EmulatorCore

    public init(
        identifier: String,
        displayName: String,
        families: Set<ConsoleFamily>,
        make: @escaping @MainActor @Sendable () -> any EmulatorCore
    ) {
        self.identifier = identifier
        self.displayName = displayName
        self.families = families
        self.make = make
    }
}

/// The list of cores that were linked into the app. Empty until a real core is
/// added; the UI reads it to say which consoles can start a game.
@MainActor
public final class CoreRegistry {
    public static let shared = CoreRegistry()

    private var descriptors: [CoreDescriptor] = []

    public init() {}

    public var all: [CoreDescriptor] { descriptors }

    public func register(_ descriptor: CoreDescriptor) {
        guard !descriptors.contains(where: { $0.identifier == descriptor.identifier }) else { return }
        descriptors.append(descriptor)
    }

    public func cores(for family: ConsoleFamily) -> [CoreDescriptor] {
        descriptors.filter { $0.families.contains(family) }
    }

    public func hasCore(for family: ConsoleFamily) -> Bool {
        !cores(for: family).isEmpty
    }

    public func makeCore(for family: ConsoleFamily) -> (any EmulatorCore)? {
        cores(for: family).first.map { $0.make() }
    }
}
