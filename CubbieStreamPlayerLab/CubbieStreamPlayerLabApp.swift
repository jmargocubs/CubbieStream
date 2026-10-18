import SwiftUI

@main
struct CubbieStreamPlayerLabApp: App {
    @UIApplicationDelegateAdaptor(KyroAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            CubbieStreamRootView()
        }
    }
}
