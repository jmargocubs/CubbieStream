import SwiftUI

/// Focus-first sports event / scoreboard detail for Apple TV.
/// Stream choices always route through the shared Live TV channel + AetherEngine session.
struct HayReelSportsEventDetailView: View {
    @Environment(HayReelSession.self) private var session
    let route: HayReelSportsDetailRoute

    var body: some View {
        @Bindable var session = session
        ZStack {
            HayReelBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    header
                    tipOffReminderSection
                    pregameSection
                    gameDetailsSection
                    favoriteRow
                    inTheTableSection
                    streamSection
                    closeRow
                }
                .padding(60)
            }
        }
        .task(id: route.id) {
            await refreshGameDetailsIfNeeded()
        }
        .onExitCommand {
            session.dismissSportsDetail()
        }
        .fullScreenCover(item: $session.sportsManualPicker) { pickerRoute in
            HayReelSportsManualChannelPicker(route: pickerRoute)
        }
    }

    @ViewBuilder
    private var header: some View {
        switch content {
        case .event(let event):
            detailHeader(
                league: event.league.rawValue,
                title: event.title,
                detail: event.isLive(at: .now)
                    ? "Live now · \(event.channels.count) stream\(event.channels.count == 1 ? "" : "s")"
                    : event.start.formatted(date: .abbreviated, time: .shortened),
                badge: event.isLive(at: .now) ? "LIVE" : nil,
                scoreAway: nil,
                scoreHome: nil,
                awayName: event.away,
                homeName: event.home
            )
        case .game(let game):
            detailHeader(
                league: game.league.rawValue,
                title: game.title,
                detail: scoreLine(for: game),
                badge: game.isLive ? "LIVE" : game.state == .final ? "FINAL" : nil,
                scoreAway: game.awayScore,
                scoreHome: game.homeScore,
                awayName: game.away,
                homeName: game.home
            )
        case .missing:
            Text("This matchup is no longer available.")
                .font(.title2)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
    }

    private func detailHeader(
        league: String,
        title: String,
        detail: String,
        badge: String?,
        scoreAway: String?,
        scoreHome: String?,
        awayName: String,
        homeName: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                Text(league)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(HayReelTheme.accent)
                if let badge {
                    Text(badge)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(badge == "LIVE" ? HayReelTheme.live : HayReelTheme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(HayReelTheme.surfaceElevated, in: Capsule())
                }
            }
            if let scoreAway, let scoreHome {
                HStack(spacing: 24) {
                    scoreBlock(name: awayName, score: scoreAway)
                    Text("–")
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(HayReelTheme.textSecondary)
                    scoreBlock(name: homeName, score: scoreHome)
                }
                .padding(.vertical, 8)
            } else {
                Text(title)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
            }
            Text(detail)
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        .focusSection()
    }

    private func scoreBlock(name: String, score: String) -> some View {
        VStack(spacing: 6) {
            Text(score)
                .font(.system(size: 56, weight: .bold, design: .rounded))
                .foregroundStyle(HayReelTheme.textPrimary)
                .monospacedDigit()
            Text(name)
                .font(.headline)
                .foregroundStyle(HayReelTheme.textSecondary)
                .lineLimit(1)
        }
        .frame(minWidth: 160)
    }

    @ViewBuilder
    private var tipOffReminderSection: some View {
        switch content {
        case .game(let game) where SportsHubPresentation.canRemindTipOff(for: game)
            || session.hasTipOffReminder(gameID: game.id):
            tipOffReminderCard(
                reminded: session.hasTipOffReminder(gameID: game.id),
                detail: SportsHubPresentation.tipOffReminderBody(for: game)
            ) {
                _ = session.toggleTipOffReminder(for: game)
            }
        case .event(let event)
            where SportsHubPresentation.canRemindTipOff(
                eventStart: event.start,
                isLive: event.isLive(at: .now)
            ) || session.hasTipOffReminder(gameID: event.id):
            tipOffReminderCard(
                reminded: session.hasTipOffReminder(gameID: event.id),
                detail: SportsHubPresentation.tipOffReminderBody(
                    title: event.title,
                    start: event.start,
                    broadcast: nil
                )
            ) {
                _ = session.toggleTipOffReminder(for: event)
            }
        default:
            EmptyView()
        }
    }

    private func tipOffReminderCard(
        reminded: Bool,
        detail: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HayReelSectionHeader(
                title: "Tip-off Alert",
                subtitle: reminded
                    ? "Pinned in Alerts — tap Clear Reminder to remove it."
                    : "Pin a reminder to Alerts before tip-off."
            )
            Text(detail)
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
            Button(action: action) {
                Label(
                    reminded
                        ? SportsHubPresentation.tipOffClearReminderButtonTitle
                        : SportsHubPresentation.tipOffRemindButtonTitle,
                    systemImage: reminded ? "bell.slash" : "bell"
                )
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                .padding(.horizontal, 24)
            }
            .buttonStyle(.card)
            .tint(reminded ? HayReelTheme.accent : HayReelTheme.live)
            .accessibilityIdentifier("hayreel.sports.tipOffRemind")
            .accessibilityLabel(
                reminded
                    ? SportsHubPresentation.tipOffClearReminderButtonTitle
                    : SportsHubPresentation.tipOffRemindButtonTitle
            )
        }
        .focusSection()
    }

    @ViewBuilder
    private var pregameSection: some View {
        if case .game(let game) = content, game.state == .scheduled {
            let facts = SportsHubPresentation.pregameFacts(for: game)
            if !facts.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HayReelSectionHeader(title: "Pregame")
                    ForEach(facts, id: \.self) { fact in
                        Text(fact)
                            .font(.title3)
                            .foregroundStyle(HayReelTheme.textPrimary)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .focusSection()
            }
        }
    }

    @ViewBuilder
    private var gameDetailsSection: some View {
        if case .game(let game) = content {
            HayReelSportsGameDetailsView(
                game: game,
                detail: session.sportsGameDetail,
                loading: session.sportsGameDetailLoading,
                stale: session.sportsGameDetailStale,
                error: session.sportsGameDetailError
            ) {
                Task { await session.loadSportsGameDetail(for: game) }
            }
        }
    }

    @ViewBuilder
    private var inTheTableSection: some View {
        let matchup: (league: SportsLeague, away: String, home: String)? = {
            switch content {
            case .event(let event): return (event.league, event.away, event.home)
            case .game(let game): return (game.league, game.away, game.home)
            case .missing: return nil
            }
        }()
        if let matchup,
           let standings = session.standings,
           standings.league == matchup.league {
            let rows = SportsHubPresentation.matchupStandingRows(
                in: standings,
                away: matchup.away,
                home: matchup.home
            )
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HayReelSectionHeader(title: "In the Table", subtitle: standings.league.rawValue)
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.team.name)
                                    .font(.headline)
                                    .foregroundStyle(HayReelTheme.textPrimary)
                                Text(row.group)
                                    .font(.caption)
                                    .foregroundStyle(HayReelTheme.textSecondary)
                            }
                            Spacer()
                            Text(SportsHubPresentation.recordText(for: row.team, league: standings.league))
                                .font(.title3.monospacedDigit().weight(.semibold))
                                .foregroundStyle(HayReelTheme.accent)
                            let secondary = SportsHubPresentation.secondaryStandingText(
                                for: row.team,
                                league: standings.league
                            )
                            if !secondary.isEmpty {
                                Text(secondary)
                                    .font(.caption)
                                    .foregroundStyle(HayReelTheme.textSecondary)
                            }
                        }
                        .padding(20)
                        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .focusSection()
            }
        } else if let matchup, SportsFeedMapping.supportsStandings(matchup.league) {
            Button {
                session.dismissSportsDetail()
                session.setSelectedLeague(matchup.league)
                session.selectedTab = .sports
            } label: {
                Label("Show \(matchup.league.rawValue) standings", systemImage: "list.number")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                    .padding(.horizontal, 24)
            }
            .buttonStyle(.card)
            .focusSection()
        }
    }

    @ViewBuilder
    private var favoriteRow: some View {
        switch content {
        case .event(let event):
            favorites(for: event.away, home: event.home, league: event.league)
        case .game(let game):
            favorites(for: game.away, home: game.home, league: game.league)
        case .missing:
            EmptyView()
        }
    }

    private func favorites(for away: String, home: String, league: SportsLeague) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(title: "Follow", subtitle: "My Teams and My Leagues shelves use these picks.")
            HStack(spacing: 20) {
                favoriteChip(
                    title: away,
                    selected: session.isFavoriteTeam(away, league: league)
                ) {
                    session.toggleFavoriteTeam(away, league: league)
                }
                favoriteChip(
                    title: home,
                    selected: session.isFavoriteTeam(home, league: league)
                ) {
                    session.toggleFavoriteTeam(home, league: league)
                }
                favoriteChip(
                    title: league.rawValue,
                    selected: session.isFavoriteLeague(league)
                ) {
                    session.toggleFavoriteLeague(league)
                }
            }
        }
        .focusSection()
    }

    private func favoriteChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: selected ? "star.fill" : "star")
                .font(.headline)
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
        }
        .buttonStyle(.card)
        .tint(selected ? HayReelTheme.highlight : HayReelTheme.textSecondary)
    }

    @ViewBuilder
    private var streamSection: some View {
        let channels = streamChannels
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Watch",
                subtitle: channels.isEmpty
                    ? "No matched Live TV streams yet. Choose a channel manually or open the guide."
                    : "Streams are ranked by match confidence. Startup failures try the next stream."
            )
            if canChooseManually {
                Button {
                    openManualPicker()
                } label: {
                    Label("Choose channel manually", systemImage: "magnifyingglass")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                        .padding(.horizontal, 24)
                }
                .buttonStyle(.card)
            } else if session.feedStale, case .game(let game) = content, game.isLive {
                Text("Scoreboard data is stale — refresh Sports before picking an unverified channel.")
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            if channels.isEmpty {
                Button {
                    session.dismissSportsDetail()
                    session.openLiveTVGuide(jumpToNow: true)
                } label: {
                    Label("Open Live TV Guide", systemImage: "tv")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
                        .padding(.horizontal, 24)
                }
                .buttonStyle(.card)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 24)], spacing: 24) {
                    ForEach(rankedStreamCandidates) { candidate in
                        Button {
                            watch(candidate.channel)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(candidate.channel.number.map { "#\($0)" } ?? "LIVE")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(HayReelTheme.live)
                                    Spacer()
                                    Text(candidate.confidence.label)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(
                                            candidate.confidence == .high
                                                ? HayReelTheme.live
                                                : HayReelTheme.accent
                                        )
                                }
                                Text(candidate.channel.name)
                                    .font(.headline)
                                    .foregroundStyle(HayReelTheme.textPrimary)
                                    .lineLimit(2)
                                Text(SportsHubPresentation.confidenceCaption(for: candidate))
                                    .font(.caption)
                                    .foregroundStyle(HayReelTheme.textSecondary)
                                    .lineLimit(2)
                                if let program = session.currentProgram(for: candidate.channel) {
                                    Text(program.title)
                                        .font(.subheadline)
                                        .foregroundStyle(HayReelTheme.textSecondary)
                                        .lineLimit(2)
                                }
                            }
                            .padding(24)
                            .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
                            .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(.card)
                    }
                }
            }
        }
        .focusSection()
    }

    private var canChooseManually: Bool {
        switch content {
        case .game(let game):
            return SportsHubPresentation.allowsManualChannelPick(
                isLive: game.isLive,
                feedStale: session.feedStale
            )
        case .event(let event):
            return SportsHubPresentation.allowsManualChannelPick(
                isLive: event.isLive(at: .now),
                feedStale: false
            )
        case .missing:
            return false
        }
    }

    private func openManualPicker() {
        switch content {
        case .game(let game):
            session.openSportsManualPicker(game: game)
        case .event(let event):
            session.openSportsManualPicker(event: event)
        case .missing:
            break
        }
    }

    private var closeRow: some View {
        Button {
            session.dismissSportsDetail()
        } label: {
            Label("Back to Sports", systemImage: "chevron.backward")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                .padding(.horizontal, 24)
        }
        .buttonStyle(.bordered)
        .focusSection()
    }

    private enum Content {
        case event(SportsEvent)
        case game(SportsFeedGame)
        case missing
    }

    private var content: Content {
        switch route {
        case .guide(let eventID):
            if let event = session.sportsEvent(id: eventID) { return .event(event) }
            return .missing
        case .feed(let gameID):
            if let game = session.feedGame(id: gameID) { return .game(game) }
            return .missing
        }
    }

    private var streamChannels: [IPTVChannel] {
        rankedStreamCandidates.map(\.channel)
    }

    private var rankedStreamCandidates: [SportsStreamCandidate] {
        switch content {
        case .event(let event):
            return event.channels.filter { $0.streamURL != nil }.map {
                SportsStreamCandidate(
                    channel: $0,
                    confidence: .medium,
                    evidence: "Listed event stream")
            }
        case .game(let game):
            if !game.streamCandidates.isEmpty {
                return game.streamCandidates.filter { $0.channel.streamURL != nil }
            }
            return game.channels.filter { $0.streamURL != nil }.map {
                SportsStreamCandidate(
                    channel: $0,
                    confidence: .medium,
                    evidence: "Listed event stream")
            }
        case .missing:
            return []
        }
    }

    private func watch(_ channel: IPTVChannel) {
        switch content {
        case .event(let event):
            session.watchSports(event: event, channel: channel, autoFailover: true)
        case .game(let game):
            session.watchSports(game: game, channel: channel, autoFailover: true)
        case .missing:
            break
        }
    }

    private func scoreLine(for game: SportsFeedGame) -> String {
        let score: String
        if let away = game.awayScore, let home = game.homeScore {
            score = "\(away) – \(home)"
        } else {
            score = game.start.formatted(date: .abbreviated, time: .shortened)
        }
        let status = game.status
            ?? (game.state == .live ? "In progress" : (game.broadcast ?? game.venue ?? ""))
        return [score, status].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func refreshGameDetailsIfNeeded() async {
        guard case .feed(let gameID) = route,
              let game = session.feedGame(id: gameID)
        else {
            session.clearSportsGameDetail()
            return
        }
        await session.loadSportsGameDetail(for: game)
    }
}
