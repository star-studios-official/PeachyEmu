#if canImport(UIKit)
import UIKit

/// Lets the app turn with the phone, and locks to landscape when the player
/// asks for it.
///
/// iOS asks this delegate for the allowed set on every rotation. Reading the
/// setting here, instead of at launch only, means the switch takes effect at
/// once and does not need a restart.
final class PeachyAppDelegate: NSObject, UIApplicationDelegate {
    static let landscapeOnlyKey = "peachy.landscapeOnly"

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        UserDefaults.standard.bool(forKey: Self.landscapeOnlyKey) ? .landscape : .all
    }
}

enum AppOrientation {
    static var isLandscapeOnly: Bool {
        get { UserDefaults.standard.bool(forKey: PeachyAppDelegate.landscapeOnlyKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: PeachyAppDelegate.landscapeOnlyKey)
            refresh()
        }
    }

    /// Asks the window to apply the new set now, instead of at the next rotation.
    static func refresh() {
        let mask: UIInterfaceOrientationMask = isLandscapeOnly ? .landscape : .all

        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
        }
    }
}
#endif
