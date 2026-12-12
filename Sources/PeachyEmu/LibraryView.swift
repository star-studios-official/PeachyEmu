import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PeachyCore

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(GamepadManager.self) private var pads

    @State private var importing = false
    @State private var showingSettings = false
    @State private var selection: GameEntry?
    /// The row a controller is on. Touch sets it too, so the marker moves with
    /// whichever input the player used last.
    @State private var highlighted: UUID?

    var body: some View {
        NavigationStack {
            Group {
                if model.games.isEmpty {
                    emptyState
                } else {
                    gameList
                }
            }
            .navigationTitle("PeachyEmu")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "key.horizontal")
                    }
                    .accessibilityLabel("Keys and settings")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        importing = true
                    } label: {
                        if model.isImporting {
                            ProgressView()
                        } else {
                            Image(systemName: "plus")
                        }
                    }
                    .disabled(model.isImporting)
                    .accessibilityLabel("Add a game")
                }
            }
            .fileImporter(
                isPresented: $importing,
                allowedContentTypes: [.item],
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    for url in urls {
                        model.importGame(at: url)
                    }
                case .failure(let error):
                    model.lastError = error.localizedDescription
                }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            .onChange(of: pads.menuTick) {
                handleMenu()
            }
            .onAppear {
                highlighted = highlighted ?? model.games.first?.id
            }
            .alert(
                "Something went wrong",
                isPresented: Binding(
                    get: { model.lastError != nil },
                    set: { if !$0 { model.lastError = nil } }
                ),
                actions: {
                    Button("OK", role: .cancel) { model.lastError = nil }
                },
                message: {
                    Text(model.lastError ?? "")
                }
            )
        }
    }

    private var gameList: some View {
        List {
            Section {
                ForEach(model.games) { game in
                    Button {
                        highlighted = game.id
                        selection = game
                    } label: {
                        GameRow(game: game, isHighlighted: highlighted == game.id)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    for index in offsets {
                        model.remove(model.games[index])
                    }
                }
            } footer: {
                Text("Games run from your own files. PeachyEmu has no games, no keys and no firmware.")
            }
        }
        .navigationDestination(item: $selection) { game in
            GameDetailView(game: game)
        }
    }

    /// One command per press from the controller, so the menu moves at the
    /// speed the player pushes, not at the speed of the frame loop.
    private func handleMenu() {
        guard let command = pads.lastMenu else { return }

        if showingSettings, command == .back {
            showingSettings = false
            return
        }

        switch command {
        case .down, .up:
            guard !model.games.isEmpty else { return }
            let current = model.games.firstIndex { $0.id == highlighted }
            let next: Int

            switch (command, current) {
            case (.down, let index?): next = min(index + 1, model.games.count - 1)
            case (.up, let index?): next = max(index - 1, 0)
            case (.down, nil): next = 0
            case (.up, nil): next = model.games.count - 1
            default: return
            }

            highlighted = model.games[next].id

        case .select:
            if let id = highlighted, let game = model.games.first(where: { $0.id == id }) {
                selection = game
            }

        case .left:
            showingSettings = true

        case .right:
            importing = true

        case .back:
            selection = nil
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No games yet", systemImage: "gamecontroller")
        } description: {
            Text("Add an NSP, XCI or NUP file that you made from your own game.")
        } actions: {
            Button("Add a game") { importing = true }
                .buttonStyle(.borderedProminent)
        }
    }
}

private struct GameRow: View {
    let game: GameEntry
    var isHighlighted = false

    var body: some View {
        HStack(spacing: 12) {
            icon

            VStack(alignment: .leading, spacing: 4) {
                Text(game.titleName)
                    .font(.headline)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(game.format.displayName)
                    Text("·")
                    Text(game.family.displayName)
                    if let titleID = game.titleID {
                        Text("·")
                        Text(titleID)
                            .monospaced()
                            .font(.caption2)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Text(ByteCountFormatter.string(fromByteCount: game.fileSize, countStyle: .file))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .overlay(alignment: .leading) {
            // A thin bar marks the controller's row without changing the layout.
            RoundedRectangle(cornerRadius: 2)
                .fill(isHighlighted ? Color.orange : .clear)
                .frame(width: 3)
                .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let data = game.iconData, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.2))
                .frame(width: 48, height: 48)
                .overlay {
                    Image(systemName: "cpu")
                        .foregroundStyle(.orange)
                }
        }
    }
}
