import Foundation
import PeachyCore

/// The C entry points both bridged cores export.
///
/// The signatures are ours, not the upstream project's: a small `peachy_*` shim
/// is added to each core's own source (see `Cores/MeloNX/melonx_peachy.cs` and
/// `Cores/lichii/peachy_lichii.h`). Upstream keeps its own ABI; the shim is the
/// only file PeachyEmu depends on, so an upstream update rarely breaks the app.
public struct HostCoreABI: Sendable {
    public typealias Initialize = @convention(c) () -> Void
    public typealias SetLayer = @convention(c) (UInt, Int32, Int32) -> Void
    public typealias LoadKeys = @convention(c) (UnsafePointer<CChar>?) -> Int32
    public typealias Start = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?, Int32, Float) -> Int32
    public typealias Stop = @convention(c) () -> Void
    public typealias Pause = @convention(c) (Int32) -> Void
    public typealias Button = @convention(c) (Int32, Int32) -> Void
    public typealias Stick = @convention(c) (Int32, Float, Float) -> Void
    public typealias Running = @convention(c) () -> Int32
    public typealias LastError = @convention(c) (UnsafeMutablePointer<CChar>?, Int32) -> Int32

    public let initialize: Initialize
    public let setLayer: SetLayer
    public let loadKeys: LoadKeys
    public let start: Start
    public let stop: Stop
    public let pause: Pause
    public let button: Button
    public let stick: Stick
    public let isRunning: Running
    public let lastError: LastError

    public init(
        initialize: @escaping Initialize,
        setLayer: @escaping SetLayer,
        loadKeys: @escaping LoadKeys,
        start: @escaping Start,
        stop: @escaping Stop,
        pause: @escaping Pause,
        button: @escaping Button,
        stick: @escaping Stick,
        isRunning: @escaping Running,
        lastError: @escaping LastError
    ) {
        self.initialize = initialize
        self.setLayer = setLayer
        self.loadKeys = loadKeys
        self.start = start
        self.stop = stop
        self.pause = pause
        self.button = button
        self.stick = stick
        self.isRunning = isRunning
        self.lastError = lastError
    }

    /// Builds the table from a loaded library. `prefix` is `melonx` or `lichii`,
    /// so both cores export the same names with their own prefix.
    public init(library: NativeLibrary, prefix: String) throws {
        let table = NativeFunctionTable.library(library)

        func require<T>(_ suffix: String, _ type: T.Type) throws -> T {
            let name = "\(prefix)_\(suffix)"
            guard let pointer = table.pointer(name) else {
                throw CoreLoadError.missingSymbol(name)
            }
            return unsafeBitCast(pointer, to: T.self)
        }

        self.initialize = try require("initialize", Initialize.self)
        self.setLayer = try require("set_layer", SetLayer.self)
        self.loadKeys = try require("load_keys", LoadKeys.self)
        self.start = try require("start", Start.self)
        self.stop = try require("stop", Stop.self)
        self.pause = try require("pause", Pause.self)
        self.button = try require("button", Button.self)
        self.stick = try require("stick", Stick.self)
        self.isRunning = try require("is_running", Running.self)
        self.lastError = try require("last_error", LastError.self)
    }
}

/// A core that is an outside project, driven through `HostCoreABI`.
///
/// MeloNX draws into the CAMetalLayer it is given, through its own window layer.
/// It does not hand back a command stream, so `stepFrame` returns no commands:
/// the picture arrives on the layer. A pure-Metal backend fills the same place
/// later, and the app does not change.
@MainActor
public final class HostCore: EmulatorCore {
    public static let identifier = "host"
    public static let displayName = "Host core"
    public static let supportedFamilies: Set<ConsoleFamily> = []

    /// Ryujinx's HID button order, which MeloNX's native gamepad driver reads.
    /// Verify against `Ryujinx.Input.Native` after an upstream update.
    public static let ryujinxButtons: [ControllerButton: Int32] = [
        .a: 0, .b: 1, .x: 2, .y: 3,
        .leftStick: 4, .rightStick: 5,
        .l: 6, .r: 7, .zl: 8, .zr: 9,
        .plus: 10, .minus: 11,
        .dpadLeft: 12, .dpadUp: 13, .dpadRight: 14, .dpadDown: 15,
        .home: 16, .capture: 17,
    ]

    /// yuzu's NpadButton order, which lichii inherits.
    public static let yuzuButtons: [ControllerButton: Int32] = [
        .a: 0, .b: 1, .x: 2, .y: 3,
        .leftStick: 4, .rightStick: 5,
        .l: 6, .r: 7, .zl: 8, .zr: 9,
        .plus: 10, .minus: 11,
        .dpadLeft: 12, .dpadUp: 13, .dpadRight: 14, .dpadDown: 15,
        .home: 20, .capture: 21,
    ]

    public let name: String
    private let abi: HostCoreABI
    private let buttonIDs: [ControllerButton: Int32]
    private var frameIndex: UInt64 = 0
    private var booted = false

    public init(name: String, abi: HostCoreABI, buttonIDs: [ControllerButton: Int32]) {
        self.name = name
        self.abi = abi
        self.buttonIDs = buttonIDs
    }

