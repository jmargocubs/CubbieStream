import SwiftUI

/// Sports hub for tvOS: league filters, My Teams / My Leagues, live/upcoming shelves,
/// scoreboard feed, and guide-backed matchups. Fresh focus UI over shared Sports types.
struct HayReelSportsHubView: View {
    @Environment(HayReelSession.self) private var session
    /// When true and the selected league has favorite teams, league news shows only matching headlines.
    @State private var leagueNewsFavoritesOnly = false
    /// Scores & Schedule focus: All / My teams / My leagues.
    @State private var scheduleFocus: SportsHubPresentation.ScheduleFocusFilter = .all
    /// Scores & Schedule status skim: All / Live / Upcoming / Final.
    @State private var scheduleStatus: SportsHubPresentation.ScheduleStatusFilter = .all
    /// Scores & Schedule evening skim (tip-offs at/after 5 PM on the selected day).
    @State private var scheduleTonightOnly = false

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 32) {
                header
                nowWatchingStrip
                recentlyWatchedShelf
                startingSoonShelf
                liveNowEntry
                scheduleDayStrip
                leagueFilters
                myTeamsShelf
                myLeaguesShelf
                liveShelf
                sameLeagueLiveShelf
                feedShelf
                HayReelSportsStandingsSection()
                leagueNewsShelf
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
        .task(id: "leagueNews|\(session.selectedLeague?.rawValue ?? "all")|\(session.selectedSoccerKey)") {
            await session.loadLeagueNews()
        }
        .onChange(of: session.selectedLeague) { _, _ in
            scheduleFocus = .all
            scheduleStatus = .all
            scheduleTonightOnly = false
            Task { await session.refreshSportsFeed() }
        }
        .onChange(of: session.selectedSportsDay) { _, _ in
            scheduleStatus = .all
            scheduleTonightOnly = false
        }
        .onChange(of: session.selectedSoccerKey) { _, _ in
            Task { await session.refreshSportsFeed() }
        }
        .onChange(of: scheduleFocus) { _, _ in
            scheduleStatus = .all
        }
        .onChange(of: session.favoriteTeams) { _, teams in
            if teams.isEmpty {
                if scheduleFocus == .myTeams {
                    scheduleFocus = .all
                }
                leagueNewsFavoritesOnly = false
            }
        }
        .onChange(of: session.favoriteLeagues) { _, leagues in
            if leagues.isEmpty, scheduleFocus == .myLeagues {
                scheduleFocus = .all
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sports Hub")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(scheduleSubtitle)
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

    private var liveNowSummary: SportsHubPresentation.LiveNowBoardSummary {
        SportsHubPresentation.liveNowSummary(from: session.feedGames)
    }

    private var liveNowEntry: some View {
        NavigationLink {
            HayReelSportsLiveNowView()
        } label: {
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Live Now Diagnostics")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(HayReelTheme.textPrimary)
                    Text(liveNowSummary.headline)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(HayReelTheme.accent)
                    Text(liveNowSummary.detail)
                        .font(.callout)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 12)
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.largeTitle)
                    .foregroundStyle(HayReelTheme.live)
            }
            .padding(28)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
            .background(HayReelTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(HayReelTheme.live.opacity(0.4), lineWidth: 1)
            )
        }
        .buttonStyle(.card)
        .focusSection()
    }

    private var scheduleSubtitle: String {
        let day = session.selectedSportsDay.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        if session.isSportsDayToday {
            return "Scores, standings, and schedules for today (\(day)). Open Live Now for ranked stream evidence."
        }
        return "Schedule for \(day). Use Yesterday / Today / Tomorrow, or Jump to Live."
    }

    private var scheduleDayStrip: some View {
        let chips = SportsHubPresentation.scheduleDayChips(
            selectedDay: session.selectedSportsDay,
            now: .now
        )
        return VStack(alignment: .leading, spacing: 12) {
            HayReelSectionHeader(
                title: "Schedule",
                subtitle: session.feedLoading ? "Loading scoreboard…" : nil
            )
            HStack(spacing: 16) {
                ForEach(chips) { chip in
                    Button {
                        session.setSelectedSportsDay(chip.day)
                    } label: {
                        VStack(spacing: 6) {
                            Text(chip.title)
                                .font(.headline.weight(.bold))
                            Text(chip.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(HayReelTheme.textSecondary)
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 16)
                        .frame(minWidth: 140)
                    }
                    .buttonStyle(.card)
                    .tint(chip.isSelected ? HayReelTheme.accent : HayReelTheme.textSecondary)
                    .accessibilityAddTraits(chip.isSelected ? .isSelected : [])
                    .accessibilityIdentifier("sports.schedule.\(chip.id)")
                }

                if SportsHubPresentation.showsJumpToLive(selectedDay: session.selectedSportsDay) {
                    Button {
                        session.setSelectedSportsDay(SportsHubPresentation.startOfScheduleDay(.now))
                    } label: {
                        Label("Jump to Live", systemImage: "dot.radiowaves.left.and.right")
                            .font(.headline.weight(.bold))
                            .padding(.horizontal, 22)
                            .padding(.vertical, 16)
                    }
                    .buttonStyle(.card)
                    .tint(HayReelTheme.live)
                    .accessibilityIdentifier("sports.schedule.jumpToLive")
                }

                Spacer(minLength: 0)
            }

            // Extra days beyond Yesterday/Today/Tomorrow (kept for multi-day browse).
            let extraDays = session.sportsDayOptions.filter { day in
                !chips.contains { SportsHubPresentation.isSameScheduleDay($0.day, day) }
            }
            if !extraDays.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        ForEach(extraDays, id: \.timeIntervalSince1970) { day in
                            let selected = Calendar.current.isDate(day, inSameDayAs: session.selectedSportsDay)
                            Button {
                                session.setSelectedSportsDay(day)
                            } label: {
                                VStack(spacing: 6) {
                                    Text(day.formatted(.dateTime.weekday(.abbreviated)))
                                        .font(.caption.weight(.bold))
                                    Text(day.formatted(.dateTime.month(.abbreviated).day()))
                                        .font(.headline)
                                }
                                .padding(.horizontal, 20)
                                .padding(.vertical, 14)
                                .frame(minWidth: 110)
                            }
                            .buttonStyle(.card)
                            .tint(selected ? HayReelTheme.accent : HayReelTheme.textSecondary)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .focusSection()
    }

    private var recentlyWatchedShelf: some View {
        let cards = session.sportsRecentlyWatchedCards()
        return VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: SportsHubPresentation.recentlyWatchedShelfTitle,
                subtitle: cards.isEmpty
                    ? SportsHubPresentation.recentlyWatchedEmptySubtitle
                    : SportsHubPresentation.recentlyWatchedShelfSubtitle(count: cards.count)
            )
            if cards.isEmpty {
                Text("Open Scores & Schedule or Live Now to start a history.")
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .accessibilityIdentifier("hayreel.sports.recentlyWatched.empty")
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(cards) { card in
                            Button {
                                session.openRecentlyWatchedCard(card)
                            } label: {
                                recentlyWatchedCard(card)
                            }
                            .buttonStyle(.card)
                            .accessibilityLabel(card.accessibilityLabel)
                            .accessibilityIdentifier(
                                "hayreel.sports.recentlyWatched.\(card.id)"
                            )
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .focusSection()
        .accessibilityIdentifier("hayreel.sports.recentlyWatched")
    }

    private func recentlyWatchedCard(
        _ card: SportsHubPresentation.RecentlyWatchedCard
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let badge = card.badge {
                    Text(badge)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(
                            badge == "LIVE" ? HayReelTheme.live : HayReelTheme.accent
                        )
                } else {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.accent)
                }
                Spacer()
                Text(card.league.rawValue)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            Text(card.title)
                .font(.headline)
                .foregroundStyle(HayReelTheme.textPrimary)
                .lineLimit(2)
            Text(card.detail)
                .font(.caption.weight(.semibold))
                .foregroundStyle(HayReelTheme.textSecondary)
                .lineLimit(2)
            Text(card.start.formatted(date: .omitted, time: .shortened))
                .font(.caption.monospacedDigit())
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        .padding(24)
        .frame(
            width: HayReelTheme.shelfCardWidth,
            height: HayReelTheme.shelfCardHeight,
            alignment: .topLeading
        )
        .background(
            HayReelTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(HayReelTheme.accent.opacity(0.35), lineWidth: 1)
        )
    }

    private var startingSoonShelf: some View {
        let cards = session.sportsTipOffReminderCards()
        return VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: SportsHubPresentation.startingSoonShelfTitle,
                subtitle: cards.isEmpty
                    ? SportsHubPresentation.startingSoonEmptySubtitle
                    : SportsHubPresentation.startingSoonShelfSubtitle(count: cards.count)
            )
            if cards.isEmpty {
                Text("Pin tip-offs from Scores & Schedule or matchup detail.")
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .accessibilityIdentifier("hayreel.sports.startingSoon.empty")
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(cards.prefix(12)) { card in
                            Button {
                                session.openTipOffReminderCard(card)
                            } label: {
                                tipOffReminderCard(card)
                            }
                            .buttonStyle(.card)
                            .contextMenu {
                                Button(role: .destructive) {
                                    _ = session.clearTipOffReminder(gameID: card.gameID)
                                } label: {
                                    Label(
                                        SportsHubPresentation.tipOffClearReminderButtonTitle,
                                        systemImage: "bell.slash"
                                    )
                                }
                            }
                            .accessibilityLabel(card.accessibilityLabel)
                            .accessibilityIdentifier(
                                "hayreel.sports.startingSoon.\(card.gameID)"
                            )
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .focusSection()
        .accessibilityIdentifier("hayreel.sports.startingSoon")
    }

    private func tipOffReminderCard(
        _ card: SportsHubPresentation.TipOffReminderCard
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let badge = card.badge {
                    Text(badge)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(
                            card.dueState == .due ? HayReelTheme.live : HayReelTheme.accent
                        )
                } else {
                    Image(systemName: "bell.fill")
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.accent)
                }
                Spacer()
                Text(card.league.rawValue)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            Text(card.title)
                .font(.headline)
                .foregroundStyle(HayReelTheme.textPrimary)
                .lineLimit(2)
            Text(card.statusLine)
                .font(.caption.weight(.semibold))
                .foregroundStyle(
                    card.dueState == .due || card.dueState == .startingSoon
                        ? HayReelTheme.live
                        : HayReelTheme.textSecondary
                )
                .lineLimit(2)
            Text(card.start.formatted(date: .omitted, time: .shortened))
                .font(.caption.monospacedDigit())
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        .padding(24)
        .frame(
            width: HayReelTheme.shelfCardWidth,
            height: HayReelTheme.shelfCardHeight,
            alignment: .topLeading
        )
        .background(
            HayReelTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(
                    card.dueState == .due
                        ? HayReelTheme.live.opacity(0.55)
                        : HayReelTheme.accent.opacity(0.35),
                    lineWidth: 1
                )
        )
    }

    @ViewBuilder
    private var nowWatchingStrip: some View {
        if let watching = session.nowWatchingSports {
            VStack(alignment: .leading, spacing: 12) {
                HayReelSectionHeader(
                    title: watching.isLive ? "Now Watching" : "Continue Sports",
                    subtitle: watching.detail
                )
                HStack(spacing: 16) {
                    Button {
                        guard let channelID = watching.channelID,
                              let channel = session.channel(id: channelID) else { return }
                        if let eventID = watching.eventID,
                           let event = session.sportsEvent(id: eventID) {
                            session.watchSports(event: event, channel: channel)
                        } else if let eventID = watching.eventID,
                                  let game = session.feedGame(id: eventID),
                                  let event = game.watchEvent() {
                            session.watchSports(event: event, channel: channel)
                        } else {
                            session.tune(to: channel)
                        }
                    } label: {
                        HStack(spacing: 16) {
                            Text(watching.isLive ? "LIVE" : "RESUME")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(HayReelTheme.live)
                            Text(watching.title)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(HayReelTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            if let league = watching.league {
                                Text(league)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(HayReelTheme.accent)
                            }
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
                        .background(HayReelTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.card)

                    if !watching.isLive {
                        Button {
                            session.clearPinnedSportsWatch()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.title3.weight(.bold))
                                .frame(width: 72, height: 88)
                        }
                        .buttonStyle(.card)
                    }
                }
            }
            .focusSection()
        }
    }

    @ViewBuilder
    private var sameLeagueLiveShelf: some View {
        let games = session.sameLeagueLiveGames
        if !games.isEmpty {
            HayReelSportsShelf(
                title: "Also Live",
                subtitle: "Other live games in the same league"
            ) {
                ForEach(games.prefix(12)) { game in
                    HayReelSportsEventCard(
                        league: game.league.rawValue,
                        title: game.title,
                        detail: scoreLine(for: game),
                        badge: "LIVE"
                    ) {
                        session.openSportsDetail(game: game)
                    }
                }
            }
        }
    }

    private var leagueFilters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 16) {
                filterChip(title: "All", selected: session.selectedLeague == nil) {
                    session.setSelectedLeague(nil)
                }
                ForEach(SportsLeague.allCases.filter { $0 != .other }) { league in
                    filterChip(
                        title: league.rawValue,
                        selected: session.selectedLeague == league,
                        favorited: session.isFavoriteLeague(league)
                    ) {
                        session.setSelectedLeague(session.selectedLeague == league ? nil : league)
                    }
                    .contextMenu {
                        Button {
                            session.toggleFavoriteLeague(league)
                        } label: {
                            Label(
                                session.isFavoriteLeague(league) ? "Remove League" : "Follow League",
                                systemImage: session.isFavoriteLeague(league) ? "star.slash" : "star"
                            )
                        }
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .focusSection()
    }

    private func filterChip(
        title: String,
        selected: Bool,
        favorited: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if favorited {
                    Image(systemName: "star.fill")
                        .font(.caption)
                }
                Text(title)
                    .font(.headline)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .buttonStyle(.card)
        .tint(selected ? HayReelTheme.accent : HayReelTheme.textSecondary)
    }

    private var myTeamsShelf: some View {
        HayReelSportsShelf(
            title: "My Teams",
            subtitle: session.favoriteTeams.isEmpty
                ? "Follow teams from a matchup detail to fill this shelf."
                : nil
        ) {
            ForEach(myTeamsCards.prefix(16)) { card in
                sportsCard(card)
            }
        }
    }

    private var myLeaguesShelf: some View {
        HayReelSportsShelf(
            title: "My Leagues",
            subtitle: session.favoriteLeagues.isEmpty
                ? "Follow a league from the filter strip or matchup detail."
                : nil
        ) {
            ForEach(myLeaguesCards.prefix(16)) { card in
                sportsCard(card)
            }
        }
    }

    private var liveShelf: some View {
        let scoreboardLive = SportsHubPresentation.liveNowRows(from: session.visibleFeedGames)
        return HayReelSportsShelf(
            title: "Live Now",
            subtitle: scoreboardLive.isEmpty && filteredLiveEvents.isEmpty
                ? "No live scoreboard or guide matchups"
                : liveNowSummary.headline
        ) {
            ForEach(scoreboardLive.prefix(12)) { row in
                HayReelSportsEventCard(
                    league: row.game.league.rawValue,
                    title: row.game.title,
                    detail: SportsHubPresentation.liveNowScoreLine(for: row.game),
                    badge: "LIVE",
                    matchLine: SportsHubPresentation.liveNowMatchLine(for: row.game),
                    matchEmphasis: row.bestConfidence == .high
                ) {
                    session.openSportsDetail(game: row.game)
                }
            }

            ForEach(filteredLiveEvents.prefix(8)) { event in
                HayReelSportsEventCard(
                    league: event.league.rawValue,
                    title: event.title,
                    detail: "Guide · \(event.channels.count) channel\(event.channels.count == 1 ? "" : "s")",
                    badge: "LIVE"
                ) {
                    session.openSportsDetail(event: event)
                }
            }
        }
    }

    private var feedShelf: some View {
        let dayLabel = session.isSportsDayToday
            ? "Today"
            : session.selectedSportsDay.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let scoped = session.visibleFeedGames
        let favoriteMatchCount = SportsHubPresentation.scheduleFavoriteMatchCount(
            in: scoped,
            favoriteTeamKeys: session.favoriteTeams,
            teamKey: HayReelSession.teamKey
        )
        let leagueMatchCount = SportsHubPresentation.scheduleLeagueMatchCount(
            in: scoped,
            favoriteLeagueIDs: session.favoriteLeagues
        )
        let focusFiltered = SportsHubPresentation.filteredScheduleGames(
            scoped,
            focus: scheduleFocus,
            favoriteTeamKeys: session.favoriteTeams,
            favoriteLeagueIDs: session.favoriteLeagues,
            teamKey: HayReelSession.teamKey
        )
        let statusCounts = SportsHubPresentation.scheduleStatusCounts(in: focusFiltered)
        let statusFiltered = SportsHubPresentation.filteredScheduleGames(
            focusFiltered,
            status: scheduleStatus
        )
        let tonightCount = SportsHubPresentation.scheduleTonightCount(
            in: statusFiltered,
            day: session.selectedSportsDay
        )
        let games = SportsHubPresentation.filteredScheduleGames(
            statusFiltered,
            tonightOnly: scheduleTonightOnly,
            day: session.selectedSportsDay
        )
        let showScheduleFilters = !session.favoriteTeams.isEmpty || !session.favoriteLeagues.isEmpty
        let showStatusFilters = !scoped.isEmpty
        let showTonightFilter = tonightCount > 0 || scheduleTonightOnly
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                HayReelSectionHeader(
                    title: "Scores & Schedule",
                    subtitle: scheduleShelfSubtitle(
                        dayLabel: dayLabel,
                        scopedCount: scoped.count,
                        focusCount: focusFiltered.count,
                        shownCount: games.count,
                        favoriteMatchCount: favoriteMatchCount,
                        leagueMatchCount: leagueMatchCount,
                        statusCounts: statusCounts,
                        tonightCount: scheduleTonightOnly ? games.count : tonightCount,
                        tonightOnly: scheduleTonightOnly
                    )
                )
                if scheduleFocus != .myLeagues,
                   let badge = SportsHubPresentation.scheduleFavoriteBadgeTitle(
                    matchCount: favoriteMatchCount
                   )
                {
                    Text(badge)
                        .font(.caption.weight(.bold))
                        .tracking(0.4)
                        .foregroundStyle(HayReelTheme.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(HayReelTheme.surfaceElevated, in: Capsule())
                }
                if scheduleFocus != .myTeams,
                   let badge = SportsHubPresentation.scheduleLeagueBadgeTitle(
                    matchCount: leagueMatchCount
                   )
                {
                    Text(badge)
                        .font(.caption.weight(.bold))
                        .tracking(0.4)
                        .foregroundStyle(HayReelTheme.highlight)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(HayReelTheme.surfaceElevated, in: Capsule())
                }
                if let badge = SportsHubPresentation.scheduleStatusBadgeTitle(
                    status: scheduleStatus,
                    count: statusFiltered.count
                ) {
                    Text(badge)
                        .font(.caption.weight(.bold))
                        .tracking(0.4)
                        .foregroundStyle(HayReelTheme.live)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(HayReelTheme.surfaceElevated, in: Capsule())
                }
                if let badge = SportsHubPresentation.scheduleTonightBadgeTitle(
                    count: scheduleTonightOnly ? games.count : tonightCount,
                    enabled: scheduleTonightOnly
                ) {
                    Text(badge)
                        .font(.caption.weight(.bold))
                        .tracking(0.4)
                        .foregroundStyle(HayReelTheme.highlight)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(HayReelTheme.surfaceElevated, in: Capsule())
                }
            }

            if showScheduleFilters {
                HStack(spacing: 16) {
                    scheduleFilterChip(
                        title: SportsHubPresentation.ScheduleFocusFilter.all.rawValue,
                        selected: scheduleFocus == .all
                    ) {
                        scheduleFocus = .all
                    }
                    if !session.favoriteTeams.isEmpty {
                        scheduleFilterChip(
                            title: SportsHubPresentation.ScheduleFocusFilter.myTeams.rawValue,
                            selected: scheduleFocus == .myTeams
                        ) {
                            scheduleFocus = .myTeams
                        }
                    }
                    if !session.favoriteLeagues.isEmpty {
                        scheduleFilterChip(
                            title: SportsHubPresentation.ScheduleFocusFilter.myLeagues.rawValue,
                            selected: scheduleFocus == .myLeagues
                        ) {
                            scheduleFocus = .myLeagues
                        }
                    }
                    Spacer(minLength: 0)
                }
                .focusSection()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("hayreel.sports.schedule.filter")
            }

            if showStatusFilters {
                HStack(spacing: 16) {
                    ForEach(SportsHubPresentation.ScheduleStatusFilter.allCases) { status in
                        let count: Int = {
                            switch status {
                            case .all: return focusFiltered.count
                            case .live: return statusCounts.live
                            case .upcoming: return statusCounts.upcoming
                            case .final: return statusCounts.final
                            }
                        }()
                        scheduleFilterChip(
                            title: status == .all
                                ? status.rawValue
                                : "\(status.rawValue) (\(count))",
                            selected: scheduleStatus == status
                        ) {
                            scheduleStatus = status
                        }
                        .disabled(status != .all && count == 0)
                        .opacity(status != .all && count == 0 ? 0.45 : 1)
                    }
                    Spacer(minLength: 0)
                }
                .focusSection()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("hayreel.sports.schedule.status")
            }

            if showTonightFilter {
                HStack(spacing: 16) {
                    scheduleFilterChip(
                        title: SportsHubPresentation.scheduleTonightChipTitle
                            + (tonightCount > 0 ? " (\(tonightCount))" : ""),
                        selected: scheduleTonightOnly
                    ) {
                        scheduleTonightOnly.toggle()
                    }
                    .accessibilityIdentifier("hayreel.sports.schedule.tonight")
                    Spacer(minLength: 0)
                }
                .focusSection()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("hayreel.sports.schedule.tonightRow")
            }

            if session.feedLoading && scoped.isEmpty {
                ProgressView("Loading \(dayLabel)…")
                    .tint(HayReelTheme.accent)
            } else if scoped.isEmpty {
                Text("No games listed for \(dayLabel).")
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
            } else if focusFiltered.isEmpty, scheduleFocus == .myTeams {
                Text("No favorited teams are on the \(dayLabel) scoreboard.")
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
            } else if focusFiltered.isEmpty, scheduleFocus == .myLeagues {
                Text("No followed leagues are on the \(dayLabel) scoreboard.")
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
            } else if games.isEmpty, scheduleTonightOnly {
                Text(SportsHubPresentation.scheduleTonightEmptyMessage(dayLabel: dayLabel))
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
            } else if games.isEmpty, scheduleStatus != .all {
                Text(scheduleStatusEmptyMessage(dayLabel: dayLabel))
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 20) {
                        ForEach(games.prefix(24)) { game in
                            HayReelSportsEventCard(
                                league: game.league.rawValue,
                                title: game.title,
                                detail: scoreLine(for: game),
                                badge: scheduleBadge(for: game),
                                matchLine: SportsHubPresentation.scheduleCardMatchLine(for: game),
                                matchEmphasis: game.bestStreamConfidence == .high
                                    || SportsHubPresentation.gameInvolvesFavorite(
                                        game,
                                        favoriteTeamKeys: session.favoriteTeams,
                                        teamKey: HayReelSession.teamKey
                                    )
                                    || SportsHubPresentation.gameInvolvesFavoriteLeague(
                                        game,
                                        favoriteLeagueIDs: session.favoriteLeagues
                                    )
                                    || (!(game.isLive || game.state == .final)
                                        && SportsHubPresentation.scheduleCardFactsLine(for: game) != nil)
                            ) {
                                session.openSportsDetail(game: game)
                            }
                            .contextMenu {
                                if SportsHubPresentation.canFollowScheduleTeam(game.away) {
                                    let awayFavorite = session.isFavoriteTeam(
                                        game.away, league: game.league
                                    )
                                    Button {
                                        session.toggleFavoriteTeam(game.away, league: game.league)
                                    } label: {
                                        Label(
                                            SportsHubPresentation.followTeamAccessibilityLabel(
                                                teamName: game.away,
                                                isFavorite: awayFavorite
                                            ),
                                            systemImage: SportsHubPresentation.followTeamSystemImage(
                                                isFavorite: awayFavorite
                                            )
                                        )
                                    }
                                }
                                if SportsHubPresentation.canFollowScheduleTeam(game.home) {
                                    let homeFavorite = session.isFavoriteTeam(
                                        game.home, league: game.league
                                    )
                                    Button {
                                        session.toggleFavoriteTeam(game.home, league: game.league)
                                    } label: {
                                        Label(
                                            SportsHubPresentation.followTeamAccessibilityLabel(
                                                teamName: game.home,
                                                isFavorite: homeFavorite
                                            ),
                                            systemImage: SportsHubPresentation.followTeamSystemImage(
                                                isFavorite: homeFavorite
                                            )
                                        )
                                    }
                                }
                                if SportsHubPresentation.canRemindTipOff(for: game)
                                    || session.hasTipOffReminder(gameID: game.id) {
                                    Button {
                                        _ = session.toggleTipOffReminder(for: game)
                                    } label: {
                                        Label(
                                            session.hasTipOffReminder(gameID: game.id)
                                                ? SportsHubPresentation.tipOffClearReminderButtonTitle
                                                : SportsHubPresentation.tipOffRemindButtonTitle,
                                            systemImage: session.hasTipOffReminder(gameID: game.id)
                                                ? "bell.slash"
                                                : "bell"
                                        )
                                    }
                                }
                                Button {
                                    session.openSportsDetail(game: game)
                                } label: {
                                    Label("Open Matchup", systemImage: "sportscourt")
                                }
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
    }

    private func scheduleShelfSubtitle(
        dayLabel: String,
        scopedCount: Int,
        focusCount: Int,
        shownCount: Int,
        favoriteMatchCount: Int,
        leagueMatchCount: Int,
        statusCounts: (live: Int, upcoming: Int, final: Int),
        tonightCount: Int,
        tonightOnly: Bool
    ) -> String {
        if session.feedLoading, scopedCount == 0 {
            return "Loading \(dayLabel)…"
        }
        if scopedCount == 0 {
            return "No games listed for \(dayLabel)."
        }
        var base: String
        switch scheduleFocus {
        case .myTeams:
            if focusCount == 0 {
                base = "\(dayLabel) · none of your teams"
            } else {
                base = "\(dayLabel) · \(focusCount) of your teams"
            }
        case .myLeagues:
            if focusCount == 0 {
                base = "\(dayLabel) · none of your leagues"
            } else {
                base = "\(dayLabel) · \(focusCount) in your leagues"
            }
        case .all:
            var parts = ["\(dayLabel) · \(scopedCount) games"]
            if favoriteMatchCount > 0 {
                parts.append("\(favoriteMatchCount) yours")
            }
            if leagueMatchCount > 0 {
                parts.append("\(leagueMatchCount) league")
            }
            if statusCounts.live > 0 {
                parts.append("\(statusCounts.live) live")
            }
            if statusCounts.upcoming > 0 {
                parts.append("\(statusCounts.upcoming) upcoming")
            }
            if statusCounts.final > 0 {
                parts.append("\(statusCounts.final) final")
            }
            if !tonightOnly, tonightCount > 0 {
                parts.append("\(tonightCount) tonight")
            }
            base = parts.joined(separator: " · ")
        }
        var line = base
        if scheduleStatus != .all, focusCount > 0 {
            switch scheduleStatus {
            case .live:
                line = shownCount == 0
                    ? "\(base) · no live"
                    : "\(base) · \(shownCount) live"
            case .upcoming:
                line = shownCount == 0
                    ? "\(base) · no upcoming"
                    : "\(base) · \(shownCount) upcoming"
            case .final:
                line = shownCount == 0
                    ? "\(base) · no finals"
                    : "\(base) · \(shownCount) final"
            case .all:
                line = base
            }
        }
        guard tonightOnly else { return line }
        return shownCount == 0
            ? "\(line) · no evening tip-offs"
            : "\(line) · \(shownCount) tonight"
    }

    private func scheduleStatusEmptyMessage(dayLabel: String) -> String {
        switch scheduleStatus {
        case .live:
            return "No live games on the \(dayLabel) scoreboard for this filter."
        case .upcoming:
            return "No upcoming games on the \(dayLabel) scoreboard for this filter."
        case .final:
            return "No final games on the \(dayLabel) scoreboard for this filter."
        case .all:
            return "No games listed for \(dayLabel)."
        }
    }

    private func scheduleFilterChip(
        title: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .buttonStyle(.card)
        .tint(selected ? HayReelTheme.accent : HayReelTheme.textSecondary)
    }

    @ViewBuilder
    private var leagueNewsShelf: some View {
        if let league = session.selectedLeague {
            let favoriteNames = SportsHubPresentation.favoriteTeamNames(
                from: session.favoriteTeams, league: league)
            let prioritized = SportsHubPresentation.prioritizedLeagueNews(
                session.leagueNews,
                favoriteTeamNames: favoriteNames,
                favoritesOnly: leagueNewsFavoritesOnly,
                limit: 8
            )
            let favoriteMatchCount = session.leagueNews.filter {
                SportsHubPresentation.articleMentionsFavorite($0, teamNames: favoriteNames)
            }.count
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    HayReelSectionHeader(
                        title: SportsHubPresentation.leagueNewsShelfTitle(for: league),
                        subtitle: leagueNewsSubtitle(
                            for: league,
                            favoriteNames: favoriteNames,
                            matchCount: favoriteMatchCount,
                            shownCount: prioritized.count
                        )
                    )
                    if let badge = SportsHubPresentation.leagueNewsFavoriteBadgeTitle(
                        matchCount: favoriteMatchCount
                    ) {
                        Text(badge)
                            .font(.caption.weight(.bold))
                            .tracking(0.4)
                            .foregroundStyle(HayReelTheme.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(HayReelTheme.surfaceElevated, in: Capsule())
                    }
                }

                if !favoriteNames.isEmpty, SportsFeedMapping.supportsLeagueNews(league) {
                    HStack(spacing: 16) {
                        leagueNewsFilterChip(
                            title: "All",
                            selected: !leagueNewsFavoritesOnly
                        ) {
                            leagueNewsFavoritesOnly = false
                        }
                        leagueNewsFilterChip(
                            title: "My teams",
                            selected: leagueNewsFavoritesOnly
                        ) {
                            leagueNewsFavoritesOnly = true
                        }
                        Spacer(minLength: 0)
                    }
                    .focusSection()
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("hayreel.sports.leagueNews.filter")
                }

                if !SportsFeedMapping.supportsLeagueNews(league) {
                    Text("Headlines are not published for \(league.rawValue) on this feed.")
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                } else if session.leagueNewsLoading && session.leagueNews.isEmpty {
                    ProgressView("Loading headlines…")
                        .tint(HayReelTheme.accent)
                } else if let error = session.leagueNewsError, session.leagueNews.isEmpty {
                    Text(error)
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                } else if session.leagueNews.isEmpty {
                    Text("No league headlines right now.")
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                } else if prioritized.isEmpty, leagueNewsFavoritesOnly {
                    Text("No headlines mention your favorite teams right now.")
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                } else {
                    if session.leagueNewsStale {
                        Label("Saved headlines; feed may have changed", systemImage: "clock.arrow.circlepath")
                            .font(.callout)
                            .foregroundStyle(HayReelTheme.textSecondary)
                    }
                    ScrollView(.horizontal) {
                        HStack(spacing: 20) {
                            ForEach(Array(prioritized.enumerated()), id: \.offset) { _, article in
                                leagueNewsCard(
                                    article,
                                    highlightFavorite: SportsHubPresentation.articleMentionsFavorite(
                                        article, teamNames: favoriteNames)
                                )
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .focusSection()
                }
            }
            .focusSection()
            .onChange(of: league.rawValue) { _, _ in
                leagueNewsFavoritesOnly = false
            }
        }
    }

    private func leagueNewsSubtitle(
        for league: SportsLeague,
        favoriteNames: [String],
        matchCount: Int,
        shownCount: Int
    ) -> String? {
        if session.leagueNewsLoading { return "Refreshing ESPN headlines…" }
        if session.leagueNews.isEmpty { return nil }
        if leagueNewsFavoritesOnly, !favoriteNames.isEmpty {
            return matchCount == 0
                ? "Filtering to your \(league.rawValue) teams"
                : "\(shownCount) stories mentioning your teams"
        }
        if matchCount > 0 {
            return "\(session.leagueNews.count) stories · favorites first"
        }
        return "\(session.leagueNews.count) stories for \(league.rawValue)"
    }

    private func leagueNewsFilterChip(
        title: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .buttonStyle(.card)
        .tint(selected ? HayReelTheme.accent : HayReelTheme.textSecondary)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func leagueNewsCard(
        _ article: SportsFeedDetail.Article,
        highlightFavorite: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if highlightFavorite {
                Text("YOUR TEAM")
                    .font(.caption.weight(.heavy))
                    .tracking(0.5)
                    .foregroundStyle(HayReelTheme.highlight)
            }
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: highlightFavorite ? "star.fill" : "newspaper")
                    .font(.headline)
                    .foregroundStyle(highlightFavorite ? HayReelTheme.highlight : HayReelTheme.accent)
                Text(article.title)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .lineLimit(3)
            }
            if let meta = SportsHubPresentation.newsMetaLine(for: article) {
                Text(meta)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HayReelTheme.accent)
            }
            if let summary = article.summary, !summary.isEmpty {
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(4)
            }
            if article.url != nil {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.caption.weight(.bold))
                    Text("Open on iPhone or Mac")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(HayReelTheme.highlight)
            }
        }
        .padding(22)
        .frame(width: 360, height: 240, alignment: .topLeading)
        .background(
            highlightFavorite ? HayReelTheme.surfaceElevated : HayReelTheme.surface,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    highlightFavorite
                        ? HayReelTheme.highlight.opacity(0.55)
                        : (article.url != nil ? HayReelTheme.accent.opacity(0.45) : Color.clear),
                    lineWidth: highlightFavorite ? 1.5 : 1
                )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            highlightFavorite
                ? "Your team. \(SportsHubPresentation.newsAccessibilityLabel(for: article))"
                : SportsHubPresentation.newsAccessibilityLabel(for: article)
        )
        .accessibilityHint(article.url == nil ? "" : "Link available on a companion device")
        .accessibilityIdentifier("hayreel.sports.leagueNewsCard")
    }

    private var guideShelf: some View {
        HayReelSportsShelf(
            title: "From Your Guide",
            subtitle: filteredGuideEvents.isEmpty
                ? "Guide-backed games appear when EPG titles match known leagues."
                : nil
        ) {
            ForEach(filteredGuideEvents.prefix(24)) { event in
                HayReelSportsEventCard(
                    league: event.league.rawValue,
                    title: event.title,
                    detail: event.start.formatted(date: .abbreviated, time: .shortened),
                    badge: event.isLive(at: .now) ? "LIVE" : nil
                ) {
                    session.openSportsDetail(event: event)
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

    private struct ShelfCard: Identifiable {
        let id: String
        let league: String
        let title: String
        let detail: String
        let badge: String?
        let matchLine: String?
        let matchEmphasis: Bool
        let open: () -> Void
    }

    private var myTeamsCards: [ShelfCard] {
        let games = session.myTeamsGames.map { game in
            ShelfCard(
                id: "game|\(game.id)",
                league: game.league.rawValue,
                title: game.title,
                detail: scoreLine(for: game),
                badge: scheduleBadge(for: game),
                matchLine: SportsHubPresentation.liveNowMatchLine(for: game),
                matchEmphasis: game.bestStreamConfidence == .high,
                open: { session.openSportsDetail(game: game) }
            )
        }
        let events = session.myTeamsEvents.map { event in
            ShelfCard(
                id: "event|\(event.id)",
                league: event.league.rawValue,
                title: event.title,
                detail: event.start.formatted(date: .abbreviated, time: .shortened),
                badge: event.isLive(at: .now) ? "LIVE" : nil,
                matchLine: nil,
                matchEmphasis: false,
                open: { session.openSportsDetail(event: event) }
            )
        }
        return uniqueCards(games + events)
    }

    private var myLeaguesCards: [ShelfCard] {
        let games = session.myLeaguesGames.map { game in
            ShelfCard(
                id: "game|\(game.id)",
                league: game.league.rawValue,
                title: game.title,
                detail: scoreLine(for: game),
                badge: scheduleBadge(for: game),
                matchLine: SportsHubPresentation.liveNowMatchLine(for: game),
                matchEmphasis: game.bestStreamConfidence == .high,
                open: { session.openSportsDetail(game: game) }
            )
        }
        let events = session.myLeaguesEvents.map { event in
            ShelfCard(
                id: "event|\(event.id)",
                league: event.league.rawValue,
                title: event.title,
                detail: event.start.formatted(date: .abbreviated, time: .shortened),
                badge: event.isLive(at: .now) ? "LIVE" : nil,
                matchLine: nil,
                matchEmphasis: false,
                open: { session.openSportsDetail(event: event) }
            )
        }
        return uniqueCards(games + events)
    }

    private func uniqueCards(_ cards: [ShelfCard]) -> [ShelfCard] {
        var seen = Set<String>()
        return cards.filter { seen.insert($0.id).inserted }
    }

    private func sportsCard(_ card: ShelfCard) -> some View {
        HayReelSportsEventCard(
            league: card.league,
            title: card.title,
            detail: card.detail,
            badge: card.badge,
            matchLine: card.matchLine,
            matchEmphasis: card.matchEmphasis,
            action: card.open
        )
    }

    private func scoreLine(for game: SportsFeedGame) -> String {
        SportsHubPresentation.scheduleCardDetail(for: game)
    }

    private func scheduleBadge(for game: SportsFeedGame) -> String? {
        if game.isLive { return "LIVE" }
        if game.state == .final { return "FINAL" }
        return SportsHubPresentation.scheduleTipOffBadge(for: game)
    }
}
