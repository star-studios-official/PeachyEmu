import SwiftUI
import UIKit
import PeachyRenderer
import PeachyCore

/// The play screen: the Metal surface, the game's picture, and the overlay.
///
/// The session is made once, when the screen opens. If a core is installed for
/// this console, it boots and its picture arrives on the surface. If there is
/// none, the surface shows the test frame and the overlay says so.
struct PlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @Environment(GamepadManager.self) private var pads

    let game: GameEntry

    @State private var session: EmulationSession?
    @State private var status = "Starting Metal…"
    @State private var failed = false

    var body: some View {
        ZStack {
            MetalSurfaceRepresentable(session: session) { message in
                status = message
                failed = true
            }
            .ignoresSafeArea()

            VStack {
                HStack(alignment: .top) {
                    Button {
                        dismiss()
                    } label: {
                        Label("Close", systemImage: "xmark")
                            .labelStyle(.iconOnly)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(game.titleName)
                            .font(.caption.bold())
                        Text(status)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if let pads = pads.connectedName as String? {
                            Label(pads, systemImage: "gamecontroller")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
                .padding()

                Spacer()

                if session == nil || !(session?.isRunning ?? false) {
                    VStack(spacing: 4) {
                        Text(failed ? "No core is running" : "Metal renderer test frame")
                            .font(.caption.bold())
                        Text(failed
                             ? "The overlay says why. A triangle here means the GPU path works."
                             : "No emulator core is running. A triangle here means the GPU path works.")
                            .font(.caption2)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.bottom, 24)
                }
            }
            .foregroundStyle(.white)
        }
        .statusBarHidden()
        .onAppear(perform: start)
        .onDisappear {
            session?.stop()
            pads.inputHandler = nil
        }
        .onChange(of: pads.menuTick) {
            // B closes the player, as on a console.
            if pads.lastMenu == .back {
                dismiss()
            }
        }
    }

    private func start() {
        guard session == nil else { return }

        guard let made = model.makeSession(for: game) else {
            status = "No core is installed for \(game.family.displayName)"
            failed = true
            return
        }

        session = made
        pads.inputHandler = { [weak made] input in
            made?.feed(input)
        }
        status = "Metal · no MoltenVK"
    }
}

/// Hosts the Metal view. It boots the session once the view exists, because the
/// core needs the layer pointer and the drawable size.
private struct MetalSurfaceRepresentable: UIViewRepresentable {
    let session: EmulationSession?
    let onError: (String) -> Void

    func makeUIView(context: Context) -> MetalSurfaceView {
        let view = MetalSurfaceView()
        view.configure()

        if let error = view.configurationError {
            onError(error.localizedDescription)
        }

        if let session {
            session.attach(to: view)
            session.boot()
            if case .failed(let reason) = session.phase {
                onError(reason)
            }
        }

        view.start()
        return view
    }

    func updateUIView(_ uiView: MetalSurfaceView, context: Context) {}

    static func dismantleUIView(_ uiView: MetalSurfaceView, coordinator: ()) {
        uiView.stop()
    }
}
