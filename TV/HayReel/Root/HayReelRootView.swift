import SwiftUI

struct HayReelRootView: View {
    @Environment(HayReelSession.self) private var session

    private var presentedWatchBinding: Binding<HayReelPlaybackRoute?> {
        Binding(
            get: { session.presentedWatchRoute },
            set: { route in
                if route == nil {
                    session.handleWatchCoverDismissed()
                }
            }
        )
    }

    var body: some View {
        @Bindable var session = session
        TabView(selection: $session.selectedTab) {
            ForEach(HayReelTab.allCases) { tab in
                Tab(tab.title, systemImage: tab.systemImage, value: tab) {
                    destination(for: tab)
                }
            }
        }
        .tint(HayReelTheme.accent)
        .fullScreenCover(item: presentedWatchBinding) { route in
            HayReelPlaybackView(route: route)
        }
        .fullScreenCover(item: $session.sportsDetail) { route in
            HayReelSportsEventDetailView(route: route)
        }
        .fullScreenCover(item: $session.libraryDetail) { route in
            HayReelTitleDetailView(route: route)
        }
        .fullScreenCover(item: $session.watchPartyDetail) { route in
            HayReelWatchPartyLobbyView(partyID: route.id)
        }
        .fullScreenCover(item: $session.audioDetail) { route in
            HayReelAudioDetailView(route: route)
        }
    }

    @ViewBuilder
    private func destination(for tab: HayReelTab) -> some View {
        switch tab {
        case .home:
            NavigationStack { HayReelHomeView() }
        case .liveTV:
            NavigationStack { HayReelLiveTVRootView() }
        case .sports:
            NavigationStack { HayReelSportsHubView() }
        case .library:
            NavigationStack { HayReelLibraryView() }
        case .listen:
            NavigationStack { HayReelListenView() }
        case .requests:
            NavigationStack { HayReelRequestsView() }
        case .together:
            NavigationStack { HayReelWatchTogetherView() }
        case .downloads:
            NavigationStack { HayReelDownloadsView() }
        case .notifications:
            NavigationStack { HayReelNotificationsView() }
        case .settings:
            NavigationStack { HayReelSettingsView() }
        }
    }
}
