import Foundation
import Testing
import PeachyCore
@testable import PeachyCores

// The closures below become C function pointers, so they cannot capture. They
// write to these globals instead.
nonisolated(unsafe) private var calls: [String] = []
/// Button id to the last value sent for it. `feed` sends every button each
/// frame, so the order of the calls cannot be used in a check.
nonisolated(unsafe) private var buttonLog: [Int32: Int32] = [:]
nonisolated(unsafe) private var fakeStartStatus: Int32 = 0

private func resetCalls() {
    calls = []
    buttonLog = [:]
    fakeStartStatus = 0
}

private let noopInitialize: HostCoreABI.Initialize = { calls.append("initialize") }

private let recordingSetLayer: HostCoreABI.SetLayer = { layer, width, height in
    calls.append("set_layer:\(layer):\(width)x\(height)")
}

private let recordingLoadKeys: HostCoreABI.LoadKeys = { path in
    calls.append("load_keys:\(String(cString: path!))")
    return 0
}

private let recordingStart: HostCoreABI.Start = { gamePath, dataPath, docked, scale in
    calls.append("start:\(String(cString: gamePath!)):docked=\(docked):scale=\(scale)")
    return fakeStartStatus
}

private let recordingStop: HostCoreABI.Stop = { calls.append("stop") }
private let recordingPause: HostCoreABI.Pause = { paused in calls.append("pause:\(paused)") }

private let recordingButton: HostCoreABI.Button = { id, pressed in
    buttonLog[id] = pressed
}

private let recordingStick: HostCoreABI.Stick = { id, x, y in
    calls.append("stick:\(id):\(x):\(y)")
}

private let alwaysRunning: HostCoreABI.Running = { 1 }

private let reasonError: HostCoreABI.LastError = { buffer, length in
    let message = "no keys"
    guard let buffer, length > 4 else { return 0 }
    for (index, byte) in message.utf8.enumerated() where index < Int(length) - 1 {
        buffer[index] = CChar(bitPattern: byte)
    }
    buffer[message.utf8.count] = 0
    return Int32(message.utf8.count)
}

private func makeABI() -> HostCoreABI {
    HostCoreABI(
        initialize: noopInitialize,
        setLayer: recordingSetLayer,
        loadKeys: recordingLoadKeys,
        start: recordingStart,
        stop: recordingStop,
        pause: recordingPause,
        button: recordingButton,
        stick: recordingStick,
        isRunning: alwaysRunning,
        lastError: reasonError
    )
}

private func makeGame() -> GameEntry {
    GameEntry(
        titleName: "Test Game",
        titleID: "0100000000010000",
        format: .nsp,
        family: .switchOne,
        fileURL: URL(fileURLWithPath: "/tmp/peachy/Test Game.nsp"),
        fileSize: 1024
    )
}

@MainActor
@Test func bootCallsTheCoreInOrder() throws {
    resetCalls()
    let core = HostCore(name: "MeloNX", abi: makeABI(), buttonIDs: HostCore.ryujinxButtons)
    core.attach(layer: 0x1234, width: 1920, height: 1080)

    try core.boot(game: makeGame(), options: CoreOptions(docked: true, renderScale: 2.0))

    #expect(calls == [
        "set_layer:4660:1920x1080",
        "initialize",
        "load_keys:/tmp/peachy/prod.keys",
        "start:/tmp/peachy/Test Game.nsp:docked=1:scale=2.0",
    ])
    #expect(core.isRunning)
}

@MainActor
@Test func bootFailureCarriesTheCoreReason() {
    resetCalls()
    fakeStartStatus = -7
    let core = HostCore(name: "MeloNX", abi: makeABI(), buttonIDs: HostCore.ryujinxButtons)

    do {
        try core.boot(game: makeGame(), options: CoreOptions())
        Issue.record("boot should have thrown")
    } catch let error as CoreLoadError {
        #expect(error == .startFailed("no keys"))
    } catch {
        Issue.record("unexpected error \(error)")
    }
}

@MainActor
@Test func bootTwiceStartsOnce() throws {
    resetCalls()
    let core = HostCore(name: "MeloNX", abi: makeABI(), buttonIDs: HostCore.ryujinxButtons)
    try core.boot(game: makeGame(), options: CoreOptions())
    try core.boot(game: makeGame(), options: CoreOptions())

    #expect(calls.filter { $0.hasPrefix("start:") }.count == 1)
}

@MainActor
@Test func feedSendsTheRyujinxButtonID() {
    resetCalls()
    let core = HostCore(name: "MeloNX", abi: makeABI(), buttonIDs: HostCore.ryujinxButtons)
    core.feed(input: ControllerState(leftStick: (0.5, -0.25), buttons: [.a, .zl]))

    #expect(buttonLog[0] == 1)   // A
    #expect(buttonLog[8] == 1)   // ZL
    #expect(buttonLog[1] == 0)   // B is not held
    #expect(calls.contains("stick:0:0.5:-0.25"))
    #expect(HostCore.ryujinxButtons[.zl] == 8)
    #expect(HostCore.yuzuButtons[.zl] == 8)
}

@MainActor
@Test func releaseClearsTheButton() throws {
    resetCalls()
    let core = HostCore(name: "MeloNX", abi: makeABI(), buttonIDs: HostCore.ryujinxButtons)
    try core.boot(game: makeGame(), options: CoreOptions())

    core.feed(input: ControllerState(buttons: [.b]))
    #expect(buttonLog[1] == 1)

    core.feed(input: .neutral)
    #expect(buttonLog[1] == 0)
}

@MainActor
@Test func stepFrameReturnsNoCommands() throws {
    resetCalls()
    let core = HostCore(name: "MeloNX", abi: makeABI(), buttonIDs: HostCore.ryujinxButtons)
    try core.boot(game: makeGame(), options: CoreOptions())

    let first = try core.stepFrame()
    let second = try core.stepFrame()

    #expect(first.commands.isEmpty)
    #expect(first.frameIndex == 1)
    #expect(second.frameIndex == 2)
}

@MainActor
@Test func shutdownStopsOnceThenAllowsABoot() throws {
    resetCalls()
    let core = HostCore(name: "MeloNX", abi: makeABI(), buttonIDs: HostCore.ryujinxButtons)
    try core.boot(game: makeGame(), options: CoreOptions())
    core.shutdown()
    core.shutdown()

    #expect(calls.filter { $0 == "stop" }.count == 1)

    try core.boot(game: makeGame(), options: CoreOptions())
    #expect(calls.filter { $0.hasPrefix("start:") }.count == 2)
}

@Test func aMissingFrameworkIsNilNotACrash() async {
    await MainActor.run {
        #expect(CoreFactory.meloNX() == nil)
        #expect(CoreFactory.lichii() == nil)
        #expect(CoreFactory.registerAvailableCores().isEmpty)
        #expect(CoreRegistry.shared.all.isEmpty)
    }
}
