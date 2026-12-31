import SwiftUI

/// Classic Live TV shell for Apple TV: Home / Guide / Favorites / Channels / Search.
/// Fresh focus chrome over shared `LiveTVMode` + IPTV/EPG domain types.
struct HayReelLiveTVRootView: View {
    @Environment(HayReelSession.self) private var session
    @State private var now = Date.now

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            modeStrip
            HayReelLiveTuneFailureBanner()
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
            if session.showsLiveNowPlayingStrip {
                HayReelLiveNowPlayingStrip(now: now)
                    .padding(.horizontal, 60)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(HayReelBackdrop())
        .navigationTitle("Live TV")
        .onReceive(clock) { now = $0 }
        .animation(.easeInOut(duration: 0.25), value: session.showsLiveNowPlayingStrip)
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
