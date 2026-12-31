import SwiftUI

/// Sports hub for tvOS: league filters, live/upcoming shelves, scoreboard feed,
/// and guide-backed matchups. Fresh focus UI over shared Sports catalog + feed types.
struct HayReelSportsHubView: View {
    @Environment(HayReelSession.self) private var session
    @State private var selectedEventID: String?
    @State private var selectedGameID: String?

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 32) {
                header
                leagueFilters
                liveShelf
                feedShelf
                guideShelf
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 36)
        }
        .background(HayReelBackdrop())
        .navigationTitle("Sports")
        .task {
            await session.refreshSportsFeed()
        }
        .onChange(of: session.selectedLeague) { _, _ in
            Task { await session.refreshSportsFeed() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sports Hub")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text("Scores, schedules, and guide matchups. Watching always uses the shared Live TV channel.")
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
            if let feedError = session.feedError {
                Text(feedError)
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.live)
            }
        }
        .focusSection()
    }

    private var leagueFilters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 16) {
                filterChip(title: "All", selected: session.selectedLeague == nil) {
                    session.setSelectedLeague(nil)
                }
                ForEach(SportsLeague.allCases.filter { $0 != .other }) { league in
                    filterChip(title: league.rawValue, selected: session.selectedLeague == league) {
                        session.setSelectedLeague(session.selectedLeague == league ? nil : league)
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .focusSection()
    }

    private func filterChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .buttonStyle(.card)
        .tint(selected ? HayReelTheme.accent : HayReelTheme.textSecondary)
    }

    private var liveShelf: some View {
        HayReelSportsShelf(
            title: "Live Now",
            subtitle: session.liveSportsEvents.isEmpty ? "No live guide matchups" : nil
        ) {
            ForEach(filteredLiveEvents) { event in
                HayReelSportsEventCard(
                    league: event.league.rawValue,
                    title: event.title,
                    detail: "\(event.channels.count) channel\(event.channels.count == 1 ? "" : "s")",
                    badge: "LIVE",
                    isSelected: selectedEventID == event.id
                ) {
                    selectedEventID = event.id
                    if let channel = event.channels.first(where: { $0.streamURL != nil }) {
                        session.watchSports(event: event, channel: channel)
                    }
                }
            }
        }
    }

    private var feedShelf: some View {
        HayReelSportsShelf(
            title: "Scores & Schedule",
            subtitle: session.feedLoading ? "Loading feeds…" : nil
        ) {
            ForEach(session.visibleFeedGames.prefix(24)) { game in
                HayReelSportsEventCard(
                    league: game.league.rawValue,
                    title: game.title,
                    detail: scoreLine(for: game),
                    badge: game.isLive ? "LIVE" : game.state == .final ? "FINAL" : nil,
                    isSelected: selectedGameID == game.id
                ) {
                    selectedGameID = game.id
                    if let event = game.watchEvent(), let channel = event.channels.first {
                        session.watchSports(event: event, channel: channel)
                    }
                }
            }
        }
    }

    private var guideShelf: some View {
        HayReelSportsShelf(
            title: "From Your Guide",
            subtitle: session.upcomingSportsEvents.isEmpty && session.liveSportsEvents.isEmpty
                ? "Guide-backed games appear when EPG titles match known leagues."
                : nil
        ) {
            ForEach(filteredGuideEvents.prefix(24)) { event in
                HayReelSportsEventCard(
                    league: event.league.rawValue,
                    title: event.title,
                    detail: event.start.formatted(date: .abbreviated, time: .shortened),
                    badge: event.isLive(at: .now) ? "LIVE" : nil,
                    isSelected: selectedEventID == event.id
                ) {
                    selectedEventID = event.id
                    session.selectedTab = .liveTV
                }
            }
        }
    }

    private var filteredLiveEvents: [SportsEvent] {
        guard let selectedLeague = session.selectedLeague else { return session.liveSportsEvents }
        return session.liveSportsEvents.filter { $0.league == selectedLeague }
    }

    private var filteredGuideEvents: [SportsEvent] {
        let events = session.liveSportsEvents + session.upcomingSportsEvents
        guard let selectedLeague = session.selectedLeague else { return events }
        return events.filter { $0.league == selectedLeague }
    }

    private func scoreLine(for game: SportsFeedGame) -> String {
        let score: String
        if let away = game.awayScore, let home = game.homeScore {
            score = "\(away) – \(home)"
        } else {
            score = game.start.formatted(date: .omitted, time: .shortened)
        }
        let status = game.status
            ?? (game.state == .live ? "In progress" : (game.broadcast ?? game.venue ?? ""))
        return [score, status].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
