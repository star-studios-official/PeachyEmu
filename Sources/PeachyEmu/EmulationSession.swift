import Foundation
import Observation
import PeachyCore
import PeachyCores
import PeachyRenderer

/// One game running on one core.
///
/// It owns the core, boots it, asks it for each frame, and sends it the
/// controller. The player screen and the Metal surface both talk to this, not to
/// the core, so the core's own shape stays out of the views.
@MainActor
@Observable
final class EmulationSession: FrameSource {
    enum Phase: Equatable {
        case idle
        case booting
        case running
        case stopped
        case failed(String)
    }

    let game: GameEntry
    let coreIdentifier: String
    let coreName: String
    /// The settings the game boots with, fixed when the session is made.
    let options: CoreOptions

    private(set) var phase: Phase = .idle
    private(set) var frames: UInt64 = 0

    private let core: any EmulatorCore
    private weak var surface: MetalSurfaceView?

    init(
        game: GameEntry,
        core: any EmulatorCore,
        coreIdentifier: String,
        coreName: String,
        options: CoreOptions
    ) {
        self.game = game
        self.core = core
        self.coreIdentifier = coreIdentifier
        self.coreName = coreName
        self.options = options
    }

    /// A core draws into the layer itself when it has one: MeloNX and lichii
    /// own their window. A core that hands back commands does not need this.
    func attach(to surface: MetalSurfaceView) {
        self.surface = surface
        surface.frameSource = self

        if let host = core as? HostCore {
            let size = surface.drawableSize
            host.attach(layer: surface.layerPointer, width: Int32(size.width), height: Int32(size.height))
        }
    }

    var isRunning: Bool {
        phase == .running
    }

    var message: String {
        switch phase {
        case .idle: "Ready"
        case .booting: "Booting \(game.titleName)…"
        case .running: "\(coreName) · frame \(frames)"
        case .stopped: "Stopped"
        case .failed(let reason): reason
        }
    }

    func boot() {
        guard phase == .idle else { return }
        phase = .booting

        do {
            try core.boot(game: game, options: options)
            phase = .running
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// The next frame's commands. A core that draws into the layer returns none,
    /// and the surface then keeps the layer's own picture.
    func nextFrame() throws -> [GPUCommand] {
        guard phase == .running else { return [] }
        let result = try core.stepFrame()
        frames = result.frameIndex
        return result.commands
    }

    func feed(_ input: ControllerState) {
        guard phase == .running else { return }
        core.feed(input: input)
    }

    func stop() {
        guard phase == .running || phase == .booting else { return }
        core.shutdown()
        phase = .stopped
        surface?.frameSource = nil
    }
}
