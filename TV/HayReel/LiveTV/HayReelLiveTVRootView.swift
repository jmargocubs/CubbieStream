import SwiftUI

/// Classic Live TV shell for Apple TV: Home / Guide / Favorites / Channels / Search.
/// Fresh focus chrome over shared `LiveTVMode` + IPTV/EPG domain types.
struct HayReelLiveTVRootView: View {
    @Environment(HayReelSession.self) private var session

    var body: some View {
        VStack(spacing: 0) {
            modeStrip
            Group {
                switch session.liveTVMode {
                case .home:
                    HayReelLiveTVHomeView()
                case .guide:
                    HayReelLiveTVGuideView()
                case .favorites:
                    HayReelLiveTVChannelsView(favoritesOnly: true)
                case .channels:
                    HayReelLiveTVChannelsView(favoritesOnly: false)
                case .search:
                    HayReelLiveTVSearchView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(HayReelBackdrop())
        .navigationTitle("Live TV")
    }

    private var modeStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 16) {
                ForEach(LiveTVMode.allCases) { mode in
                    let selected = session.liveTVMode == mode
                    Button {
                        session.setLiveTVMode(mode)
                        if mode == .guide {
                            session.requestGuideJumpToNow(channelID: session.recentChannelIDs.first)
                        }
                    } label: {
                        Label(mode.rawValue, systemImage: mode.icon(selected: selected))
                            .font(.headline)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.card)
                    .tint(selected ? HayReelTheme.accent : HayReelTheme.textSecondary)
                }
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 14)
        }
        .focusSection()
    }
}