    /// The native layer pointer the core draws into. Call before `boot`.
    public func attach(layer: UInt, width: Int32, height: Int32) {
        abi.setLayer(layer, width, height)
    }

    public func boot(game: GameEntry, options: CoreOptions) throws {
        guard !booted else { return }

        abi.initialize()

        let keys = game.fileURL.deletingLastPathComponent()
            .appendingPathComponent("prod.keys")
        _ = keys.path.withCString { keysPath in
            abi.loadKeys(keysPath)
        }

        let dataDirectory = game.fileURL.deletingLastPathComponent().path
        let scale = Float(options.renderScale)
        let status = game.fileURL.path.withCString { gamePath in
            dataDirectory.withCString { dataPath in
                abi.start(gamePath, dataPath, options.docked ? 1 : 0, scale)
            }
        }

        if status != 0 {
            throw CoreLoadError.startFailed(lastErrorText())
        }
        booted = true
    }

    public func stepFrame() throws -> FrameResult {
        frameIndex += 1
        // The core presents on its own thread; there is nothing to encode here.
        return FrameResult(commands: [], frameIndex: frameIndex)
    }

    public func feed(input: ControllerState) {
        for (button, id) in buttonIDs {
            abi.button(id, input.buttons.contains(button) ? 1 : 0)
        }
        abi.stick(0, input.leftStick.x, input.leftStick.y)
        abi.stick(1, input.rightStick.x, input.rightStick.y)
    }

    public func shutdown() {
        guard booted else { return }
        abi.stop()
        booted = false
        frameIndex = 0
    }

    public var isRunning: Bool {
        abi.isRunning() != 0
    }

    private func lastErrorText() -> String {
        var buffer = [CChar](repeating: 0, count: 512)
        let written = buffer.withUnsafeMutableBufferPointer { pointer in
            abi.lastError(pointer.baseAddress, Int32(pointer.count))
        }
        guard written > 0 else { return "no reason given" }
        return stringFromBuffer(&buffer)
    }
}

/// The two cores PeachyEmu knows how to load, and where their frameworks live.
@MainActor
public enum CoreFactory {
    public static let meloNXFramework = "PeachyMeloNX"
    public static let lichiiFramework = "PeachyLichii"

    /// dlclose after a successful open would free function pointers still in use,
    /// so the handles stay open for the life of the app.
    private static var retainedLibraries: [NativeLibrary] = []

    /// Opens MeloNX. Returns nil when its framework is not in the bundle.
    public static func meloNX() -> HostCore? {
        guard let library = NativeLibrary.firstAvailable(
            candidates: CoreLibrarySearch.allPaths(frameworkName: meloNXFramework)
        ) else { return nil }
        guard let abi = try? HostCoreABI(library: library, prefix: "melonx") else { return nil }

        retainedLibraries.append(library)
        return HostCore(name: "MeloNX", abi: abi, buttonIDs: HostCore.ryujinxButtons)
    }

    /// Opens lichii. Returns nil when its framework is not in the bundle.
    public static func lichii() -> HostCore? {
        guard let library = NativeLibrary.firstAvailable(
            candidates: CoreLibrarySearch.allPaths(frameworkName: lichiiFramework)
        ) else { return nil }
        guard let abi = try? HostCoreABI(library: library, prefix: "lichii") else { return nil }

        retainedLibraries.append(library)
        return HostCore(name: "lichii", abi: abi, buttonIDs: HostCore.yuzuButtons)
    }

    /// Builds a descriptor per core that is present. Each descriptor makes a new
    /// core, because one core plays one game at a time.
    public static func descriptors() -> [CoreDescriptor] {
        var result: [CoreDescriptor] = []

        if let library = NativeLibrary.firstAvailable(
            candidates: CoreLibrarySearch.allPaths(frameworkName: meloNXFramework)
        ), let abi = try? HostCoreABI(library: library, prefix: "melonx") {
            retainedLibraries.append(library)
            result.append(CoreDescriptor(
                identifier: "melonx",
                displayName: "MeloNX (Ryujinx)",
                families: [.switchOne],
                make: { HostCore(name: "MeloNX", abi: abi, buttonIDs: HostCore.ryujinxButtons) }
            ))
        }

        if let library = NativeLibrary.firstAvailable(
            candidates: CoreLibrarySearch.allPaths(frameworkName: lichiiFramework)
        ), let abi = try? HostCoreABI(library: library, prefix: "lichii") {
            retainedLibraries.append(library)
            result.append(CoreDescriptor(
                identifier: "lichii",
                displayName: "lichii",
                families: [.switchTwo],
                make: { HostCore(name: "lichii", abi: abi, buttonIDs: HostCore.yuzuButtons) }
            ))
        }

        return result
    }

    /// Registers every core that is present. The app opens either way.
    @discardableResult
    public static func registerAvailableCores() -> [String] {
        let found = descriptors()
        for descriptor in found {
            CoreRegistry.shared.register(descriptor)
        }
        return found.map(\.identifier)
    }
}
