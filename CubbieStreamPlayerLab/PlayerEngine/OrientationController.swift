import UIKit
import UserNotifications

/// Owns the supported-orientation mask and the geometry requests for fullscreen
/// video. Uses only public API: the app delegate's orientation mask plus
/// `UIWindowScene.requestGeometryUpdate`. iOS may decline a request (for example
/// while the scene is not active); the mask is still set, and `reassertIfNeeded`
/// asks again when the app becomes active.
@MainActor
final class OrientationController {
    static let shared = OrientationController()

    /// The app's normal policy: everything `Info.plist` allows on iPhone.
    static let browsingMask: UIInterfaceOrientationMask = .allButUpsideDown

    private(set) var mask: UIInterfaceOrientationMask = OrientationController.browsingMask

    func apply(_ request: PlayerOrientationPolicy.Request) {
        switch request {
        case .none:
            return
        case .landscape:
            mask = .landscape
            update(to: .landscape)
        case .restoreBrowsing:
            // Allow portrait again first, then ask for it, so the request is valid.
            mask = Self.browsingMask
            update(to: .portrait)
        }
    }

    /// Fullscreen video asked for landscape but the scene could not rotate then.
    func reassertIfNeeded() {
        guard mask == .landscape, let scene = activeScene,
              !scene.interfaceOrientation.isLandscape else { return }
        update(to: .landscape)
    }

    private var activeScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    private func update(to orientations: UIInterfaceOrientationMask) {
        guard let scene = activeScene else { return }
        for window in scene.windows {
            var controller = window.rootViewController
            while let presented = controller?.presentedViewController { controller = presented }
            controller?.setNeedsUpdateOfSupportedInterfaceOrientations()
            window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { _ in
            // Declined requests are expected in some states; the mask still applies.
        }
    }
}

final class KyroAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { OrientationController.shared.mask }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
