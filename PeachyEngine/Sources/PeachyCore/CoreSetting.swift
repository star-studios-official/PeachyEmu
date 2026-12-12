import Foundation

/// One choice an emulator core exposes in the settings screen.
///
/// The app shows these, the store keeps the chosen value, and the app turns the
/// values into `CoreOptions` before it boots a game. The catalog lives here, not
/// in the app, so a test can check it and both cores share one shape.
public struct CoreSettingDescriptor: Identifiable, Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case toggle
        case slider(min: Double, max: Double, step: Double)
        case choice([String])
    }

    public let id: String
    public let title: String
    public let detail: String
    public let kind: Kind
    public let defaultValue: CoreSettingValue

    public init(
        id: String,
        title: String,
        detail: String = "",
        kind: Kind,
        defaultValue: CoreSettingValue
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.kind = kind
        self.defaultValue = defaultValue
    }
}

/// One stored value. Three shapes cover every setting the two cores need.
public enum CoreSettingValue: Codable, Hashable, Sendable {
    case toggle(Bool)
    case number(Double)
    case choice(String)

    public var boolValue: Bool {
        if case .toggle(let value) = self { return value }
        return false
    }

    public var doubleValue: Double {
        if case .number(let value) = self { return value }
        return 0
    }

    public var stringValue: String {
        if case .choice(let value) = self { return value }
        return ""
    }
}

/// The settings each core offers.
///
/// The names are the core's own words where they exist (docked, vsync), so the
/// screen reads like the emulator the player already knows.
public enum CoreSettingCatalog {
    /// Settings for a core identifier, or none for a core this build does not
    /// know. A missing list means "show the shared settings only".
    public static func settings(for core: String) -> [CoreSettingDescriptor] {
        switch core {
        case "melonx":
            [
                CoreSettingDescriptor(
                    id: "docked",
                    title: "Docked",
                    detail: "Play at television clocks and resolution. Slower, sharper.",
                    kind: .toggle,
                    defaultValue: .toggle(false)
                ),
                CoreSettingDescriptor(
                    id: "renderScale",
                    title: "Render scale",
                    detail: "Pixels per axis. 1.0 is the game's own size.",
                    kind: .slider(min: 0.25, max: 2, step: 0.25),
                    defaultValue: .number(1)
                ),
                CoreSettingDescriptor(
                    id: "vsync",
                    title: "Vertical sync",
                    detail: "Off gives a shorter frame time and some tearing.",
                    kind: .toggle,
                    defaultValue: .toggle(true)
                ),
                CoreSettingDescriptor(
                    id: "frameCap",
                    title: "Frame cap",
                    detail: "The fastest the core runs the game.",
                    kind: .choice(["30", "60", "120", "0"]),
                    defaultValue: .choice("60")
                ),
                CoreSettingDescriptor(
                    id: "hypervisor",
                    title: "Hypervisor",
                    detail: "Run guest code as it is. Needed when JIT is not available.",
                    kind: .toggle,
                    defaultValue: .toggle(true)
                ),
            ]
        case "lichii":
            [
                CoreSettingDescriptor(
                    id: "docked",
                    title: "Docked",
                    detail: "Play at television clocks and resolution.",
                    kind: .toggle,
                    defaultValue: .toggle(false)
                ),
                CoreSettingDescriptor(
                    id: "renderScale",
                    title: "Render scale",
                    detail: "Pixels per axis. 1.0 is the game's own size.",
                    kind: .slider(min: 0.25, max: 2, step: 0.25),
                    defaultValue: .number(1)
                ),
                CoreSettingDescriptor(
                    id: "vsync",
                    title: "Vertical sync",
                    detail: "Off gives a shorter frame time and some tearing.",
                    kind: .toggle,
                    defaultValue: .toggle(true)
                ),
            ]
        default:
            []
        }
    }

    /// The settings every core has, shown under "Shared".
    public static let shared: [CoreSettingDescriptor] = [
        CoreSettingDescriptor(
            id: "pictureMode",
            title: "Picture",
            detail: "How the frame fits the screen.",
            kind: .choice(["fit", "fill", "stretch"]),
            defaultValue: .choice("fit")
        )
    ]
}

/// The stored values for every core, as plain data.
public struct CoreSettingsValues: Codable, Sendable, Equatable {
    /// core identifier -> setting id -> value
    public var table: [String: [String: CoreSettingValue]]

    public init(table: [String: [String: CoreSettingValue]] = [:]) {
        self.table = table
    }

    public func value(core: String, id: String) -> CoreSettingValue? {
        table[core]?[id]
    }

    /// The stored value, or the catalog's default when nothing was chosen.
    public func valueOrDefault(core: String, setting: CoreSettingDescriptor) -> CoreSettingValue {
        value(core: core, id: setting.id) ?? setting.defaultValue
    }

    public mutating func set(_ value: CoreSettingValue, core: String, id: String) {
        var forCore = table[core] ?? [:]
        forCore[id] = value
        table[core] = forCore
    }

    /// Fills in every missing setting with its default, so a JSON file written
    /// by an older build still reads correctly.
    public mutating func fillDefaults(core: String) {
        var forCore = table[core] ?? [:]
        for setting in CoreSettingCatalog.settings(for: core) where forCore[setting.id] == nil {
            forCore[setting.id] = setting.defaultValue
        }
        table[core] = forCore
    }

    /// Turns stored settings into the options a core boots with.
    public func coreOptions(core: String, base: CoreOptions = CoreOptions()) -> CoreOptions {
        var options = base

        for setting in CoreSettingCatalog.settings(for: core) {
            let value = valueOrDefault(core: core, setting: setting)

            switch setting.id {
            case "docked":
                options.docked = value.boolValue
            case "renderScale":
                let scale = value.doubleValue
                options.renderScale = scale > 0 ? scale : 1
            case "vsync":
                options.vsync = value.boolValue
            case "frameCap":
                options.frameCap = Int(value.stringValue) ?? options.frameCap
            default:
                break
            }
        }

        for setting in CoreSettingCatalog.shared where setting.id == "pictureMode" {
            let value = valueOrDefault(core: "shared", setting: setting)
            if let mode = CoreOptions.PictureMode(rawValue: value.stringValue) {
                options.pictureMode = mode
            }
        }

        return options
    }

    public var jsonString: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    public static func decode(_ json: String) -> CoreSettingsValues {
        guard let data = json.data(using: .utf8),
              let values = try? JSONDecoder().decode(CoreSettingsValues.self, from: data)
        else { return CoreSettingsValues() }
        return values
    }
}
