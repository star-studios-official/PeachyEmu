import Foundation
import Observation
import PeachyCore
import PeachyCores
import PeachyFiles

/// The app's state: the game library and the player's keys.
///
/// Importing copies the game into the app's own folder, because iOS only lets
/// the app read a file it was handed for that one session. Games are large, so
/// the copy runs off the main thread and the UI says it is working.
@Observable
@MainActor
final class AppModel {
    var games: [GameEntry] = []
    var keys: GameKeys = .empty
    var isImporting = false
    var lastError: String?
    var keysText: String = ""

    /// Every core's settings, as chosen in the settings screen.
    var settings = CoreSettingsValues()

    /// The cores that were found in the app bundle or the player's folder, by
    /// identifier. Empty when no core is installed.
    private(set) var installedCores: [String] = []

    /// Where a core framework goes when the player copies one in with Files.
    var coresFolderPath: String {
        Self.documentsFolder.appendingPathComponent("Cores", isDirectory: true).path
    }

    init() {
        load()
        loadSettings()
        // A core is a framework in the bundle or in Documents/Cores; nothing is
        // linked at build time.
        installedCores = CoreFactory.registerAvailableCores()
    }

    /// Re-reads the core folders. The player calls this after copying a
    /// framework in, so a new core is found without a restart.
    @discardableResult
    func reloadCores() -> [String] {
        installedCores = CoreFactory.registerAvailableCores()
        return installedCores
    }

    // MARK: - Core settings

    func setting(core: String, id: String) -> CoreSettingValue? {
        settings.value(core: core, id: id)
    }

    func setSetting(_ value: CoreSettingValue, core: String, id: String) {
        settings.set(value, core: core, id: id)
        saveSettings()
    }

    func options(for core: String) -> CoreOptions {
        settings.coreOptions(core: core)
    }

    /// A session for one game, or nil when this console has no core.
    func makeSession(for game: GameEntry) -> EmulationSession? {
        guard let descriptor = CoreRegistry.shared.cores(for: game.family).first else {
            return nil
        }

        return EmulationSession(
            game: game,
            core: descriptor.make(),
            coreIdentifier: descriptor.identifier,
            coreName: descriptor.displayName,
            options: options(for: descriptor.identifier)
        )
    }

    private static let settingsKey = "peachy.coreSettings"

    private func loadSettings() {
        let json = UserDefaults.standard.string(forKey: Self.settingsKey) ?? "{}"
        settings = CoreSettingsValues.decode(json)
    }

    private func saveSettings() {
        UserDefaults.standard.set(settings.jsonString, forKey: Self.settingsKey)
    }

    /// True when this console has a core that can start a game.
    func canPlay(_ family: ConsoleFamily) -> Bool {
        CoreRegistry.shared.hasCore(for: family)
    }

    // MARK: - Folders

    nonisolated static var documentsFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    nonisolated static var libraryFolder: URL {
        documentsFolder.appendingPathComponent("Games", isDirectory: true)
    }

    nonisolated static var keysFile: URL {
        documentsFolder.appendingPathComponent("keys.txt")
    }

    nonisolated static var libraryFile: URL {
        documentsFolder.appendingPathComponent("library.json")
    }

    var libraryPath: String { Self.libraryFolder.path }

    // MARK: - Import

    func importGame(at url: URL) {
        guard !isImporting else { return }
        isImporting = true
        lastError = nil

        Task {
            defer { isImporting = false }
            do {
                let entry = try await Self.prepare(url: url, keys: keys)
                if let existing = games.firstIndex(where: { $0.fileURL == entry.fileURL }) {
                    games[existing] = entry
                } else {
                    games.append(entry)
                }
                persist()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    /// Reads the header, then copies the file into the library. Runs off the
    /// main thread: a game file can be many gigabytes.
    nonisolated static func prepare(url: URL, keys: GameKeys) async throws -> GameEntry {
        try await Task.detached(priority: .utility) { () -> GameEntry in
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
            }

            let inspected = try GameImporter.inspect(url: url, keys: keys)

            try FileManager.default.createDirectory(
                at: libraryFolder,
                withIntermediateDirectories: true
            )

            let destination = libraryFolder.appendingPathComponent(url.lastPathComponent)
            let exists = FileManager.default.fileExists(atPath: destination.path)
            let sameFile = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize)
                == (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize)

            if !exists || !sameFile {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: url, to: destination)
            }

            var entry = inspected.entry(for: destination)
            entry.fileSize = inspected.fileSize
            return entry
        }.value
    }

    func remove(_ game: GameEntry) {
        games.removeAll { $0.id == game.id }
        if game.fileURL.path.hasPrefix(Self.libraryFolder.path) {
            try? FileManager.default.removeItem(at: game.fileURL)
        }
        persist()
    }

    /// Re-reads a game's header for the detail screen, with the current keys.
    func facts(for game: GameEntry) -> [String] {
        do {
            return try GameImporter.inspect(url: game.fileURL, keys: keys).facts
        } catch {
            return ["Cannot read this file: \(error.localizedDescription)"]
        }
    }

    // MARK: - Keys

    func saveKeys(_ text: String) {
        keysText = text
        var parsed = GameKeys.empty
        GameKeys.parse(text, into: &parsed)
        keys = parsed

        do {
            try text.write(to: Self.keysFile, atomically: true, encoding: .utf8)
        } catch {
            lastError = "Could not save the keys: \(error.localizedDescription)"
        }
    }

    // MARK: - Persistence

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: Self.documentsFolder,
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(games).write(to: Self.libraryFile, options: .atomic)
        } catch {
            lastError = "Could not save the library: \(error.localizedDescription)"
        }
    }

    private func load() {
        if let data = try? Data(contentsOf: Self.libraryFile),
           let stored = try? JSONDecoder().decode([GameEntry].self, from: data) {
            games = stored
        }
        if let text = try? String(contentsOf: Self.keysFile, encoding: .utf8) {
            keysText = text
            var parsed = GameKeys.empty
            GameKeys.parse(text, into: &parsed)
            keys = parsed
        }
    }
}
