import Foundation
import GameController
import Observation
import PeachyCore

/// A command the player gave with a controller, for the menu.
enum MenuCommand: Equatable {
    case up
    case down
    case left
    case right
    case select
    case back
}

/// Reads a game controller and does two things with it: it moves around the
/// menus, and it feeds the running core.
///
/// A GameSir X5 Lite is an MFi extended gamepad, so it arrives here with the
/// same profile as a DualSense or an Xbox pad. Nothing is per-brand.
@Observable
@MainActor
final class GamepadManager {
    private(set) var connectedName: String?
    private(set) var connectedCount = 0

    /// Goes up on every menu command, so a view can watch one number.
    private(set) var menuTick = 0
    private(set) var lastMenu: MenuCommand?

    /// The core reads this. It is the same type touch input produces.
    private(set) var state: ControllerState = .neutral

    /// Set by the player screen: where controller input goes while a game runs.
    var inputHandler: ((ControllerState) -> Void)?

    private var observers: [NSObjectProtocol] = []

    init() {
        if let current = GCController.controllers().first {
            attach(current)
        }
        startWatching()
    }

    // MARK: - Discovery

    private func startWatching() {
        let center = NotificationCenter.default

        observers.append(center.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let controller = note.object as? GCController else { return }
            MainActor.assumeIsolated {
                self?.attach(controller)
            }
        })

        observers.append(center.addObserver(
            forName: .GCControllerDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshCount()
            }
        })

        GCController.startWirelessControllerDiscovery {}
    }

    private func refreshCount() {
        let count = GCController.controllers().count
        connectedCount = count
        if count == 0 {
            connectedName = nil
            state = .neutral
        }
    }

    // MARK: - One controller

    private func attach(_ controller: GCController) {
        connectedName = controller.vendorName ?? "Game controller"
        refreshCount()

        if let pad = controller.extendedGamepad {
            pad.valueChangedHandler = { [weak self] pad, _ in
                MainActor.assumeIsolated {
                    self?.handle(pad)
                }
            }
            handle(pad)
        } else if controller.microGamepad != nil {
            connectedName = controller.vendorName ?? "Remote"
        }

        controller.playerIndex = .index1
    }

    /// Turns the pad's state into menu commands and a core input state.
    ///
    /// The menu gets one command per press, not one per frame: `menuTick` only
    /// moves when a direction is newly held.
    private func handle(_ pad: GCExtendedGamepad) {
        var buttons: Set<ControllerButton> = []
        var commands: [MenuCommand] = []

        func on(_ element: GCControllerButtonInput, _ button: ControllerButton, _ command: MenuCommand? = nil) {
            guard element.isPressed else { return }
            buttons.insert(button)
            if let command, !menuHeld.contains(command) {
                commands.append(command)
            }
        }

        on(pad.buttonA, .a, .select)
        on(pad.buttonB, .b, .back)
        on(pad.buttonX, .x)
        on(pad.buttonY, .y)

        on(pad.dpad.up, .dpadUp, .up)
        on(pad.dpad.down, .dpadDown, .down)
        on(pad.dpad.left, .dpadLeft, .left)
        on(pad.dpad.right, .dpadRight, .right)

        on(pad.leftShoulder, .l)
        on(pad.rightShoulder, .r)
        on(pad.leftTrigger, .zl)
        on(pad.rightTrigger, .zr)

        on(pad.buttonMenu, .plus)
        if let options = pad.buttonOptions {
            on(options, .minus)
        }

        if pad.leftThumbstickButton?.isPressed == true { buttons.insert(.leftStick) }
        if pad.rightThumbstickButton?.isPressed == true { buttons.insert(.rightStick) }

        // The analog stick moves the menu too, but only past a dead zone and
        // only once per push.
        let leftX = pad.leftThumbstick.xAxis.value
        let leftY = pad.leftThumbstick.yAxis.value
        if leftY > 0.6, !menuHeld.contains(.up) { commands.append(.up) }
        if leftY < -0.6, !menuHeld.contains(.down) { commands.append(.down) }
        if leftX < -0.6, !menuHeld.contains(.left) { commands.append(.left) }
        if leftX > 0.6, !menuHeld.contains(.right) { commands.append(.right) }

        var held: Set<MenuCommand> = []
        if pad.dpad.up.isPressed || leftY > 0.6 { held.insert(.up) }
        if pad.dpad.down.isPressed || leftY < -0.6 { held.insert(.down) }
        if pad.dpad.left.isPressed || leftX < -0.6 { held.insert(.left) }
        if pad.dpad.right.isPressed || leftX > 0.6 { held.insert(.right) }
        if pad.buttonA.isPressed { held.insert(.select) }
        if pad.buttonB.isPressed { held.insert(.back) }
        menuHeld = held

        let input = ControllerState(
            leftStick: (
                applyDeadZone(pad.leftThumbstick.xAxis.value),
                applyDeadZone(pad.leftThumbstick.yAxis.value)
            ),
            rightStick: (
                applyDeadZone(pad.rightThumbstick.xAxis.value),
                applyDeadZone(pad.rightThumbstick.yAxis.value)
            ),
            buttons: buttons
        )

        if input != state {
            state = input
            inputHandler?(input)
        }

        for command in commands {
            lastMenu = command
            menuTick += 1
        }
    }

    private var menuHeld: Set<MenuCommand> = []

    private func applyDeadZone(_ value: Float) -> Float {
        abs(value) < 0.15 ? 0 : value
    }
}
