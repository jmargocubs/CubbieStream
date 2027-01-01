import SwiftUI

/// Watching chrome tabs — behavior parity with Kyro X Feed/Game/Stats/News (HayReel labels).
private enum SportsWatchTab: String, CaseIterable {
    case watch = "Watch", game = "Game", stats = "Stats", news = "News"
}

/// Guide-backed feed and watch surface. The player remains the shared coordinator;
/// this view only mounts its existing inline video surface.
struct SportsHubView: View {
    let service: IPTVService
    @Environment(PlaybackCoordinator.self) private var playback
    @Bindable var store: SportsHubStore
    @State private var selectedEventID: String?
    @State private var selectedFeedID: String?
    @State private var selectedWatchTab: SportsWatchTab = .watch
    @State private var boxScoreTeam: SportsHubPresentation.BoxScoreTeam = .all
    @State private var manualGame: SportsFeedGame?
    @State private var manualEvent: SportsEvent?
    @State private var channelQuery = ""
    @State private var now = Date.now
    @State private var expandedStandingGroups: Set<String> = []
    /// When true and the selected league has favorite teams, league news shows only matching headlines.
    @State private var leagueNewsFavoritesOnly = false

    private var selectedEvent: SportsEvent? { store.events.first { $0.id == selectedEventID } }
    private var selectedFeedGame: SportsFeedGame? { store.feedGames.first { $0.id == selectedFeedID } }

    private var listings: [SportsListing] {
        service.channels.map { SportsListing(channel: $0, programs: service.programs(for: $0)) }
    }

    private var catalogRevision: String {
        "\(service.selectedProviderID?.uuidString ?? "none"):\(service.channels.count):\(service.programs.count)"
    }

    private var liveFeedGames: [SportsFeedGame] {
        store.visibleFeedGames.filter { $0.isLive && !store.feedStale }
    }

    private var scheduledFeedGames: [SportsFeedGame] {
        store.visibleFeedGames.filter { $0.state == .scheduled || ($0.isLive && store.feedStale) }
    }

    private var finalFeedGames: [SportsFeedGame] {
        store.visibleFeedGames.filter { $0.state == .final || $0.state == .postponed }
    }

    private var myTeamsGames: [SportsFeedGame] {
        store.visibleFeedGames.filter {
            store.favoriteTeams.contains(SportsHubStore.teamKey($0.away, league: $0.league))
                || store.favoriteTeams.contains(SportsHubStore.teamKey($0.home, league: $0.league))
        }
    }

    private var myLeaguesGames: [SportsFeedGame] {
        store.visibleFeedGames.filter { store.favoriteLeagues.contains($0.league.rawValue) }
    }

    /// True while a live feed game owns the shared player (any presentation).
    private var isWatchingLiveFeed: Bool {
        guard let game = selectedFeedGame, game.isLive, !store.feedStale else { return false }
        switch playback.presentation {
        case .inline, .fullscreen, .mini, .pictureInPicture: return true
        case .inactive: return false
        }
    }

