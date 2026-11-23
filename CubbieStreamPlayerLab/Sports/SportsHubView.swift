import SwiftUI

/// Guide-backed feed and watch surface. The player remains the shared coordinator;
/// this view only mounts its existing inline video surface.
struct SportsHubView: View {
    let service: IPTVService
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var store = SportsHubStore()
    @State private var selectedEventID: String?
    @State private var now = Date.now

    private var selectedEvent: SportsEvent? { store.events.first { $0.id == selectedEventID } }

    private var catalogRevision: String {
        "\(service.selectedProviderID?.uuidString ?? "none"):\(service.channels.count):\(service.programs.count)"
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                header
                if let event = selectedEvent { watching(event) }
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
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if Task.isCancelled { break }
                now = .now
            }
        }
        .onChange(of: service.selectedProviderID) { _, _ in
            selectedEventID = nil
            if playback.presentation == .inline { playback.minimize() }
        }
        .onDisappear {
            // The shared mini player keeps audio/video alive if another route is opened.
            if playback.presentation == .inline { playback.minimize() }
        }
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
                if event.isLive(at: now) {
                    Label("Live", systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption.bold()).foregroundStyle(.red)
                } else {
                    Text(event.start, style: .date).font(.caption).foregroundStyle(KyroTheme.textSecondary)
                }
            }
            Button { select(event) } label: {
                HStack {
                    Text(event.title).font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
                .foregroundStyle(KyroTheme.textPrimary)
            }.buttonStyle(.plain)
            HStack {
                Text(event.start, style: .time)
                Spacer()
                Text("\(event.channels.count) \(event.channels.count == 1 ? "stream" : "streams")")
            }
            .font(.caption).foregroundStyle(KyroTheme.textSecondary)
            if event.isLive(at: now), event.channels.count == 1, let channel = event.channels.first {
                Button { watch(channel, in: event) } label: {
                    Label("Watch on \(channel.name)", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(KyroTheme.accent)
                .disabled(channel.streamURL == nil)
            } else if event.isLive(at: now) {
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
            } else {
                Text("Watch is available only while your guide lists this event as live.")
                    .font(.caption).foregroundStyle(KyroTheme.textSecondary)
            }
        }
        .padding(16)
        .background(KyroTheme.surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func watching(_ event: SportsEvent) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.league.rawValue.uppercased())
                        .font(.caption.bold()).foregroundStyle(KyroTheme.highlight)
                    Text(event.title).font(.title3.bold()).foregroundStyle(KyroTheme.textPrimary)
                }
                Spacer()
                Button {
                    selectedEventID = nil
                    if playback.presentation == .inline { playback.minimize() }
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3)
                }
                .accessibilityLabel("Close event details")
            }
            if event.isLive(at: now) { inlinePlayer(for: event) }
            HStack {
                Label(event.start.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                Spacer()
                Text("\(event.channels.count) \(event.channels.count == 1 ? "stream" : "streams")")
            }
            .font(.caption).foregroundStyle(KyroTheme.textSecondary)
            if event.channels.count > 1, event.isLive(at: now) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(event.channels) { channel in
                            Button(channel.name) { watch(channel, in: event) }
                                .buttonStyle(.bordered)
                                .tint(KyroTheme.accent)
                                .disabled(channel.streamURL == nil)
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            Text("Guide details")
                .font(.headline).foregroundStyle(KyroTheme.textPrimary)
            Text("Matchup and time are supplied by your IPTV guide. Scores, box scores, statistics, and news are unavailable without an approved sports data source.")
                .font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
        }
        .padding(16)
        .background(KyroTheme.surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func inlinePlayer(for event: SportsEvent) -> some View {
        let ownsCurrent = playback.currentLiveChannel.map { active in
            event.channels.contains { $0.id == active.id && $0.providerID == active.providerID }
        } ?? false
        return ZStack {
            Color.black
            if ownsCurrent, playback.mountsVideo(.inline), let session = playback.session {
                session.engine?.surface
                if session.showSpinner { ProgressView().tint(.white) }
                if session.showVideoRecovery {
                    Text("Video unavailable; audio may still be playing.")
                        .font(.caption).foregroundStyle(.white).padding()
                }
                if let error = session.errorMessage {
                    VStack(spacing: 10) {
                        Text(error).font(.caption).multilineTextAlignment(.center)
                        if let current = playback.currentLiveChannel,
                           let next = event.channels.first(where: { $0.id != current.id && $0.streamURL != nil }) {
                            Button("Try another stream") { watch(next, in: event) }
                                .buttonStyle(.borderedProminent).tint(KyroTheme.accent)
                        } else {
                            Button("Retry") { Task { await session.retry() } }
                                .buttonStyle(.borderedProminent).tint(KyroTheme.accent)
                        }
                    }
                    .foregroundStyle(.white).padding(16).background(.black.opacity(0.78))
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "play.rectangle").font(.largeTitle)
                    Text("Choose a live stream").font(.caption)
                }.foregroundStyle(.white)
            }
            if ownsCurrent, playback.mountsVideo(.inline) {
                VStack {
                    Spacer()
                    HStack(spacing: 18) {
                        Button { playback.session?.togglePlayPause() } label: {
                            Image(systemName: playback.session?.isPlaying == true ? "pause.fill" : "play.fill")
                        }
                        .accessibilityLabel(playback.session?.isPlaying == true ? "Pause" : "Play")
                        Spacer()
                        Button { playback.expand() } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                        }.accessibilityLabel("Open fullscreen")
                    }
                    .font(.title3).foregroundStyle(.white)
                    .padding(12).background(.black.opacity(0.65))
                }
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel("Inline sports player")
    }

    private func refresh() {
        let listings = service.visibleChannels.map { channel in
            SportsListing(channel: channel, programs: service.programs(for: channel))
        }
        store.update(providerID: service.selectedProviderID, listings: listings)
        if let selectedEventID, !store.events.contains(where: { $0.id == selectedEventID }) {
            self.selectedEventID = nil
            if playback.presentation == .inline { playback.minimize() }
        }
    }

    private func select(_ event: SportsEvent) {
        selectedEventID = event.id
        if event.isLive(at: now), let channel = event.channels.first(where: { $0.streamURL != nil }) {
            watch(channel, in: event)
        } else if playback.presentation == .inline {
            playback.minimize()
        }
    }

    private func watch(_ channel: IPTVChannel, in event: SportsEvent) {
        guard let plan = SportsWatchPlan(channel: channel, event: event, now: now) else { return }
        selectedEventID = event.id
        service.markWatched(channel)
        playback.startLive(channel: plan.channel, channels: plan.channels, inline: plan.inline)
    }
}
