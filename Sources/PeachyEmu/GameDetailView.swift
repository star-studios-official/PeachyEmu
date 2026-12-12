import SwiftUI
import UIKit
import PeachyCore

struct GameDetailView: View {
    @Environment(AppModel.self) private var model
    let game: GameEntry

    @State private var facts: [String] = []
    @State private var playing = false

    private var hasCore: Bool {
        CoreRegistry.shared.hasCore(for: game.family)
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    icon
                    VStack(alignment: .leading, spacing: 4) {
                        Text(game.titleName).font(.title3.bold())
                        Text("\(game.format.displayName) · \(game.family.displayName)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 8)
            }

            Section {
                Button {
                    playing = true
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!hasCore)
            } footer: {
                if !hasCore {
                    Text("""
                    No emulator core is installed for \(game.family.displayName). \
                    The app shell, the file readers and the Metal renderer are \
                    ready; the CPU and system-service core is the part that is \
                    still to be built. The Play button starts working when a core \
                    registers itself in CoreRegistry.
                    """)
                }
            }

            Section("This file") {
                ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                    Text(fact)
                        .font(.footnote.monospaced())
                }
            }

            Section("Where") {
                Text(game.fileURL.path)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }

            Section {
                Button("Remove from library", role: .destructive) {
                    model.remove(game)
                }
            }
        }
        .navigationTitle(game.titleName)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            facts = model.facts(for: game)
        }
        .fullScreenCover(isPresented: $playing) {
            PlayerView(game: game)
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let data = game.iconData, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.orange.opacity(0.2))
                .frame(width: 64, height: 64)
                .overlay { Image(systemName: "cpu").font(.title2).foregroundStyle(.orange) }
        }
    }
}
