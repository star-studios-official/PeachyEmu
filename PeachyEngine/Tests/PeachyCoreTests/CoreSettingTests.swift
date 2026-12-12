import Foundation
import Testing
@testable import PeachyCore

/// The settings screen reads these, and the core boots with the result. A wrong
/// mapping here is a game that starts docked when the player asked for handheld.
@Suite("Core settings")
struct CoreSettingTests {
    @Test("MeloNX has settings and they cover the fields the core takes")
    func meloNXSettings() {
        let settings = CoreSettingCatalog.settings(for: "melonx")
        let ids = settings.map(\.id)

        #expect(ids.contains("docked"))
        #expect(ids.contains("renderScale"))
        #expect(ids.contains("vsync"))
        #expect(ids.contains("frameCap"))
        #expect(ids.contains("hypervisor"))
    }

    @Test("An unknown core has no settings")
    func unknownCore() {
        #expect(CoreSettingCatalog.settings(for: "nothing").isEmpty)
    }

    @Test("A missing value falls back to the catalog default")
    func defaultValue() {
        let settings = CoreSettingCatalog.settings(for: "melonx")
        let scale = settings.first { $0.id == "renderScale" }!

        let values = CoreSettingsValues()
        #expect(values.valueOrDefault(core: "melonx", setting: scale) == .number(1))
    }

    @Test("Stored values become the options the core boots with")
    func optionsMapping() {
        var values = CoreSettingsValues()
        values.set(.toggle(true), core: "melonx", id: "docked")
        values.set(.number(0.75), core: "melonx", id: "renderScale")
        values.set(.toggle(false), core: "melonx", id: "vsync")
        values.set(.choice("30"), core: "melonx", id: "frameCap")

        let options = values.coreOptions(core: "melonx")

        #expect(options.docked)
        #expect(options.renderScale == 0.75)
        #expect(options.vsync == false)
        #expect(options.frameCap == 30)
    }

    @Test("A zero scale never reaches the core")
    func zeroScale() {
        var values = CoreSettingsValues()
        values.set(.number(0), core: "melonx", id: "renderScale")

        #expect(values.coreOptions(core: "melonx").renderScale == 1)
    }

    @Test("JSON keeps what was set, and an empty file reads as defaults")
    func persistence() {
        var values = CoreSettingsValues()
        values.set(.choice("fill"), core: "shared", id: "pictureMode")
        values.set(.toggle(true), core: "lichii", id: "docked")

        let decoded = CoreSettingsValues.decode(values.jsonString)

        #expect(decoded == values)
        #expect(CoreSettingsValues.decode("not json") == CoreSettingsValues())
        #expect(CoreSettingsValues.decode("{}").table.isEmpty)
    }

    @Test("Filling defaults adds the catalog entries and keeps the chosen ones")
    func fillDefaults() {
        var values = CoreSettingsValues()
        values.set(.toggle(true), core: "melonx", id: "docked")

        values.fillDefaults(core: "melonx")

        #expect(values.value(core: "melonx", id: "docked") == .toggle(true))
        #expect(values.value(core: "melonx", id: "renderScale") == .number(1))
        #expect(values.table["melonx"]?.count == CoreSettingCatalog.settings(for: "melonx").count)
    }
}
