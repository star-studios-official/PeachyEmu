import SwiftUI

@main
struct PeachyEmuApp: App {
    @UIApplicationDelegateAdaptor(PeachyAppDelegate.self) private var delegate

    @State private var model = AppModel()
    @State private var pads = GamepadManager()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(model)
                .environment(pads)
                .preferredColorScheme(.dark)
        }
    }
}
