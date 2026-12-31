import SwiftUI

@main
struct HayReelApp: App {
    @State private var session = HayReelSession()

    var body: some Scene {
        WindowGroup {
            HayReelRootView()
                .environment(session)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    session.handleDeepLink(url)
                }
        }
    }
}
