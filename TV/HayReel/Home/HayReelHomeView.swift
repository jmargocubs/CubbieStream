import SwiftUI

struct HayReelHomeView: View {
    @Environment(HayReelSession.self) private var session
    @State private var now = Date.now

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 36) {
                header
                myRemindersShelf
                startingSoonShelf
                if !session.recentChannels.isEmpty {
                    channelShelf(title: "Recently Watched Live TV", channels: session.recentChannels)
                }
                if !session.favoriteChannels.isEmpty {
                    channelShelf(title: "Favorite Live TV Channels", channels: session.favoriteChannels)
                }
                liveTVUpNextShelf
                sportsToday
                myTeams
                myLeagues
                upcomingSports
                notificationsShelf
                continueWatching
                continueListening
                requestsShelf
                watchTogetherShelf
                downloadsReady
                favoriteMoviesShelf
                favoriteSeriesShelf
                recentlyAddedMovies
                recentlyAddedSeries
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 40)
        }
        .background(HayReelBackdrop())
        .navigationTitle("HayReel")
        .onReceive(clock) { now = $0 }
        .task {
            if session.feedGames.isEmpty {
                await session.refreshSportsFeed()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("HayReel")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(session.usingPreviewCatalog
                 ? "Preview catalog — Live TV, Sports, Library, Listen, Requests, Watch Together, Downloads, Alerts, and AetherEngine playback are ready."
                 : "Your movies, shows, live TV, sports, audiobooks, podcasts, requests, Watch Together, downloads, and alerts.")
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
            HStack(spacing: 20) {
                Button {
                    session.openLiveTV(mode: .home, jumpToNow: false)
                } label: {
                    Label("Live TV Home", systemImage: LiveTVMode.home.icon(selected: true))
                        .font(.headline)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.card)
                Button {
                    session.openLiveTVGuide(
                        channelID: session.recentChannelIDs.first,
                        jumpToNow: true
                    )
                } label: {
                    Label("Live TV Guide", systemImage: "tv")
                        .font(.headline)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.card)
                Button {
                    session.selectedTab = .sports
                } label: {
                    Label("Sports Hub", systemImage: "sportscourt.fill")
                        .font(.headline)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.card)
                NavigationLink {
                    HayReelSportsLiveNowView()
                } label: {
                    Label("Live Now", systemImage: "dot.radiowaves.left.and.right")
                        .font(.headline)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.card)
            }
        }
        .focusSection()
    }

    private var myRemindersShelf: some View {
        let cards = HayReelLiveTVPresentation.livingRoomProgrammeReminderCards(
            session.liveTVProgrammeReminderCards(now: now)
        )
        return VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: HayReelLiveTVPresentation.myRemindersShelfTitle,
                subtitle: cards.isEmpty
                    ? HayReelLiveTVPresentation.myRemindersEmptySubtitle
                    : HayReelLiveTVPresentation.myRemindersShelfSubtitle(count: cards.count)
            )
            if cards.isEmpty {
                Button {
                    session.openLiveTVGuide(jumpToNow: true)
                } label: {
                    Text("Open Guide")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 72)
                }
                .buttonStyle(.bordered)
                .focusSection()
                .accessibilityIdentifier("hayreel.home.reminders.empty")
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(cards) { card in
                            Button {
                                session.openProgrammeReminderCard(card, now: now)
                            } label: {
                                programmeReminderCard(card)
                            }
                            .buttonStyle(.card)
                            .contextMenu {
                                Button(role: .destructive) {
                                    _ = session.clearProgrammeReminder(
                                        channelID: card.channelID,
                                        programID: card.programID
                                    )
                                } label: {
                                    Label(
                                        HayReelLiveTVPresentation.programmeClearReminderButtonTitle,
                                        systemImage: "bell.slash"
                                    )
                                }
                            }
                            .accessibilityLabel(card.accessibilityLabel)
                            .accessibilityIdentifier("hayreel.home.reminder.\(card.programID)")
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
        .accessibilityIdentifier("hayreel.home.reminders")
    }

    private func programmeReminderCard(
        _ card: HayReelLiveTVPresentation.ProgrammeReminderCard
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
                if let number = card.channelNumber {
                    Text("#\(number)")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(HayReelTheme.live)
                }
            }
            Text(card.programTitle)
                .font(.headline)
                .foregroundStyle(HayReelTheme.textPrimary)
                .lineLimit(2)
            Text(card.channelName)
                .font(.caption)
                .foregroundStyle(HayReelTheme.textSecondary)
                .lineLimit(1)
            Text(card.statusLine)
                .font(.caption.weight(.semibold))
                .foregroundStyle(
                    card.dueState == .due || card.dueState == .startingSoon
                        ? HayReelTheme.live
                        : HayReelTheme.textSecondary
                )
                .lineLimit(2)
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

    private var startingSoonShelf: some View {
        let cards = SportsHubPresentation.livingRoomTipOffReminderCards(
            session.sportsTipOffReminderCards(now: now)
        )
        return VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: SportsHubPresentation.startingSoonShelfTitle,
                subtitle: cards.isEmpty
                    ? SportsHubPresentation.startingSoonEmptySubtitle
                    : SportsHubPresentation.startingSoonShelfSubtitle(count: cards.count)
            )
            if cards.isEmpty {
                Button {
                    session.selectedTab = .sports
                } label: {
                    Text("Open Sports Hub")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 72)
                }
                .buttonStyle(.bordered)
                .focusSection()
                .accessibilityIdentifier("hayreel.home.startingSoon.empty")
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(cards) { card in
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
                            .accessibilityIdentifier("hayreel.home.startingSoon.\(card.gameID)")
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
        .accessibilityIdentifier("hayreel.home.startingSoon")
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

    private var notificationsShelf: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Alerts",
                subtitle: session.unreadNotifications.isEmpty
                    ? (session.notifications.isEmpty
                        ? "Sports tip-offs, downloads, requests, and Watch Together land here."
                        : "You're caught up · \(session.notifications.count) total")
                    : "\(session.unreadNotifications.count) unread"
            )
            if !session.unreadNotifications.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(session.unreadNotifications.prefix(8)) { item in
                            Button {
                                session.openNotification(item)
                            } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Text(item.category.title.uppercased())
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(HayReelTheme.accent)
                                        Spacer()
                                        Text("NEW")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(HayReelTheme.live)
                                    }
                                    Text(item.title)
                                        .font(.headline)
                                        .foregroundStyle(HayReelTheme.textPrimary)
                                        .lineLimit(2)
                                    Text(item.body)
                                        .font(.subheadline)
                                        .foregroundStyle(HayReelTheme.textSecondary)
                                        .lineLimit(2)
                                }
                                .padding(24)
                                .frame(width: HayReelTheme.shelfCardWidth, height: HayReelTheme.shelfCardHeight, alignment: .topLeading)
                                .background(HayReelTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                            .buttonStyle(.card)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            } else {
                Button {
                    session.selectedTab = .notifications
                } label: {
                    Text("Open Alerts")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 72)
                }
                .buttonStyle(.bordered)
                .focusSection()
            }
        }
    }

    private func channelShelf(title: String, channels: [IPTVChannel]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(title: title)
            ScrollView(.horizontal) {
                HStack(spacing: 24) {
                    ForEach(channels.prefix(12)) { channel in
                        let cue = HayReelLiveTVPresentation.guideNowCue(
                            programs: session.programs(for: channel), at: .now)
                        Button {
                            session.tune(to: channel)
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(channel.number.map { "#\($0)" } ?? "LIVE")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(HayReelTheme.live)
                                Text(channel.name)
                                    .font(.headline)
                                    .foregroundStyle(HayReelTheme.textPrimary)
                                    .lineLimit(2)
                                if let current = cue.current {
                                    Text(
                                        HayReelLiveTVPresentation.nowCaption(
                                            title: current.title,
                                            remaining: cue.remaining(at: .now)
                                        )
                                    )
                                    .font(.subheadline)
                                    .foregroundStyle(HayReelTheme.textSecondary)
                                    .lineLimit(2)
                                }
                                if let upNext = cue.upNextCaption {
                                    Text(upNext)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(HayReelTheme.accent)
                                        .lineLimit(2)
                                }
                                if let then = cue.thenCaption {
                                    Text(then)
                                        .font(.caption)
                                        .foregroundStyle(HayReelTheme.textSecondary)
                                        .lineLimit(2)
                                }
                            }
                            .padding(24)
                            .frame(width: HayReelTheme.shelfCardWidth, height: HayReelTheme.shelfCardHeight, alignment: .topLeading)
                            .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.vertical, 8)
            }
            .focusSection()
        }
    }

    private var liveTVUpNextShelf: some View {
        let items = session.liveTVUpNext
        return VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Up Next on Live TV",
                subtitle: items.isEmpty
                    ? "Favorite channels show their next guide listings here."
                    : "\(items.count) upcoming from favorites"
            )
            if items.isEmpty {
                Button {
                    session.openLiveTVGuide(jumpToNow: true)
                } label: {
                    Text("Browse Guide")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 72)
                }
                .buttonStyle(.bordered)
                .focusSection()
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(items.prefix(8)) { item in
                            Button {
                                session.tune(to: item.channel)
                            } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Text(item.channel.number.map { "#\($0)" } ?? item.channel.name)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(HayReelTheme.accent)
                                        Spacer()
                                        Text("UP NEXT")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(HayReelTheme.highlight)
                                    }
                                    Text(item.program.title)
                                        .font(.headline)
                                        .foregroundStyle(HayReelTheme.textPrimary)
                                        .lineLimit(2)
                                    Text(item.program.startDate.formatted(date: .omitted, time: .shortened))
                                        .font(.subheadline)
                                        .foregroundStyle(HayReelTheme.textSecondary)
                                    Text(item.channel.name)
                                        .font(.caption)
                                        .foregroundStyle(HayReelTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                .padding(24)
                                .frame(width: HayReelTheme.shelfCardWidth, height: HayReelTheme.shelfCardHeight, alignment: .topLeading)
                                .background(HayReelTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                            .buttonStyle(.card)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
    }

    private var sportsToday: some View {
        let liveRows = SportsHubPresentation.liveNowRows(from: session.feedGames)
        let summary = SportsHubPresentation.liveNowSummary(from: session.feedGames)
        return VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Sports Today",
                subtitle: liveRows.isEmpty && session.liveSportsEvents.isEmpty
                    ? "No live scoreboard or guide matchups right now."
                    : summary.headline
            )
            ScrollView(.horizontal) {
                HStack(spacing: 24) {
                    NavigationLink {
                        HayReelSportsLiveNowView()
                    } label: {
                        HayReelSportsEventCardLabel(
                            league: "Live Now",
                            title: summary.liveCount == 0 ? "Open diagnostics" : "\(summary.matchedCount) matched",
                            detail: summary.detail,
                            badge: summary.liveCount > 0 ? "LIVE" : nil,
                            matchLine: liveRows.first.flatMap {
                                SportsHubPresentation.liveNowMatchLine(for: $0.game)
                            },
                            matchEmphasis: liveRows.first?.bestConfidence == .high
                        )
                    }
                    .buttonStyle(.card)

                    ForEach(liveRows.prefix(8)) { row in
                        sportsGameCard(row.game)
                    }
                    ForEach(session.liveSportsEvents.prefix(8)) { event in
                        sportsEventCard(event)
                    }
                }
                .padding(.vertical, 8)
            }
            .focusSection()
        }
    }

    private var myTeams: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "My Teams",
                subtitle: session.favoriteTeams.isEmpty
                    ? "Follow teams from Sports matchup details."
                    : nil
            )
            if !session.myTeamsGames.isEmpty || !session.myTeamsEvents.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(session.myTeamsGames.prefix(8)) { game in
                            sportsGameCard(game)
                        }
                        ForEach(session.myTeamsEvents.prefix(8)) { event in
                            sportsEventCard(event)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            } else {
                jumpToSportsButton
            }
        }
    }

    private var myLeagues: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "My Leagues",
                subtitle: session.favoriteLeagues.isEmpty
                    ? "Follow leagues from the Sports hub filters."
                    : nil
            )
            if !session.myLeaguesGames.isEmpty || !session.myLeaguesEvents.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(session.myLeaguesGames.prefix(8)) { game in
                            sportsGameCard(game)
                        }
                        ForEach(session.myLeaguesEvents.prefix(8)) { event in
                            sportsEventCard(event)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            } else if !session.favoriteLeagues.isEmpty {
                Text("No games for followed leagues in the current window.")
                    .foregroundStyle(HayReelTheme.textSecondary)
            } else {
                jumpToSportsButton
            }
        }
    }

    private var upcomingSports: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(title: "Upcoming Sports")
            if session.upcomingSportsEvents.isEmpty {
                Text("Guide-backed upcoming games appear here.")
                    .foregroundStyle(HayReelTheme.textSecondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(session.upcomingSportsEvents.prefix(10)) { event in
                            sportsEventCard(event)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
    }

    private var jumpToSportsButton: some View {
        Button {
            session.selectedTab = .sports
        } label: {
            Text("Open Sports Hub")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 72)
        }
        .buttonStyle(.bordered)
        .focusSection()
    }

    private func sportsEventCard(_ event: SportsEvent) -> some View {
        Button {
            session.openSportsDetail(event: event)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(event.league.rawValue)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.accent)
                    Spacer()
                    if event.isLive(at: .now) {
                        Text("LIVE")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HayReelTheme.live)
                    }
                }
                Text(event.title)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .lineLimit(2)
                Text(event.start.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline)
                    .foregroundStyle(HayReelTheme.textSecondary)
                Text("\(event.channels.count) stream\(event.channels.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            .padding(24)
            .frame(width: HayReelTheme.shelfCardWidth, height: HayReelTheme.shelfCardHeight, alignment: .topLeading)
            .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.card)
    }

    private func sportsGameCard(_ game: SportsFeedGame) -> some View {
        Button {
            session.openSportsDetail(game: game)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(game.league.rawValue)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.accent)
                    Spacer()
                    if game.isLive {
                        Text("LIVE")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HayReelTheme.live)
                    }
                }
                Text(game.title)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .lineLimit(2)
                Text(scoreLine(for: game))
                    .font(.subheadline)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(2)
                if let matchLine = SportsHubPresentation.liveNowMatchLine(for: game) {
                    Text(matchLine)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(
                            game.bestStreamConfidence == .high
                                ? HayReelTheme.live
                                : HayReelTheme.textSecondary
                        )
                        .lineLimit(1)
                }
            }
            .padding(24)
            .frame(width: HayReelTheme.shelfCardWidth, height: HayReelTheme.shelfCardHeight, alignment: .topLeading)
            .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.card)
    }

    private func scoreLine(for game: SportsFeedGame) -> String {
        if let away = game.awayScore, let home = game.homeScore {
            return "\(away) – \(home)"
        }
        return game.start.formatted(date: .abbreviated, time: .shortened)
    }

    private var continueWatching: some View {
        libraryPosterShelf(
            title: "Continue Watching",
            subtitle: session.continueWatching.isEmpty ? "Resume progress appears here." : nil,
            items: Array(session.continueWatching.prefix(10)),
            emptyActionTitle: "Browse Library"
        )
    }

    private var continueListening: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Continue Listening",
                subtitle: session.continueListening.isEmpty
                    ? "Audiobooks and podcasts resume here."
                    : nil
            )
            if session.continueListening.isEmpty {
                Button {
                    session.selectedTab = .listen
                } label: {
                    Text("Open Listen")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 72)
                }
                .buttonStyle(.bordered)
                .focusSection()
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(session.continueListening.prefix(10)) { item in
                            HayReelAudioShelfCard(
                                title: item.title,
                                subtitle: item.subtitle,
                                badge: item.kind == .audiobook ? "BOOK" : "PODCAST",
                                accentHex: item.accent,
                                progress: item.progressFraction,
                                meta: item.durationLabel,
                                systemImage: item.kind.systemImage
                            ) {
                                session.playAudio(item)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
    }

    private var requestsShelf: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Requests",
                subtitle: session.availableMediaRequests.isEmpty
                    ? (session.openMediaRequests.isEmpty
                        ? "Request missing movies and shows from the Requests tab."
                        : "\(session.openMediaRequests.count) in progress")
                    : "\(session.availableMediaRequests.count) available · \(session.openMediaRequests.count) in progress"
            )
            if !session.availableMediaRequests.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(session.availableMediaRequests.prefix(10)) { item in
                            HayReelPosterCard(
                                title: item.title,
                                subtitle: item.year.map(String.init) ?? item.subtitle,
                                badge: "AVAILABLE",
                                accentHex: item.accent
                            ) {
                                session.openFulfilledRequest(item)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            } else if let open = session.openMediaRequests.first {
                Button {
                    session.selectedTab = .requests
                } label: {
                    HStack(spacing: 24) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(open.title)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(HayReelTheme.textPrimary)
                            Text(open.statusDetail)
                                .font(.body)
                                .foregroundStyle(HayReelTheme.textSecondary)
                        }
                        Spacer()
                        Text(open.status.title.uppercased())
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HayReelTheme.highlight)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
                    .background(HayReelTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.card)
                .focusSection()
            } else {
                Button {
                    session.selectedTab = .requests
                } label: {
                    Text("Open Requests")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 72)
                }
                .buttonStyle(.bordered)
                .focusSection()
            }
        }
    }

    private var watchTogetherShelf: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Watch Together",
                subtitle: session.activeWatchParty.map {
                    "\($0.phase.title) · code \($0.code) · \($0.participantCount) people"
                } ?? "Start a party from Library or the Together tab."
            )
            if let party = session.activeWatchParty {
                Button {
                    session.selectedTab = .together
                    session.openWatchPartyDetail(id: party.id)
                } label: {
                    HStack(spacing: 24) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(party.title)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(HayReelTheme.textPrimary)
                            Text(party.statusLabel)
                                .font(.body)
                                .foregroundStyle(HayReelTheme.textSecondary)
                        }
                        Spacer()
                        Text(party.code)
                            .font(.system(.title2, design: .monospaced).weight(.bold))
                            .foregroundStyle(HayReelTheme.highlight)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
                    .background(HayReelTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.card)
                .focusSection()
            } else {
                Button {
                    session.selectedTab = .together
                } label: {
                    Text("Open Watch Together")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 72)
                }
                .buttonStyle(.bordered)
                .focusSection()
            }
        }
    }

    private var downloadsReady: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Downloads Ready",
                subtitle: session.readyDownloads.isEmpty
                    ? "Cached titles for living-room playback."
                    : "\(session.readyDownloads.count) ready · \(session.activeDownloads.count) active"
            )
            if session.readyDownloads.isEmpty {
                Button {
                    session.selectedTab = .downloads
                } label: {
                    Text("Open Downloads")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 72)
                }
                .buttonStyle(.bordered)
                .focusSection()
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(session.readyDownloads.prefix(10)) { item in
                            HayReelPosterCard(
                                title: item.title,
                                subtitle: item.subtitle,
                                badge: "READY",
                                accentHex: item.accent
                            ) {
                                session.playDownload(item)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
    }

    private var favoriteMoviesShelf: some View {
        libraryPosterShelf(
            title: "Favorite Movies",
            subtitle: session.favoriteMovies.isEmpty ? "Favorite a movie from Library detail." : nil,
            items: Array(session.favoriteMovies.prefix(10)),
            emptyActionTitle: session.favoriteMovies.isEmpty ? "Open Library" : nil
        )
    }

    private var favoriteSeriesShelf: some View {
        libraryPosterShelf(
            title: "Favorite TV Shows",
            subtitle: session.favoriteSeries.isEmpty ? "Favorite a series from Library detail." : nil,
            items: Array(session.favoriteSeries.prefix(10)),
            emptyActionTitle: session.favoriteSeries.isEmpty ? "Open Library" : nil
        )
    }

    private var recentlyAddedMovies: some View {
        libraryPosterShelf(
            title: "Recently Added Movies",
            items: Array(session.recentlyAddedMovies.prefix(10))
        )
    }

    private var recentlyAddedSeries: some View {
        libraryPosterShelf(
            title: "Recently Added TV Shows",
            items: Array(session.recentlyAddedSeries.prefix(10))
        )
    }

    private func libraryPosterShelf(
        title: String,
        subtitle: String? = nil,
        items: [MediaItem],
        emptyActionTitle: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(title: title, subtitle: subtitle)
            if items.isEmpty {
                if let emptyActionTitle {
                    Button {
                        session.selectedTab = .library
                    } label: {
                        Text(emptyActionTitle)
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 72)
                    }
                    .buttonStyle(.bordered)
                    .focusSection()
                }
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 24) {
                        ForEach(items) { item in
                            HayReelPosterCard(
                                title: item.title,
                                subtitle: item.year.map(String.init) ?? item.subtitle,
                                badge: item.resumePositionTicks > 0 ? "RESUME" : nil,
                                accentHex: item.accent
                            ) {
                                session.openLibraryDetail(itemID: item.id)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
        }
    }
}