    private var liveWatchRefreshKey: String {
        isWatchingLiveFeed ? "live:\(selectedFeedID ?? "")" : "idle"
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                header
                if let game = selectedFeedGame { feedWatching(game) }
                if let event = selectedEvent { watching(event) }
                filters
                scheduleDayPicker
                if store.selectedLeague == .soccer { soccerCompetitionPicker }
                standingsSection
                leagueNewsSection
                favoritesShelves
                scoreboardShelves
                if !service.providers.isEmpty {
                    if store.isShowingCachedGuide {
                        Label("Showing earlier guide listings while the schedule updates", systemImage: "clock.arrow.circlepath")
                            .font(.caption).foregroundStyle(HayReelColor.secondaryText)
                    }
                    if store.visibleEvents.isEmpty {
                        Text("No additional matchups in your IPTV guide.")
                            .font(.subheadline).foregroundStyle(HayReelColor.secondaryText)
                    } else {
                        shelfTitle("FROM YOUR GUIDE")
                        ForEach(store.visibleEvents) { event in
                            eventCard(event)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .background(HayReelColor.background)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $manualGame) { game in
            NavigationStack {
                List {
                    Text("Manual selection — channel contents are not verified as this event.").font(.caption)
                    ForEach(service.channels.filter {
                        $0.streamURL != nil && (channelQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(channelQuery))
                    }.prefix(100), id: \.sportsIdentity) { channel in
                        Button(channel.name) {
                            guard game.isLive, !store.feedStale else { return }
                            let event = SportsEvent(id: game.id, league: game.league, title: game.title,
                                away: game.away, home: game.home, start: now.addingTimeInterval(-60),
                                end: now.addingTimeInterval(3600), channels: [channel])
                            manualEvent = event
                            watch(channel, in: event)
                            manualGame = nil
                        }
                    }
                }
                .searchable(text: $channelQuery, prompt: "Search your IPTV channels")
                .navigationTitle("Choose channel")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { manualGame = nil } } }
            }
            .haySheetChrome()
        }
        .task(id: catalogRevision) { refresh() }
        .task(id: "\(catalogRevision)|\(store.selectedLeague?.rawValue ?? "all")|\(store.selectedSoccerKey)|\(store.selectedDay)") {
            let focusing = store.pendingFocusGameID != nil
            if !focusing {
                selectedFeedID = nil
                store.clearDetail()
            }
            await store.loadFeed(listings: listings, now: store.selectedDay)
            applyPendingFocus()
        }
        .task(id: "standings|\(store.selectedLeague?.rawValue ?? "all")|\(store.selectedSoccerKey)") {
            expandedStandingGroups = []
            await store.loadStandings()
            if let standings = store.standings {
                expandedStandingGroups = SportsHubPresentation.initiallyExpandedStandingGroupIDs(
                    in: standings,
                    favoriteTeamKeys: store.favoriteTeams,
                    teamKey: SportsHubStore.teamKey)
            }
        }
        .task(id: "leagueNews|\(store.selectedLeague?.rawValue ?? "all")|\(store.selectedSoccerKey)") {
            await store.loadLeagueNews()
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if Task.isCancelled { break }
                now = .now
            }
        }
        .task(id: liveWatchRefreshKey) {
            let watchingLive = isWatchingLiveFeed
            let seconds = watchingLive
                ? SportsHubPresentation.liveWatchFeedRefreshSeconds
                : SportsHubPresentation.idleFeedRefreshSeconds
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                if Task.isCancelled { break }
                now = .now
                await store.loadFeed(listings: listings, now: store.selectedDay)
                if watchingLive, let game = selectedFeedGame, game.isLive, !store.feedStale {
                    await store.refreshDetail(for: game)
                }
            }
        }
        .onChange(of: store.pendingFocusGameID) { _, id in
            guard id != nil else { return }
            applyPendingFocus()
        }
        .onChange(of: service.selectedProviderID) { _, _ in
            selectedEventID = nil
            manualEvent = nil
            selectedFeedID = nil
            store.clearDetail()
            if playback.presentation == .inline { playback.minimize() }
        }
        .onDisappear {
            // The shared mini player keeps audio/video alive if another route is opened.
            if playback.presentation == .inline { playback.minimize() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("SPORTS")
                .font(.caption.bold()).tracking(2)
                .foregroundStyle(HayReelColor.secondaryText)
            Text("Scores & live games").font(.largeTitle.bold()).foregroundStyle(HayReelColor.onSurface)
            Text("Free sports data · Streams from your IPTV providers")
                .font(.subheadline).foregroundStyle(HayReelColor.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var leagueNewsSection: some View {
        if let league = store.selectedLeague {
            let favoriteNames = SportsHubPresentation.favoriteTeamNames(
                from: store.favoriteTeams, league: league)
            let prioritized = SportsHubPresentation.prioritizedLeagueNews(
                store.leagueNews,
                favoriteTeamNames: favoriteNames,
                favoritesOnly: leagueNewsFavoritesOnly,
                limit: 6)
            let favoriteMatchCount = store.leagueNews.filter {
                SportsHubPresentation.articleMentionsFavorite($0, teamNames: favoriteNames)
            }.count
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    shelfTitle(SportsHubPresentation.leagueNewsShelfTitle(for: league))
                    if let badge = SportsHubPresentation.leagueNewsFavoriteBadgeTitle(
                        matchCount: favoriteMatchCount
                    ) {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .tracking(0.4)
                            .foregroundStyle(HayReelColor.secondaryText)
                    }
                }
                if !favoriteNames.isEmpty, SportsFeedMapping.supportsLeagueNews(league) {
                    HStack(spacing: 8) {
                        leagueNewsFilterChip(
                            title: "All",
                            selected: !leagueNewsFavoritesOnly) {
                            leagueNewsFavoritesOnly = false
                        }
                        leagueNewsFilterChip(
                            title: "My teams",
                            selected: leagueNewsFavoritesOnly) {
                            leagueNewsFavoritesOnly = true
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("sports.leagueNews.filter")
                }
                if !SportsFeedMapping.supportsLeagueNews(league) {
                    Text("Headlines are not published for \(league.rawValue) on this feed.")
                        .font(.subheadline)
                        .foregroundStyle(HayReelColor.secondaryText)
                } else if store.leagueNewsLoading && store.leagueNews.isEmpty {
                    ProgressView("Loading headlines").tint(HayReelColor.onSurface)
                } else if let error = store.leagueNewsError, store.leagueNews.isEmpty {
                    Text(error).font(.caption).foregroundStyle(HayReelColor.secondaryText)
                } else if store.leagueNews.isEmpty {
                    Text("No league headlines right now.")
                        .font(.subheadline)
                        .foregroundStyle(HayReelColor.secondaryText)
                } else if prioritized.isEmpty, leagueNewsFavoritesOnly {
                    Text("No headlines mention your favorite teams right now.")
                        .font(.subheadline)
                        .foregroundStyle(HayReelColor.secondaryText)
                } else {
                    if store.leagueNewsStale {
                        Label("Saved headlines; feed may have changed", systemImage: "clock.arrow.circlepath")
                            .font(.caption).foregroundStyle(HayReelColor.secondaryText)
                    }
                    ForEach(Array(prioritized.enumerated()), id: \.offset) { _, article in
                        newsArticleCard(
                            article,
                            highlightFavorite: SportsHubPresentation.articleMentionsFavorite(
                                article, teamNames: favoriteNames))
                    }
                }
            }
            .onChange(of: league.rawValue) { _, _ in
                leagueNewsFavoritesOnly = false
            }
        }
    }

    private func leagueNewsFilterChip(
        title: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? HayReelColor.background : HayReelColor.onSurface)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(selected ? HayReelColor.onSurface : HayReelColor.surface)
                )
                .overlay(
                    Capsule().stroke(HayReelColor.outline.opacity(0.7), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var standingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            shelfTitle("STANDINGS")
            if store.selectedLeague == nil {
                Text("Choose a league above to load the current table.")
                    .font(.subheadline)
                    .foregroundStyle(HayReelColor.secondaryText)
            } else if let league = store.selectedLeague, !SportsFeedMapping.supportsStandings(league) {
                Text("Standings are not published for \(league.rawValue) on this feed.")
                    .font(.subheadline)
                    .foregroundStyle(HayReelColor.secondaryText)
            } else if store.standingsLoading && store.standings == nil {
                ProgressView("Loading standings").tint(HayReelColor.onSurface)
            } else if let error = store.standingsError, store.standings == nil {
                Text(error).font(.caption).foregroundStyle(HayReelColor.secondaryText)
            } else if let standings = store.standings {
                if store.standingsStale {
                    Label("Saved standings; table may have changed", systemImage: "clock.arrow.circlepath")
                        .font(.caption).foregroundStyle(HayReelColor.secondaryText)
                }
                ForEach(standings.groups) { group in
                    standingGroup(group, league: standings.league)
                }
            }
        }
    }

    private func standingGroup(_ group: SportsStandingGroup, league: SportsLeague) -> some View {
        let expanded = expandedStandingGroups.contains(group.id)
        let preview = SportsHubPresentation.collapsedStandingPreview(
            group: group,
            league: league,
            favoriteTeamKeys: store.favoriteTeams,
            teamKey: SportsHubStore.teamKey)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if expanded {
                    expandedStandingGroups.remove(group.id)
                } else {
                    expandedStandingGroups.insert(group.id)
                }
            } label: {
                HStack {
                    Text(group.name.uppercased())
                        .font(.caption.bold())
                        .tracking(0.8)
                        .foregroundStyle(HayReelColor.onSurface)
                    Spacer()
                    Text(expanded ? "Hide" : "\(group.teams.count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(HayReelColor.secondaryText)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(group.name) standings")
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")

            if expanded {
                VStack(spacing: 0) {
                    ForEach(Array(group.teams.enumerated()), id: \.element.id) { index, team in
                        standingRow(team, rank: index + 1, league: league)
                        if index < group.teams.count - 1 {
                            Divider().overlay(HayReelColor.outline.opacity(0.5))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(HayReelColor.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else if !preview.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(preview.enumerated()), id: \.element.team.id) { index, row in
                        standingRow(row.team, rank: row.rank, league: league)
                        if index < preview.count - 1 {
                            Divider().overlay(HayReelColor.outline.opacity(0.5))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(HayReelColor.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .opacity(0.92)
            }
        }
    }

    private func standingRow(_ team: SportsStandingTeam, rank: Int, league: SportsLeague) -> some View {
        let favorited = isFavoriteTeam(team.name, league: league)
        return Button {
            store.toggleTeam(team.name, league: league)
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Text("\(rank)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(HayReelColor.secondaryText)
                    .frame(width: 22, alignment: .trailing)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if favorited {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(HayReelColor.secondaryText)
                        }
                        Text(team.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HayReelColor.onSurface)
                            .lineLimit(1)
                        if let seed = team.seed {
                            Text("#\(seed)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(HayReelColor.secondaryText)
                        }
                    }
                    Text(SportsHubPresentation.secondaryStandingText(for: team, league: league))
                        .font(.caption2)
                        .foregroundStyle(HayReelColor.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(SportsHubPresentation.recordText(for: team, league: league))
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(HayReelColor.onSurface)
            }
            .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(team.name), \(SportsHubPresentation.recordText(for: team, league: league))")
        .accessibilityHint(favorited ? "Removes favorite" : "Adds favorite")
    }

    private var favoritesShelves: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !myTeamsGames.isEmpty {
                shelfTitle("MY TEAMS")
                VStack(spacing: 10) {
                    ForEach(myTeamsGames.prefix(12)) { game in
                        feedCard(game)
                    }
                }
            }
            if !myLeaguesGames.isEmpty {
                shelfTitle("MY LEAGUES")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(myLeaguesGames.prefix(16)) { game in
                            compactScoreCard(game, width: 220)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollClipDisabled()
            }
        }
    }

    private var scoreboardShelves: some View {
        VStack(alignment: .leading, spacing: 18) {
            if store.feedLoading && store.feedGames.isEmpty {
                ProgressView("Loading games").tint(HayReelColor.onSurface)
            }
            if store.feedStale {
                Label("Saved scores; live status may have changed", systemImage: "clock.arrow.circlepath")
                    .font(.caption).foregroundStyle(HayReelColor.secondaryText)
            }
            if let error = store.feedError {
                Text(error).font(.caption).foregroundStyle(HayReelColor.secondaryText)
            }
            if store.visibleFeedGames.isEmpty && !store.feedLoading {
                Text("No reported games for this day. Your IPTV guide may still have events.")
                    .font(.subheadline).foregroundStyle(HayReelColor.secondaryText)
            }
            if !liveFeedGames.isEmpty {
                shelfTitle("LIVE NOW")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(liveFeedGames) { game in
                            compactScoreCard(game, width: 228)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollClipDisabled()
            }
            if !scheduledFeedGames.isEmpty {
                shelfTitle("UPCOMING")
                VStack(spacing: 10) {
                    ForEach(scheduledFeedGames) { game in
                        feedCard(game)
                    }
                }
            }
            if !finalFeedGames.isEmpty {
                shelfTitle("FINAL")
                VStack(spacing: 10) {
                    ForEach(finalFeedGames) { game in
                        feedCard(game)
                    }
                }
            }
        }
    }

    private func applyPendingFocus() {
        guard let id = store.pendingFocusGameID else { return }
        if let game = store.feedGames.first(where: { $0.id == id })
            ?? store.homeGames.first(where: { $0.id == id }) {
            _ = store.consumePendingFocus()
            selectFeedGame(game)
            return
        }
        // Feed for this league/day has not arrived yet; keep the pending id for the next load.
    }

    private func shelfTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.bold())
            .tracking(1.2)
            .foregroundStyle(HayReelColor.secondaryText)
    }

    private func selectFeedGame(_ game: SportsFeedGame) {
        selectedEventID = nil
        manualEvent = nil
        selectedFeedID = game.id
        selectedWatchTab = defaultWatchTab(for: game)
        boxScoreTeam = .all
        if !store.feedStale, let event = game.watchEvent(now: now),
           let channel = event.channels.first(where: { $0.streamURL != nil }) {
            watch(channel, in: event, failover: true)
        } else if playback.presentation == .inline {
            playback.minimize()
        }
        Task { await store.loadDetail(for: game) }
    }

    private func defaultWatchTab(for game: SportsFeedGame) -> SportsWatchTab {
        if game.isLive { return .watch }
        if game.state == .scheduled { return .game }
        return .stats
    }

    private func compactScoreCard(_ game: SportsFeedGame, width: CGFloat) -> some View {
        Button { selectFeedGame(game) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(game.league.rawValue.uppercased())
                        .font(.caption2.bold())
                        .foregroundStyle(HayReelColor.secondaryText)
                    Spacer(minLength: 4)
                    gameStatusChip(game)
                }
                scoreLine(team: game.away, score: game.awayScore, favorited: isFavoriteTeam(game.away, league: game.league))
                scoreLine(team: game.home, score: game.homeScore, favorited: isFavoriteTeam(game.home, league: game.league))
                if let status = game.status, game.isLive && !store.feedStale {
                    Text(status)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.red.opacity(0.9))
                        .lineLimit(1)
                } else if game.state == .scheduled,
                          let countdown = SportsHubPresentation.countdown(until: game.start, now: now) {
                    Text(countdown)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(HayReelColor.secondaryText)
                        .lineLimit(1)
                }
                if let sets = SportsHubPresentation.tennisSetsLine(for: game) {
                    Text(sets)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(HayReelColor.secondaryText)
                        .lineLimit(1)
                }
                if game.isLive && !store.feedStale {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                        Text(game.channels.isEmpty ? "Find stream" : "Watch")
                            .font(.caption2.weight(.semibold))
                        if let best = game.bestStreamConfidence {
                            Text("· \(best.label)")
                                .font(.caption2)
                                .foregroundStyle(HayReelColor.secondaryText)
                        } else if !game.channels.isEmpty {
                            Text("· \(game.channels.count)")
                                .font(.caption2)
                                .foregroundStyle(HayReelColor.secondaryText)
                        }
                    }
                    .foregroundStyle(HayReelColor.onSurface)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(HayReelColor.chromeRestingFill))
                    .overlay(Capsule().stroke(HayReelColor.outline, lineWidth: 1))
                }
            }
            .foregroundStyle(HayReelColor.onSurface)
            .padding(14)
            .frame(width: width, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(HayReelColor.surfaceElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(game.isLive && !store.feedStale ? Color.red.opacity(0.45) : HayReelColor.outline,
                            lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(game.away) versus \(game.home)")
    }

    private func gameStatusChip(_ game: SportsFeedGame) -> some View {
        Group {
            if game.isLive && !store.feedStale {
                Text("LIVE")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.red))
            } else if game.state == .final {
                Text("FINAL")
                    .font(.caption2.bold())
                    .foregroundStyle(HayReelColor.secondaryText)
            } else if game.state == .postponed {
                Text("PPD")
                    .font(.caption2.bold())
                    .foregroundStyle(HayReelColor.secondaryText)
            } else {
                Text(game.start.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(HayReelColor.secondaryText)
            }
        }
    }

    private func isFavoriteTeam(_ name: String, league: SportsLeague) -> Bool {
        store.favoriteTeams.contains(SportsHubStore.teamKey(name, league: league))
    }

    private func scoreLine(team: String, score: String?, favorited: Bool = false) -> some View {
        HStack(spacing: 6) {
            if favorited {
                Image(systemName: "star.fill")
                    .font(.caption2)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .accessibilityHidden(true)
            }
            Text(team).font(.subheadline.weight(.semibold)).lineLimit(1)
            Spacer(minLength: 8)
            if let score {
                Text(score).font(.subheadline.weight(.bold).monospacedDigit())
            }
        }
    }

    private func feedCard(_ game: SportsFeedGame) -> some View {
        Button { selectFeedGame(game) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(game.league.rawValue.uppercased())
                        .font(.caption.bold())
                        .foregroundStyle(HayReelColor.secondaryText)
                    Spacer()
                    if game.isLive && !store.feedStale {
                        Text(game.status ?? "LIVE")
                            .font(.caption.bold())
                            .foregroundStyle(.red)
                    } else if game.state == .final {
                        Text(game.status ?? "FINAL")
                            .font(.caption.bold())
                            .foregroundStyle(HayReelColor.secondaryText)
                    } else if let countdown = SportsHubPresentation.countdown(until: game.start, now: now) {
                        Text(countdown)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(HayReelColor.secondaryText)
                    } else {
                        Text(game.status ?? game.start.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(HayReelColor.secondaryText)
                    }
                }
                if let competition = game.competition {
                    Text([competition, game.round].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
                scoreLine(team: game.away, score: game.awayScore, favorited: isFavoriteTeam(game.away, league: game.league))
                scoreLine(team: game.home, score: game.homeScore, favorited: isFavoriteTeam(game.home, league: game.league))
                if let sets = SportsHubPresentation.tennisSetsLine(for: game) {
                    Text(sets)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(HayReelColor.secondaryText)
                        .lineLimit(1)
                }
                if game.isLive && !store.feedStale, let matchLine = SportsHubPresentation.liveNowMatchLine(for: game) {
                    Text(matchLine)
                        .font(.caption)
                        .foregroundStyle(game.bestStreamConfidence == .high ? Color.red.opacity(0.9) : HayReelColor.secondaryText)
                } else if game.state == .scheduled, let broadcast = game.broadcast {
                    Text("Listed: \(broadcast)")
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(HayReelColor.onSurface)
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(HayReelColor.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(game.isLive && !store.feedStale ? Color.red.opacity(0.35) : HayReelColor.outline.opacity(0.7),
                            lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func feedWatching(_ game: SportsFeedGame) -> some View {
        let relatedLive = liveFeedGames.filter { $0.id != game.id && $0.league == game.league }
        let isNowWatching = game.isLive && !store.feedStale && playback.presentation == .inline
            && (manualEvent?.id == game.id || game.watchEvent(now: now) != nil)
        return VStack(alignment: .leading, spacing: 12) {
            if isNowWatching {
                nowWatchingChrome(game)
            }
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(game.title).font(.title3.bold())
                    pinnedScoreHeader(game)
                }
                Spacer(minLength: 8)
                Button {
                    selectedFeedID = nil
                    store.clearDetail()
                    if playback.presentation == .inline { playback.minimize() }
                } label: { Image(systemName: "xmark.circle.fill") }
                .accessibilityLabel("Close game details")
            }
            HStack {
                Button { store.toggleLeague(game.league) } label: {
                    Label(game.league.rawValue, systemImage: store.favoriteLeagues.contains(game.league.rawValue) ? "star.fill" : "star")
                }
                Menu("Teams") {
                    ForEach([game.away, game.home], id: \.self) { team in
                        Button { store.toggleTeam(team, league: game.league) } label: {
                            Label(team, systemImage: store.favoriteTeams.contains(SportsHubStore.teamKey(team, league: game.league)) ? "star.fill" : "star")
                        }
                    }
                }
            }.font(.caption)
            HStack(spacing: 0) {
                ForEach(SportsWatchTab.allCases, id: \.self) { tab in
                    Button {
                        selectedWatchTab = tab
                        if tab != .watch && playback.presentation == .inline { playback.minimize() }
                    } label: {
                        VStack(spacing: 6) {
                            Text(tab.rawValue).font(.subheadline.weight(.semibold))
                            Capsule().fill(selectedWatchTab == tab ? HayReelColor.onSurface : .clear)
                                .frame(height: 3)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .bottom)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selectedWatchTab == tab ? .isSelected : [])
                }
            }
            switch selectedWatchTab {
            case .watch:
                feedWatchTab(game, relatedLive: relatedLive)
            case .game:
                feedGameTab(game)
            case .stats:
                feedStatsTab(game)
            case .news:
                feedNewsTab(game)
            }
        }
        .padding(16)
        .background(HayReelColor.surfaceElevated, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder
    private func feedWatchTab(_ game: SportsFeedGame, relatedLive: [SportsFeedGame]) -> some View {
        if game.isLive, !store.feedStale {
            Button("Choose channel manually") { channelQuery = ""; manualGame = game }
        }
        if let event = (manualEvent?.id == game.id ? manualEvent : game.watchEvent(now: now)), !store.feedStale {
            inlinePlayer(for: event)
            let candidates = rankedCandidates(for: game, event: event)
            liveNowDiagnosticsPanel(
                game: game,
                candidates: candidates,
                event: event)
            ForEach(candidates) { candidate in
                Button { watch(candidate.channel, in: event, failover: true) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Watch on \(candidate.channel.name)", systemImage: "play.fill")
                        Text(SportsHubPresentation.confidenceCaption(for: candidate))
                            .font(.caption2)
                            .foregroundStyle(HayReelColor.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderedProminent).tint(HayReelColor.onSurface)
            }
        } else if game.isLive {
            Text("No event-specific stream verified. Browse your IPTV guide for channels.")
                .font(.caption).foregroundStyle(HayReelColor.secondaryText)
        } else if game.state == .scheduled {
            Text("Watch opens when this game is live and your guide lists an event-specific match.")
                .font(.caption).foregroundStyle(HayReelColor.secondaryText)
            Button("Open Game") { selectedWatchTab = .game }
                .font(.caption.weight(.semibold))
        } else {
            Text("Watch choices appear only for a source-reported live game with an event-specific guide match.")
                .font(.caption).foregroundStyle(HayReelColor.secondaryText)
        }
        if !relatedLive.isEmpty {
            Text("OTHER LIVE · \(game.league.rawValue.uppercased())")
                .font(.caption.bold())
                .tracking(1.0)
                .foregroundStyle(HayReelColor.secondaryText)
                .padding(.top, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(relatedLive.prefix(6)) { other in
                        compactScoreCard(other, width: 200)
                    }
                }
            }
            .scrollClipDisabled()
        }
        let guideEvents = store.visibleEvents.filter { $0.league == game.league }.prefix(6)
        if !guideEvents.isEmpty {
            Text("FROM YOUR GUIDE")
                .font(.caption.bold())
                .tracking(1.0)
                .foregroundStyle(HayReelColor.secondaryText)
                .padding(.top, 4)
            Text("Event-specific streams above are watch candidates. Other listings are informational.")
                .font(.caption2)
                .foregroundStyle(HayReelColor.secondaryText)
            ForEach(Array(guideEvents)) { event in
                Button("\(event.title) · \(event.start.formatted(date: .abbreviated, time: .shortened))") {
                    selectedFeedID = nil
                    selectedEventID = event.id
                    store.clearDetail()
                    if playback.presentation == .inline { playback.minimize() }
                }
                .font(.subheadline)
            }
        } else if service.providers.isEmpty {
            Text("Add an IPTV provider in Live TV to see guide listings.")
                .font(.caption)
                .foregroundStyle(HayReelColor.secondaryText)
        }
    }

    @ViewBuilder
    private func feedGameTab(_ game: SportsFeedGame) -> some View {
        if game.state == .scheduled {
            pregamePanel(game)
        }
        matchupStandingsPanel(for: game)
        if let competition = game.competition {
            Text(competition).font(.subheadline.weight(.semibold))
        }
        if let round = game.round {
            Text(round).font(.caption).foregroundStyle(HayReelColor.secondaryText)
        }
        if game.state != .scheduled {
            if let venue = game.venue { Label(venue, systemImage: "mappin") }
            if let broadcast = game.broadcast { Text("Listed broadcaster: \(broadcast)") }
        }
        Text("Game data: \(game.source)").font(.caption).foregroundStyle(HayReelColor.secondaryText)
        if game.league == .atp || game.league == .wta {
            tennisSetsPanel(game)
        }
        if store.detailLoading { ProgressView("Loading game details") }
        if store.detailStale {
            Text("Showing saved game details").font(.caption).foregroundStyle(HayReelColor.secondaryText)
        }
        if let error = store.detailError {
            Text(error).font(.caption).foregroundStyle(HayReelColor.secondaryText)
        }
        let leaders = SportsHubPresentation.highlightedPlayers(
            from: store.detail, away: game.away, home: game.home)
        if !leaders.isEmpty {
            Text(game.state == .scheduled ? "PREGAME LEADERS" : "KEY PLAYERS")
                .font(.headline)
            ForEach(Array(leaders.enumerated()), id: \.offset) { _, player in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(player.name) · \(player.team)").font(.subheadline.weight(.semibold))
                    Text(player.line).font(.caption).foregroundStyle(HayReelColor.secondaryText)
                }
            }
        } else if store.detail != nil, game.state == .scheduled {
            Text("Pregame leaders appear when ESPN publishes player lines for this event.")
                .font(.caption).foregroundStyle(HayReelColor.secondaryText)
        }
    }

    @ViewBuilder
    private func feedStatsTab(_ game: SportsFeedGame) -> some View {
        if store.detailLoading { ProgressView("Loading statistics") }
        if store.detailStale {
            Text("Showing saved statistics").font(.caption).foregroundStyle(HayReelColor.secondaryText)
        }
        if let error = store.detailError, store.detail == nil {
            Text(error).font(.caption).foregroundStyle(HayReelColor.secondaryText)
        }
        if game.league == .atp || game.league == .wta {
            tennisSetsPanel(game)
            Text("Serve, return, ranking, and head-to-head statistics are unavailable from the enabled sources.")
                .font(.caption).foregroundStyle(HayReelColor.secondaryText)
        }
        if let detail = store.detail {
            if !detail.statistics.isEmpty {
                Text("TEAM STATISTICS").font(.headline)
                HStack {
                    Text(game.away).font(.caption2.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                    Text("Stat").font(.caption2).foregroundStyle(HayReelColor.secondaryText)
                    Text(game.home).font(.caption2.weight(.semibold)).frame(maxWidth: .infinity, alignment: .trailing)
                }
                ForEach(detail.statistics, id: \.name) { stat in
                    teamStatRow(stat)
                }
            }
            if !detail.players.isEmpty {
                Text("PLAYER BOX SCORE").font(.headline)
                boxScoreTeamPicker(away: game.away, home: game.home)
                let players = SportsHubPresentation.filteredPlayers(
                    detail.players, filter: boxScoreTeam, away: game.away, home: game.home)
                if players.isEmpty {
                    Text("No players listed for this team filter.")
                        .font(.caption).foregroundStyle(HayReelColor.secondaryText)
                } else {
                    let columns = SportsHubPresentation.boxScoreColumnLabels(from: players)
                    if columns.isEmpty {
                        ForEach(Array(players.enumerated()), id: \.offset) { _, player in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(player.name) · \(player.team)").font(.subheadline)
                                Text(player.line).font(.caption).foregroundStyle(HayReelColor.secondaryText)
                            }
                        }
                    } else {
                        boxScoreTable(players: players, columns: columns)
                    }
                }
            }
            if detail.statistics.isEmpty && detail.players.isEmpty {
                Text(game.state == .scheduled
                     ? "Team stats and box scores appear when ESPN publishes them for this event."
                     : "No statistics reported for this game.")
                    .font(.caption).foregroundStyle(HayReelColor.secondaryText)
            }
        } else if !store.detailLoading, store.detailError == nil {
            Text("Statistics are unavailable for this game.")
                .font(.caption).foregroundStyle(HayReelColor.secondaryText)
        }
    }

    @ViewBuilder
    private func feedNewsTab(_ game: SportsFeedGame) -> some View {
        if store.detailLoading { ProgressView("Loading news") }
        if store.detailStale {
            Text("Showing saved headlines").font(.caption).foregroundStyle(HayReelColor.secondaryText)
        }
        if let error = store.detailError, store.detail == nil {
            Text(error).font(.caption).foregroundStyle(HayReelColor.secondaryText)
        }
        if let detail = store.detail {
            if detail.news.isEmpty {
                Text(game.state == .scheduled
                     ? "Headlines appear when ESPN publishes them for this event."
                     : "No headlines reported for this game.")
                    .font(.caption).foregroundStyle(HayReelColor.secondaryText)
            } else {
                Text("HEADLINES").font(.headline)
                ForEach(detail.news.indices, id: \.self) { index in
                    newsArticleCard(detail.news[index])
                }
            }
        } else if !store.detailLoading, store.detailError == nil {
            Text("News is unavailable for this game.")
                .font(.caption).foregroundStyle(HayReelColor.secondaryText)
        }
    }

    @ViewBuilder
    private func newsArticleCard(
        _ article: SportsFeedDetail.Article,
        highlightFavorite: Bool = false
    ) -> some View {
        let linked = article.url != nil
        let body = VStack(alignment: .leading, spacing: 4) {
            if highlightFavorite {
                Text("YOUR TEAM")
                    .font(.caption2.weight(.heavy))
                    .tracking(0.5)
                    .foregroundStyle(HayReelColor.secondaryText)
            }
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: highlightFavorite ? "star.fill" : "newspaper")
                    .font(.subheadline)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .padding(.top, 2)
                Text(article.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HayReelColor.onSurface)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if linked {
                    Image(systemName: "arrow.up.right.square")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HayReelColor.secondaryText)
                        .padding(.top, 2)
                        .accessibilityHidden(true)
                }
            }
            if let meta = SportsHubPresentation.newsMetaLine(for: article, now: now) {
                Text(meta)
                    .font(.caption2)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .padding(.leading, 28)
            }
            if let summary = article.summary, !summary.isEmpty {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .lineLimit(3)
                    .padding(.leading, 28)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(HayReelColor.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    highlightFavorite
                        ? HayReelColor.onSurface.opacity(0.35)
                        : HayReelColor.outline.opacity(0.7),
                    lineWidth: highlightFavorite ? 1.5 : 1)
        )

        let a11y = highlightFavorite
            ? "Your team. \(SportsHubPresentation.newsAccessibilityLabel(for: article, now: now))"
            : SportsHubPresentation.newsAccessibilityLabel(for: article, now: now)
        if let url = article.url {
            Link(destination: url) { body }
                .accessibilityLabel(a11y)
                .accessibilityHint("Opens in Safari")
        } else {
            body
                .accessibilityElement(children: .combine)
                .accessibilityLabel(a11y)
        }
    }


    private func boxScoreTable(
        players: [SportsFeedDetail.Player],
        columns: [String]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Player")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(HayReelColor.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(columns, id: \.self) { label in
                    Text(label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(HayReelColor.secondaryText)
                        .frame(width: 36, alignment: .trailing)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            ForEach(Array(players.enumerated()), id: \.offset) { _, player in
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(player.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(HayReelColor.onSurface)
                            .lineLimit(1)
                        if !player.team.isEmpty {
                            Text(player.team)
                                .font(.caption2)
                                .foregroundStyle(HayReelColor.secondaryText)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(columns, id: \.self) { label in
                        Text(SportsHubPresentation.boxScoreValue(for: player, label: label))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(HayReelColor.onSurface)
                            .frame(width: 36, alignment: .trailing)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(player.name). \(player.line)")
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(HayReelColor.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(HayReelColor.outline.opacity(0.7), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func tennisSetsPanel(_ game: SportsFeedGame) -> some View {
        if !game.sets.isEmpty {
            Text("SET SCORES").font(.headline)
            ForEach(game.sets, id: \.number) { set in
                HStack {
                    Text(set.away ?? "—").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Set \(set.number)")
                    Text(set.home ?? "—").frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(.caption.monospacedDigit())
            }
        } else if let line = SportsHubPresentation.tennisSetsLine(for: game) {
            Text(line).font(.caption.monospacedDigit())
        }
    }

    private func liveNowDiagnosticsPanel(
        game: SportsFeedGame,
        candidates: [SportsStreamCandidate],
        event: SportsEvent
    ) -> some View {
        let ownsCurrent = playback.currentLiveChannel.map { active in
            event.channels.contains { $0.id == active.id && $0.providerID == active.providerID }
        } ?? false
        let lines = SportsHubPresentation.liveNowDiagnostics(
            game: game,
            candidates: candidates,
            currentChannel: ownsCurrent ? playback.currentLiveChannel : nil,
            failoverNote: playback.pictureInPictureMessage,
            feedUpdatedAt: store.feedUpdatedAt,
            now: now)
        return Group {
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("LIVE NOW")
                        .font(.caption2.bold())
                        .tracking(1.1)
                        .foregroundStyle(HayReelColor.secondaryText)
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption)
                            .foregroundStyle(HayReelColor.onSurface)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(HayReelColor.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(HayReelColor.outline.opacity(0.7), lineWidth: 1)
                )
                .accessibilityElement(children: .combine)
                .accessibilityLabel(lines.joined(separator: ". "))
            }
        }
    }

    private func nowWatchingChrome(_ game: SportsFeedGame) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("NOW WATCHING")
                    .font(.caption2.bold())
                    .tracking(1.1)
                    .foregroundStyle(Color.red.opacity(0.95))
                Text("\(game.away) \(game.awayScore ?? "—") · \(game.home) \(game.homeScore ?? "—")")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HayReelColor.onSurface)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(game.status ?? "LIVE")
                .font(.caption2.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.red))
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.red.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.red.opacity(0.35), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Now watching \(game.away) versus \(game.home), \(game.status ?? "live")")
    }

    private func pinnedScoreHeader(_ game: SportsFeedGame) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(game.away).font(.caption.weight(.semibold)).lineLimit(1)
                    Text(game.home).font(.caption.weight(.semibold)).lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(game.awayScore ?? "—").font(.caption.weight(.bold).monospacedDigit())
                    Text(game.homeScore ?? "—").font(.caption.weight(.bold).monospacedDigit())
                }
                if game.isLive && !store.feedStale {
                    Text(game.status ?? "LIVE")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.red))
                } else if game.state == .final {
                    Text("FINAL").font(.caption2.bold()).foregroundStyle(HayReelColor.secondaryText)
                } else if let countdown = SportsHubPresentation.countdown(until: game.start, now: now) {
                    Text(countdown).font(.caption2.weight(.semibold)).foregroundStyle(HayReelColor.secondaryText)
                }
            }
            if game.isLive && !store.feedStale, let updated = store.feedUpdatedAt {
                Text(SportsHubPresentation.scoreRefreshCaption(since: updated, now: now))
                    .font(.caption2)
                    .foregroundStyle(HayReelColor.secondaryText)
            }
        }
        .foregroundStyle(HayReelColor.onSurface)
        .padding(10)
        .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func matchupStandingsPanel(for game: SportsFeedGame) -> some View {
        Group {
            if let standings = store.standings, standings.league == game.league {
                let rows = SportsHubPresentation.matchupStandingRows(
                    in: standings, away: game.away, home: game.home)
                if !rows.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("IN THE TABLE")
                            .font(.caption.bold())
                            .tracking(1.2)
                            .foregroundStyle(HayReelColor.secondaryText)
                        ForEach(rows, id: \.team.id) { row in
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.team.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(HayReelColor.onSurface)
                                    Text(row.group)
                                        .font(.caption2)
                                        .foregroundStyle(HayReelColor.secondaryText)
                                }
                                Spacer(minLength: 8)
                                Text(SportsHubPresentation.recordText(for: row.team, league: standings.league))
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                if !SportsHubPresentation.secondaryStandingText(for: row.team, league: standings.league).isEmpty {
                                    Text(SportsHubPresentation.secondaryStandingText(for: row.team, league: standings.league))
                                        .font(.caption2)
                                        .foregroundStyle(HayReelColor.secondaryText)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            } else if SportsFeedMapping.supportsStandings(game.league), store.selectedLeague != game.league {
                Button("Show \(game.league.rawValue) standings") {
                    store.selectedLeague = game.league
                    if game.league == .soccer, let key = game.competitionKey {
                        store.selectedSoccerKey = key
                    }
                }
                .font(.caption.weight(.semibold))
            }
        }
    }

    private func pregamePanel(_ game: SportsFeedGame) -> some View {
        let facts = SportsHubPresentation.pregameFacts(for: game, now: now)
        return VStack(alignment: .leading, spacing: 10) {
            Text("PREGAME")
                .font(.caption.bold())
                .tracking(1.2)
                .foregroundStyle(HayReelColor.secondaryText)
            ForEach(facts, id: \.self) { line in
                Label(line, systemImage: pregameSymbol(for: line, game: game))
                    .font(.subheadline)
                    .foregroundStyle(HayReelColor.onSurface)
            }
            if facts.isEmpty {
                Text(game.start.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline)
            }
            Text("Favorite a team above to surface this matchup on Home.")
                .font(.caption)
                .foregroundStyle(HayReelColor.secondaryText)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func pregameSymbol(for line: String, game: SportsFeedGame) -> String {
        if line.hasPrefix("Starts") { return "clock" }
        if line == game.venue { return "mappin" }
        if line.hasPrefix("Listed:") { return "tv" }
        return "sportscourt"
    }

    private func boxScoreTeamPicker(away: String, home: String) -> some View {
        HStack(spacing: 8) {
            ForEach(SportsHubPresentation.BoxScoreTeam.allCases) { filter in
                let title: String = {
                    switch filter {
                    case .all: return "All"
                    case .away: return away
                    case .home: return home
                    }
                }()
                Button {
                    boxScoreTeam = filter
                } label: {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            Capsule().fill(boxScoreTeam == filter ? HayReelColor.onSurface : HayReelColor.chromeRestingFill)
                        )
                        .foregroundStyle(boxScoreTeam == filter ? HayReelColor.background : HayReelColor.onSurface)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(filter == .all ? "All players" : "\(title) players")
            }
        }
    }

    private func teamStatRow(_ stat: SportsFeedDetail.Statistic) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(stat.away).font(.caption.monospacedDigit()).frame(maxWidth: .infinity, alignment: .leading)
                Text(stat.name).font(.caption2).foregroundStyle(HayReelColor.secondaryText)
                Text(stat.home).font(.caption.monospacedDigit()).frame(maxWidth: .infinity, alignment: .trailing)
            }
            if let shares = SportsHubPresentation.comparisonShares(away: stat.away, home: stat.home) {
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        Capsule().fill(HayReelColor.onSurface.opacity(0.85))
                            .frame(width: max(4, geo.size.width * shares.away))
                        Capsule().fill(HayReelColor.secondaryText.opacity(0.45))
                            .frame(width: max(4, geo.size.width * shares.home))
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: 4)
            }
        }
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

    private var scheduleDayPicker: some View {
        let chips = SportsHubPresentation.scheduleDayChips(selectedDay: store.selectedDay, now: now)
        let onChipDay = chips.contains(where: \.isSelected)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(chips) { chip in
                    Button {
                        store.selectedDay = chip.day
                    } label: {
                        Text(chip.title)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 9)
                            .background(
                                chip.isSelected ? HayReelColor.onSurface : HayReelColor.surfaceElevated,
                                in: Capsule())
                            .overlay(Capsule().stroke(HayReelColor.outline, lineWidth: chip.isSelected ? 0 : 1))
                    }
                    .foregroundStyle(chip.isSelected ? HayReelColor.background : HayReelColor.onSurface)
                    .accessibilityLabel(chip.title)
                    .accessibilityAddTraits(chip.isSelected ? .isSelected : [])
                    .accessibilityIdentifier("sports.schedule.\(chip.id)")
                }
                Spacer(minLength: 0)
                if SportsHubPresentation.showsJumpToLive(selectedDay: store.selectedDay, now: now) {
                    Button("Jump to Live") {
                        store.selectedDay = SportsHubPresentation.startOfScheduleDay(now)
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelColor.onSurface)
                    .accessibilityIdentifier("sports.schedule.jumpToLive")
                }
            }
            if !onChipDay {
                Text(store.selectedDay.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HayReelColor.secondaryText)
            }
            DatePicker(
                "Other day",
                selection: $store.selectedDay,
                displayedComponents: .date)
            .labelsHidden()
            .tint(HayReelColor.onSurface)
            .accessibilityLabel("Choose another schedule day")
        }
    }

    private var soccerCompetitionPicker: some View {
        Picker("Competition", selection: $store.selectedSoccerKey) {
            ForEach(SportsSoccerRegistry.verified) { competition in
                Text("\(competition.name) · \(competition.region)").tag(competition.key)
            }
        }
        .pickerStyle(.menu)
        .tint(HayReelColor.onSurface)
        .accessibilityLabel("Soccer competition")
    }

    private func filter(_ title: String, league: SportsLeague?) -> some View {
        let selected = store.selectedLeague == league
        return Button { store.selectedLeague = league } label: {
            Text(title).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 13).padding(.vertical, 9)
                .background(selected ? HayReelColor.onSurface : HayReelColor.surfaceElevated, in: Capsule())
                .overlay(Capsule().stroke(HayReelColor.outline, lineWidth: selected ? 0 : 1))
        }
        .foregroundStyle(selected ? HayReelColor.background : HayReelColor.onSurface)
    }

    private func eventCard(_ event: SportsEvent) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(event.league.rawValue.uppercased())
                    .font(.caption.bold()).tracking(1.2).foregroundStyle(HayReelColor.onSurface)
                Spacer()
                if event.isLive(at: now) {
                    Label("Live", systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption.bold()).foregroundStyle(.red)
                } else {
                    Text(event.start, style: .date).font(.caption).foregroundStyle(HayReelColor.secondaryText)
                }
            }
            Button { select(event) } label: {
                HStack {
                    Text(event.title).font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
                .foregroundStyle(HayReelColor.onSurface)
            }.buttonStyle(.plain)
            HStack {
                Text(event.start, style: .time)
                Spacer()
                Text("\(event.channels.count) \(event.channels.count == 1 ? "stream" : "streams")")
            }
            .font(.caption).foregroundStyle(HayReelColor.secondaryText)
            if event.isLive(at: now), event.channels.count == 1, let channel = event.channels.first {
                Button { watch(channel, in: event) } label: {
                    Label("Watch on \(channel.name)", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(HayReelColor.onSurface)
                .disabled(channel.streamURL == nil)
            } else if event.isLive(at: now) {
                Menu {
                    ForEach(event.channels, id: \.sportsIdentity) { channel in
                        Button(channel.name) { watch(channel, in: event) }
                            .disabled(channel.streamURL == nil)
                    }
                } label: {
                    Label("Choose stream", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(HayReelColor.onSurface)
            } else {
                Text("Watch is available only while your guide lists this event as live.")
                    .font(.caption).foregroundStyle(HayReelColor.secondaryText)
            }
        }
        .padding(16)
        .background(HayReelColor.surfaceElevated, in: RoundedRectangle(cornerRadius: 18))
    }

    private func watching(_ event: SportsEvent) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.league.rawValue.uppercased())
                        .font(.caption.bold()).foregroundStyle(HayReelColor.onSurface)
                    Text(event.title).font(.title3.bold()).foregroundStyle(HayReelColor.onSurface)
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
            .font(.caption).foregroundStyle(HayReelColor.secondaryText)
            if event.channels.count > 1, event.isLive(at: now) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(event.channels, id: \.sportsIdentity) { channel in
                            Button(channel.name) { watch(channel, in: event) }
                                .buttonStyle(.bordered)
                                .tint(HayReelColor.onSurface)
                                .disabled(channel.streamURL == nil)
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            Text("Guide details")
                .font(.headline).foregroundStyle(HayReelColor.onSurface)
            Text("Matchup and time are supplied by your IPTV guide. Scores, box scores, statistics, and news are unavailable without an approved sports data source.")
                .font(.subheadline).foregroundStyle(HayReelColor.secondaryText)
        }
        .padding(16)
        .background(HayReelColor.surfaceElevated, in: RoundedRectangle(cornerRadius: 18))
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
                           let next = event.channels.first(where: {
                               ($0.id != current.id || $0.providerID != current.providerID) && $0.streamURL != nil
                           }) {
                            Button("Try another stream") { watch(next, in: event, failover: true) }
                                .buttonStyle(.borderedProminent).tint(HayReelColor.onSurface)
                        } else {
                            Button("Retry") { Task { await session.retry() } }
                                .buttonStyle(.borderedProminent).tint(HayReelColor.onSurface)
                        }
                    }
                    .foregroundStyle(.white).padding(16).background(.black.opacity(0.78))
                } else if let note = playback.pictureInPictureMessage,
                          note.localizedCaseInsensitiveContains("Trying next stream") {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(.black.opacity(0.65))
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
                        Button { playback.startPictureInPicture() } label: {
                            Image(systemName: "pip.enter")
                        }.accessibilityLabel("Picture in Picture")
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
        store.update(providerID: service.selectedProviderID ?? service.providers.first?.id, listings: listings)
        if let selectedEventID, !store.events.contains(where: { $0.id == selectedEventID }) {
            self.selectedEventID = nil
            if playback.presentation == .inline { playback.minimize() }
        }
    }

    private func select(_ event: SportsEvent) {
        selectedEventID = event.id
        if event.isLive(at: now), let channel = event.channels.first(where: { $0.streamURL != nil }) {
            watch(channel, in: event, failover: true)
        } else if playback.presentation == .inline {
            playback.minimize()
        }
    }

    private func rankedCandidates(for game: SportsFeedGame, event: SportsEvent) -> [SportsStreamCandidate] {
        if !game.streamCandidates.isEmpty {
            return game.streamCandidates.filter { candidate in
                event.channels.contains { $0.id == candidate.channel.id && $0.providerID == candidate.channel.providerID }
            }
        }
        // Manual picks and guide-only events: treat listed streams as medium until re-scored.
        return event.channels.filter { $0.streamURL != nil }.map {
            SportsStreamCandidate(
                channel: $0,
                confidence: manualEvent?.id == game.id ? .low : .medium,
                evidence: manualEvent?.id == game.id
                    ? "Manual pick — contents not verified as this event"
                    : "Listed event stream")
        }
    }

    private func watch(_ channel: IPTVChannel, in event: SportsEvent, failover: Bool = false) {
        guard let plan = SportsWatchPlan(channel: channel, event: event, now: now) else { return }
        if selectedFeedID == nil { selectedEventID = event.id }
        service.markWatched(channel)
        // Prefer the selected channel first, then remaining plan channels for failover order.
        let ordered = [plan.channel] + plan.channels.filter {
            $0.id != plan.channel.id || $0.providerID != plan.channel.providerID
        }
        playback.startLive(
            channel: plan.channel, channels: ordered, inline: plan.inline,
            autoFailover: failover)
    }
}

private extension IPTVChannel {
    var sportsIdentity: String { "\(providerID.uuidString)|\(id)" }
}
