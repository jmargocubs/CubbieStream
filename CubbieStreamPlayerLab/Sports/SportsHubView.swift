import SwiftUI

/// Ready for the lead to register in app navigation. The hub never owns a
/// player: Watch sends an IPTVChannel to the shared PlaybackCoordinator.
struct SportsHubView: View {
    let service: IPTVService
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var store = SportsHubStore()

    private var catalogRevision: String {
        "\(service.selectedProviderID?.uuidString ?? "none"):\(service.channels.count):\(service.programs.count)"
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                header
                if service.providers.isEmpty {
                    ContentUnavailableView("No IPTV provider", systemImage: "sportscourt",
                        description: Text("Add an IPTV provider in Live TV to see guide-backed sports events."))
                } else {
                    filters
                    if store.isShowingCachedGuide {
                        Label("Showing earlier guide listings while the schedule updates", systemImage: "clock.arrow.circlepath")
                            .font(.caption).foregroundStyle(KyroTheme.textSecondary)
                    }
                    if store.visibleEvents.isEmpty {
                        ContentUnavailableView("No games in the guide", systemImage: "calendar",
                            description: Text("Sports events appear when your selected IPTV provider supplies matchup listings. Scores and external sports feeds are not available."))
                    } else {
                        ForEach(store.visibleEvents) { event in
                            eventCard(event)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .background(KyroTheme.background)
        .navigationTitle("Sports")
        .task(id: catalogRevision) { refresh() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("SPORTS HUB")
                .font(KyroTheme.TypeScale.eyebrow).tracking(2)
                .foregroundStyle(KyroTheme.highlight)
            Text("Games in your guide").font(.largeTitle.bold())
            Text("From your selected IPTV provider · No separate sports account or stream catalog")
                .font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                filter("All", league: nil)
                ForEach(SportsLeague.allCases.filter { $0 != .other }) { league in
                    filter(league.rawValue, league: league)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func filter(_ title: String, league: SportsLeague?) -> some View {
        Button { store.selectedLeague = league } label: {
            Text(title).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 13).padding(.vertical, 9)
                .background(store.selectedLeague == league ? KyroTheme.accent : KyroTheme.surface,
                            in: Capsule())
        }
        .foregroundStyle(KyroTheme.textPrimary)
    }

    private func eventCard(_ event: SportsEvent) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(event.league.rawValue.uppercased())
                    .font(.caption.bold()).tracking(1.2).foregroundStyle(KyroTheme.highlight)
                Spacer()
                if event.isLive(at: .now) {
                    Label("Live", systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption.bold()).foregroundStyle(.red)
                } else {
                    Text(event.start, style: .date).font(.caption).foregroundStyle(KyroTheme.textSecondary)
                }
            }
            Text(event.title).font(.headline).foregroundStyle(KyroTheme.textPrimary)
            HStack {
                Text(event.start, style: .time)
                Spacer()
                Text("\(event.channels.count) \(event.channels.count == 1 ? "stream" : "streams")")
            }
            .font(.caption).foregroundStyle(KyroTheme.textSecondary)
            if event.channels.count == 1, let channel = event.channels.first {
                Button { watch(channel, in: event) } label: {
                    Label("Watch on \(channel.name)", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(KyroTheme.accent)
                .disabled(channel.streamURL == nil)
            } else {
                Menu {
                    ForEach(event.channels) { channel in
                        Button(channel.name) { watch(channel, in: event) }
                            .disabled(channel.streamURL == nil)
                    }
                } label: {
                    Label("Choose stream", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(KyroTheme.accent)
            }
        }
        .padding(16)
        .background(KyroTheme.surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func refresh() {
        let listings = service.visibleChannels.map { channel in
            SportsListing(channel: channel, programs: service.programs(for: channel))
        }
        store.update(providerID: service.selectedProviderID, listings: listings)
    }

    private func watch(_ channel: IPTVChannel, in event: SportsEvent) {
        guard channel.streamURL != nil else { return }
        service.markWatched(channel)
        playback.startLive(channel: channel, channels: event.channels, inline: false)
    }
}
