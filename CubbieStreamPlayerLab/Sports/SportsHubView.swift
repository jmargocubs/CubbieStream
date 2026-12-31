import SwiftUI

private enum SportsWatchTab: String, CaseIterable {
    case watch = "Watch", details = "Details", guide = "Guide"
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
    @State private var manualGame: SportsFeedGame?
    @State private var manualEvent: SportsEvent?
    @State private var channelQuery = ""
    @State private var now = Date.now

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

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                header
                if let game = selectedFeedGame { feedWatching(game) }
                if let event = selectedEvent { watching(event) }
                filters
                DatePicker("Schedule", selection: $store.selectedDay, displayedComponents: .date)
                if store.selectedLeague == .soccer { soccerCompetitionPicker }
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
        .navigationTitle("Sports")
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
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if Task.isCancelled { break }
                now = .now
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                if Task.isCancelled { break }
                await store.loadFeed(listings: listings, now: store.selectedDay)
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
        selectedWatchTab = .watch
        if !store.feedStale, let event = game.watchEvent(now: now),
           let channel = event.channels.first(where: { $0.streamURL != nil }) {
            watch(channel, in: event)
        } else if playback.presentation == .inline {
            playback.minimize()
        }
        Task { await store.loadDetail(for: game) }
    }

    private func compactScoreCard(_ game: SportsFeedGame, width: CGFloat) -> some View {
        Button { selectFeedGame(game) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(game.league.rawValue.uppercased())
                        .font(.caption2.bold())
                        .foregroundStyle(HayReelColor.secondaryText)
                    Spacer()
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
                    } else {
                        Text(game.start.formatted(date: .omitted, time: .shortened))
                            .font(.caption2)
                            .foregroundStyle(HayReelColor.secondaryText)
                    }
                }
                scoreLine(team: game.away, score: game.awayScore)
                scoreLine(team: game.home, score: game.homeScore)
                if let status = game.status, game.isLive && !store.feedStale {
                    Text(status)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.red.opacity(0.9))
                        .lineLimit(1)
                }
                if game.isLive && !store.feedStale {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                        Text(game.channels.isEmpty ? "Find stream" : "Watch")
                            .font(.caption2.weight(.semibold))
                        if !game.channels.isEmpty {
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

    private func scoreLine(team: String, score: String?) -> some View {
        HStack {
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
                scoreLine(team: game.away, score: game.awayScore)
                scoreLine(team: game.home, score: game.homeScore)
                if game.isLive && !store.feedStale {
                    Text(game.channels.isEmpty ? "No verified event stream in your guide" : "\(game.channels.count) matching stream(s)")
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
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
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(game.title).font(.title3.bold())
                Spacer()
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
            if selectedWatchTab == .watch {
                if game.isLive, !store.feedStale {
                    Button("Choose channel manually") { channelQuery = ""; manualGame = game }
                }
                if let event = (manualEvent?.id == game.id ? manualEvent : game.watchEvent(now: now)), !store.feedStale {
                    inlinePlayer(for: event)
                    ForEach(event.channels, id: \.sportsIdentity) { channel in
                        Button { watch(channel, in: event) } label: {
                            Label("Watch on \(channel.name)", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent).tint(HayReelColor.onSurface)
                    }
                } else if game.isLive {
                    Text("No event-specific stream verified. Browse your IPTV guide for channels.")
                        .font(.caption).foregroundStyle(HayReelColor.secondaryText)
                } else {
                    Text("Watch choices appear only for a source-reported live game with an event-specific guide match.")
                        .font(.caption).foregroundStyle(HayReelColor.secondaryText)
                }
            } else if selectedWatchTab == .guide {
                if service.providers.isEmpty {
                    Text("Add an IPTV provider in Live TV to see guide listings.")
                } else {
                    Text("Only event-specific channels above are watch candidates. Other guide listings are informational.")
                        .font(.caption).foregroundStyle(HayReelColor.secondaryText)
                    ForEach(store.visibleEvents.filter { $0.league == game.league }.prefix(8)) { event in
                        Button("\(event.title) · \(event.start.formatted(date: .abbreviated, time: .shortened))") {
                            selectedFeedID = nil
                            selectedEventID = event.id
                            store.clearDetail()
                            if playback.presentation == .inline { playback.minimize() }
                        }
                        .font(.subheadline)
                    }
                }
            } else {
                feedDetails(game)
            }
        }
        .padding(16)
        .background(HayReelColor.surfaceElevated, in: RoundedRectangle(cornerRadius: 18))
    }

    private func feedDetails(_ game: SportsFeedGame) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let competition = game.competition { Text(competition).font(.subheadline.weight(.semibold)) }
            if let round = game.round { Text(round).font(.caption).foregroundStyle(HayReelColor.secondaryText) }
            if let venue = game.venue { Label(venue, systemImage: "mappin") }
            if let broadcast = game.broadcast { Text("Listed broadcaster: \(broadcast)") }
            Text("Game data: \(game.source)").font(.caption).foregroundStyle(HayReelColor.secondaryText)
            if game.league == .atp || game.league == .wta {
                if !game.sets.isEmpty {
                    Text("ESPN SET SCORES").font(.headline)
                    ForEach(game.sets, id: \.number) { set in
                        HStack {
                            Text(set.away ?? "—").frame(maxWidth: .infinity, alignment: .leading)
                            Text("Set \(set.number)")
                            Text(set.home ?? "—").frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .font(.caption.monospacedDigit())
                    }
                }
                Text("Serve, return, ranking, and head-to-head statistics are unavailable from the enabled sources.")
                    .font(.caption).foregroundStyle(HayReelColor.secondaryText)
            }
            if store.detailLoading { ProgressView("Loading game details") }
            if store.detailStale { Text("Showing saved game details").font(.caption) }
            if let error = store.detailError {
                Text(error).font(.caption).foregroundStyle(HayReelColor.secondaryText)
            }
            if let detail = store.detail {
                if !detail.statistics.isEmpty {
                    Text("TEAM STATISTICS").font(.headline)
                    ForEach(detail.statistics, id: \.name) { stat in
                        HStack { Text(stat.away); Spacer(); Text(stat.name); Spacer(); Text(stat.home) }
                            .font(.caption)
                    }
                }
                if !detail.players.isEmpty {
                    Text("PLAYER BOX SCORE").font(.headline)
                    ForEach(detail.players.indices, id: \.self) { index in
                        VStack(alignment: .leading) {
                            Text("\(detail.players[index].name) · \(detail.players[index].team)").font(.subheadline)
                            Text(detail.players[index].line).font(.caption).foregroundStyle(HayReelColor.secondaryText)
                        }
                    }
                }
                if !detail.news.isEmpty {
                    Text("NEWS").font(.headline)
                    ForEach(detail.news.indices, id: \.self) { index in
                        if let url = detail.news[index].url { Link(detail.news[index].title, destination: url) }
                        else { Text(detail.news[index].title) }
                    }
                }
                if detail.statistics.isEmpty && detail.players.isEmpty && detail.news.isEmpty {
                    Text("No statistics or news reported for this game.")
                        .font(.caption).foregroundStyle(HayReelColor.secondaryText)
                }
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
                           let next = event.channels.first(where: { $0.id != current.id && $0.streamURL != nil }) {
                            Button("Try another stream") { watch(next, in: event) }
                                .buttonStyle(.borderedProminent).tint(HayReelColor.onSurface)
                        } else {
                            Button("Retry") { Task { await session.retry() } }
                                .buttonStyle(.borderedProminent).tint(HayReelColor.onSurface)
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
            watch(channel, in: event)
        } else if playback.presentation == .inline {
            playback.minimize()
        }
    }

    private func watch(_ channel: IPTVChannel, in event: SportsEvent) {
        guard let plan = SportsWatchPlan(channel: channel, event: event, now: now) else { return }
        if selectedFeedID == nil { selectedEventID = event.id }
        service.markWatched(channel)
        playback.startLive(channel: plan.channel, channels: plan.channels, inline: plan.inline)
    }
}

private extension IPTVChannel {
    var sportsIdentity: String { "\(providerID.uuidString)|\(id)" }
}
