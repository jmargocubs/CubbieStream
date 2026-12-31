import SwiftUI

/// Full-screen Live TV / Sports / Library / Listen playback for Apple TV.
/// Owns chrome and zap; stream decode runs through `HayReelPlayerController` (AetherEngine).
struct HayReelPlaybackView: View {
    @Environment(HayReelSession.self) private var session
    let route: HayReelPlaybackRoute

    @State private var chromeVisible = true
    @State private var hideChromeTask: Task<Void, Never>?
    @State private var now = Date.now
    @State private var channelZapPeek: HayReelLiveTVPresentation.ChannelZapPeek?
    @State private var channelZapPeekProgress: Double = 0
    @State private var channelZapSettleTask: Task<Void, Never>?
    @State private var showsChannelNumberPad = false

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var watchTab: HayReelLiveWatchChromeTab {
        session.liveWatchChromeTab
    }

    private var showsGameChrome: Bool {
        route.supportsChannelZap && session.showsSportsWatchChrome
    }

    private var availableWatchTabs: [HayReelLiveWatchChromeTab] {
        HayReelLiveWatchChromeTab.available(showsGame: showsGameChrome)
    }

    var body: some View {
        @Bindable var session = session
        ZStack {
            playerSurface

            LinearGradient(
                colors: [.black.opacity(0.55), .clear, .black.opacity(0.7)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .opacity(chromeVisible || watchTab != .player ? 1 : 0)
            .allowsHitTesting(false)

            if chromeVisible || watchTab != .player {
                VStack(spacing: 0) {
                    if route.supportsChannelZap, watchTab == .player, let hud = liveWatchHUD {
                        HStack(alignment: .top) {
                            HayReelLiveWatchHUD(hud: hud)
                            Spacer(minLength: 16)
                            VStack(alignment: .trailing, spacing: 12) {
                                if let bug = session.sportsScoreBug,
                                   SportsHubPresentation.scoreBugOpensGameTab(
                                       hasSportsWatchChrome: showsGameChrome,
                                       bug: bug
                                   ) {
                                    HayReelSportsScoreBug(
                                        bug: bug,
                                        onOpenGame: openSportsGameFromScoreBug
                                    )
                                }
                                engineBadge
                            }
                        }
                    } else {
                        topBar
                    }
                    if route.supportsChannelZap {
                        watchTabStrip
                            .padding(.top, 16)
                    }
                    Spacer()
                    if route.supportsChannelZap, watchTab == .details {
                        HStack {
                            liveWatchPanelContent
                            Spacer(minLength: 0)
                        }
                        .padding(.bottom, 20)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    } else if route.supportsChannelZap, watchTab == .game, showsGameChrome {
                        HStack {
                            sportsWatchPanelContent
                            Spacer(minLength: 0)
                        }
                        .padding(.bottom, 20)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    } else if route.supportsChannelZap, watchTab == .guide {
                        HStack {
                            liveWatchGuideContent
                            Spacer(minLength: 0)
                        }
                        .padding(.bottom, 20)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    } else {
                        statusBanner
                        controls
                    }
                }
                .padding(48)
                .transition(.opacity)
            }

            // Persistent Sports score bug while chrome is hidden on the Player tab.
            // Focus/select still opens Game so the living-room bug is a real control.
            if !chromeVisible,
               watchTab == .player,
               showsGameChrome,
               let bug = session.sportsScoreBug,
               SportsHubPresentation.showsPersistentScoreBug(
                   hasSportsWatchChrome: true,
                   bug: bug
               ) {
                VStack {
                    HStack {
                        Spacer(minLength: 0)
                        HayReelSportsScoreBug(
                            bug: bug,
                            compact: true,
                            onOpenGame: openSportsGameFromScoreBug
                        )
                    }
                    Spacer(minLength: 0)
                }
                .padding(48)
                .transition(.opacity)
                .zIndex(5)
            }

            if let channelZapPeek {
                VStack {
                    HStack {
                        Spacer(minLength: 0)
                        HayReelChannelZapPeekCard(
                            peek: channelZapPeek,
                            progress: max(channelZapPeekProgress, 0.55)
                        )
                    }
                    Spacer(minLength: 0)
                }
                .padding(48)
                .transition(.opacity.combined(with: .move(edge: .top)))
                .allowsHitTesting(false)
            }

            if showsChannelNumberPad, route.supportsChannelZap {
                HayReelChannelNumberPadOverlay(
                    channels: session.channels,
                    onTune: { channel in
                        tuneFromChannelNumberPad(channel)
                    },
                    onClose: { showsChannelNumberPad = false }
                )
                .transition(.opacity)
                .zIndex(30)
            }
        }
        .animation(.easeOut(duration: 0.16), value: channelZapPeek?.channelName)
        .animation(.easeOut(duration: 0.18), value: showsChannelNumberPad)
        .background(Color.black.ignoresSafeArea())
        .onAppear {
            if !route.supportsChannelZap {
                session.setLiveWatchChromeTab(.player)
            }
            clampWatchTab()
            startRoute(route)
            if route.supportsChannelZap {
                session.syncLiveProgramSurface()
            }
            revealChrome()
            refreshSportsGameDetailIfNeeded()
        }
        .onDisappear {
            clearChannelZapPeek(animated: false)
            showsChannelNumberPad = false
        }
        .onChange(of: route.id) { _, _ in
            clearChannelZapPeek(animated: false)
            if !route.supportsChannelZap {
                session.setLiveWatchChromeTab(.player)
            }
            clampWatchTab()
            startRoute(route)
            if route.supportsChannelZap {
                session.syncLiveProgramSurface()
            }
            if watchTab == .player {
                revealChrome()
            }
            refreshSportsGameDetailIfNeeded(force: true)
        }
        .onChange(of: showsGameChrome) { _, available in
            if !available, watchTab == .game {
                session.setLiveWatchChromeTab(.player)
            }
            if available {
                refreshSportsGameDetailIfNeeded()
            }
        }
        .onChange(of: session.player.phase) { _, _ in
            if route.supportsChannelZap {
                session.publishSystemNowPlaying()
            }
        }
        .onReceive(clock) { date in
            now = date
            if route.supportsChannelZap {
                session.publishSystemNowPlaying()
            }
            if showsGameChrome {
                _ = session.refreshSportsFeedWhileWatching(now: date)
            }
        }
        .task(id: showsGameChrome) {
            guard showsGameChrome else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(SportsHubPresentation.liveScoreRefreshInterval))
                if Task.isCancelled { break }
                _ = session.refreshSportsFeedWhileWatching(now: .now, minimumInterval: 0)
            }
        }
        .fullScreenCover(item: $session.sportsManualPicker) { pickerRoute in
            HayReelSportsManualChannelPicker(route: pickerRoute)
        }
        .onExitCommand {
            if showsChannelNumberPad {
                showsChannelNumberPad = false
                revealChrome()
            } else if watchTab != .player {
                session.setLiveWatchChromeTab(.player)
                revealChrome()
            } else if chromeVisible {
                leaveWatchCover()
            } else {
                revealChrome()
            }
        }
        .onPlayPauseCommand {
            session.player.togglePlayPause()
            revealChrome()
        }
        .focusable()
        .onMoveCommand { direction in
            revealChrome()
            guard route.supportsChannelZap else { return }
            switch direction {
            case .up:
                if watchTab == .player {
                    performChannelZap(offset: -1)
                }
            case .down:
                if watchTab == .player {
                    performChannelZap(offset: 1)
                }
            case .left:
                cycleWatchTab(backward: true)
            case .right:
                cycleWatchTab(backward: false)
            default:
                break
            }
        }
    }

    private func openChannelNumberPad() {
        guard route.supportsChannelZap else { return }
        hideChromeTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            showsChannelNumberPad = true
            chromeVisible = true
        }
    }

    /// Tune from the in-player number pad, keep the watch cover up, and flash settle chrome.
    private func tuneFromChannelNumberPad(_ channel: IPTVChannel) {
        showsChannelNumberPad = false
        session.tune(to: channel)
        revealChrome()
        let programs = session.liveSurfacePrograms(for: channel)
        let peek = HayReelLiveTVPresentation.channelZapSettledPeek(
            channel: channel,
            programs: programs.isEmpty ? session.programs(for: channel) : programs,
            direction: .number,
            at: now
        )
        presentChannelZapSettle(peek)
    }

    /// Zap via Siri Remote / buttons, then briefly show the settled channel card.
    private func performChannelZap(offset: Int) {
        guard route.supportsChannelZap, offset == -1 || offset == 1 else { return }
        let direction = HayReelLiveTVPresentation.ChannelZapPeek.Direction(offset: offset)
        session.zap(offset: offset)
        revealChrome()
        guard let channelID = liveChannelID,
              let channel = session.channel(id: channelID) else {
            clearChannelZapPeek(animated: true)
            return
        }
        let programs = session.liveSurfacePrograms(for: channel)
        let peek = HayReelLiveTVPresentation.channelZapSettledPeek(
            channel: channel,
            programs: programs.isEmpty ? session.programs(for: channel) : programs,
            direction: direction,
            at: now
        )
        presentChannelZapSettle(peek)
    }

    /// Classic last-channel swap from in-player chrome.
    private func performLastChannel() {
        guard route.supportsChannelZap else { return }
        guard session.swapToLastChannel() else {
            revealChrome()
            return
        }
        revealChrome()
        guard let channelID = liveChannelID,
              let channel = session.channel(id: channelID) else {
            clearChannelZapPeek(animated: true)
            return
        }
        let programs = session.liveSurfacePrograms(for: channel)
        let peek = HayReelLiveTVPresentation.lastChannelPeek(
            channel: channel,
            programs: programs.isEmpty ? session.programs(for: channel) : programs,
            at: now
        )
        presentChannelZapSettle(peek)
    }

    private func presentChannelZapSettle(_ peek: HayReelLiveTVPresentation.ChannelZapPeek) {
        channelZapSettleTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            channelZapPeek = peek
            channelZapPeekProgress = 1
        }
        channelZapSettleTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(HayReelLiveTVPresentation.channelZapSettleSeconds))
            guard !Task.isCancelled else { return }
            clearChannelZapPeek(animated: true)
        }
    }

    private func clearChannelZapPeek(animated: Bool) {
        channelZapSettleTask?.cancel()
        channelZapSettleTask = nil
        if animated {
            withAnimation(.easeOut(duration: 0.16)) {
                channelZapPeek = nil
                channelZapPeekProgress = 0
            }
        } else {
            channelZapPeek = nil
            channelZapPeekProgress = 0
        }
    }

    private func cycleWatchTab(backward: Bool) {
        let tabs = availableWatchTabs
        guard let index = tabs.firstIndex(of: watchTab) else {
            session.setLiveWatchChromeTab(tabs.first ?? .player)
            revealChrome()
            return
        }
        let next = backward
            ? (index - 1 + tabs.count) % tabs.count
            : (index + 1) % tabs.count
        session.setLiveWatchChromeTab(tabs[next])
        revealChrome()
        if tabs[next] == .game {
            refreshSportsGameDetailIfNeeded(force: true)
        }
    }

    private func clampWatchTab() {
        guard !availableWatchTabs.contains(watchTab) else { return }
        session.setLiveWatchChromeTab(.player)
    }

    private var topBar: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Text(subtitle)
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(2)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 12) {
                if let bug = session.sportsScoreBug,
                   SportsHubPresentation.scoreBugOpensGameTab(
                       hasSportsWatchChrome: showsGameChrome,
                       bug: bug
                   ) {
                    HayReelSportsScoreBug(
                        bug: bug,
                        compact: true,
                        onOpenGame: openSportsGameFromScoreBug
                    )
                }
                engineBadge
            }
        }
    }

    /// Score bug → Game tab: reveal chrome, switch tab, refresh detail payload.
    private func openSportsGameFromScoreBug() {
        guard showsGameChrome,
              availableWatchTabs.contains(.game) else { return }
        session.setLiveWatchChromeTab(.game)
        revealChrome()
        refreshSportsGameDetailIfNeeded(force: true)
    }

    private var engineBadge: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(badgeLabel)
                .font(.caption.weight(.bold))
                .foregroundStyle(route.supportsChannelZap ? HayReelTheme.live : HayReelTheme.accent)
            if !session.player.engineVersion.isEmpty {
                Text("Aether \(session.player.engineVersion)")
                    .font(.caption2)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
        }
    }

    /// LIVE / ON NOW HUD for the Player tab while chrome is visible.
    private var liveWatchHUD: HayReelLiveTVPresentation.WatchHUD? {
        guard route.supportsChannelZap,
              let channelID = liveChannelID,
              let channel = session.channel(id: channelID) else { return nil }
        return HayReelLiveTVPresentation.watchHUD(
            channel: channel,
            surface: session.liveProgramSurface,
            at: now
        )
    }

    private var watchTabStrip: some View {
        HStack(spacing: 16) {
            ForEach(availableWatchTabs) { tab in
                Button {
                    session.setLiveWatchChromeTab(tab)
                    revealChrome()
                    if tab == .game {
                        refreshSportsGameDetailIfNeeded(force: true)
                    }
                } label: {
                    Text(tab.title)
                        .font(.headline)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.card)
                .tint(watchTab == tab ? HayReelTheme.accent : HayReelTheme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .focusSection()
    }

    @ViewBuilder
    private var liveWatchPanelContent: some View {
        if let channelID = liveChannelID,
           let channel = session.channel(id: channelID) {
            let surfacePrograms = session.liveSurfacePrograms(for: channel)
            let details = Build111LiveTVWatchDetails.make(
                channel: channel,
                programs: surfacePrograms.isEmpty ? session.programs(for: channel) : surfacePrograms,
                now: now
            )
            HayReelLiveWatchPanel(
                details: details,
                channel: channel,
                isFavorite: session.isFavorite(channel),
                now: now,
                onFavorite: {
                    session.toggleFavorite(channel)
                    revealChrome()
                },
                onOpenGuide: {
                    session.setLiveWatchChromeTab(.guide)
                    revealChrome()
                },
                onPrevious: {
                    performChannelZap(offset: -1)
                },
                onNext: {
                    performChannelZap(offset: 1)
                },
                onChannelNumber: {
                    openChannelNumberPad()
                },
                lastChannelName: session.lastChannel?.name,
                canSwapLastChannel: session.canSwapLastChannel,
                onLastChannel: {
                    performLastChannel()
                },
                remindedUpcomingIDs: Set(
                    details.upcoming.compactMap { airing in
                        session.hasProgrammeReminder(channelID: channel.id, programID: airing.id)
                            ? airing.id
                            : nil
                    }
                ),
                onToggleUpcomingReminder: { airing in
                    let program = session.programs(for: channel).first(where: { $0.id == airing.id })
                        ?? EPGProgram(
                            id: airing.id,
                            channelID: channel.id,
                            title: airing.title,
                            startDate: airing.start,
                            endDate: airing.end,
                            synopsis: airing.summary
                        )
                    _ = session.toggleProgrammeReminder(
                        channel: channel, program: program, now: now)
                    revealChrome()
                }
            )
        }
    }

    @ViewBuilder
    private var liveWatchGuideContent: some View {
        HayReelLiveWatchGuidePanel(
            channels: session.watchGuideNeighbors(around: liveChannelID),
            allChannels: session.channels,
            categories: session.categories,
            favoriteIDs: session.favoriteChannelIDs,
            currentChannelID: liveChannelID,
            now: now,
            currentProgram: { session.currentProgram(for: $0, at: now) },
            isFavorite: { session.isFavorite($0) },
            onSelect: { channel in
                session.tune(to: channel)
                revealChrome()
            },
            onFavorite: { channel in
                session.toggleFavorite(channel)
                revealChrome()
            },
            onOpenFullGuide: {
                let channelID = liveChannelID
                session.minimizeLivePlayback()
                session.openLiveTVGuide(channelID: channelID, jumpToNow: true)
            }
        )
    }

    @ViewBuilder
    private var sportsWatchPanelContent: some View {
        let watching = session.nowWatchingSports
        let game = session.activeSportsWatchGame
        let league = session.activeSportsWatchLeague ?? game?.league
        HayReelSportsWatchPanel(
            title: watching?.title
                ?? game?.title
                ?? title,
            detail: watching?.detail
                ?? subtitle,
            league: league,
            game: game,
            sameLeagueLive: session.sameLeagueLiveGames,
            detailPayload: session.sportsGameDetail,
            detailLoading: session.sportsGameDetailLoading,
            detailStale: session.sportsGameDetailStale,
            detailError: session.sportsGameDetailError,
            isFavoriteAway: game.map { session.isFavoriteTeam($0.away, league: $0.league) } ?? false,
            isFavoriteHome: game.map { session.isFavoriteTeam($0.home, league: $0.league) } ?? false,
            isFavoriteLeague: league.map { session.isFavoriteLeague($0) } ?? false,
            onToggleAway: {
                guard let game else { return }
                session.toggleFavoriteTeam(game.away, league: game.league)
                revealChrome()
            },
            onToggleHome: {
                guard let game else { return }
                session.toggleFavoriteTeam(game.home, league: game.league)
                revealChrome()
            },
            onToggleLeague: {
                guard let league else { return }
                session.toggleFavoriteLeague(league)
                revealChrome()
            },
            onRetryDetail: {
                refreshSportsGameDetailIfNeeded(force: true)
            },
            canChooseManually: game.map {
                SportsHubPresentation.allowsManualChannelPick(
                    isLive: $0.isLive,
                    feedStale: session.feedStale
                )
            } ?? false,
            feedStale: session.feedStale,
            onChooseManually: {
                guard let game else { return }
                session.openSportsManualPicker(game: game)
                revealChrome()
            },
            onWatchLiveGame: { liveGame in
                guard let channel = liveGame.channels.first else { return }
                session.watchSports(game: liveGame, channel: channel)
                revealChrome()
            },
            onOpenMatchup: { liveGame in
                session.dismissPlayback()
                session.openSportsDetail(game: liveGame)
            },
            onOpenFullSports: {
                session.dismissPlayback()
                session.selectedTab = .sports
            }
        )
    }

    private func refreshSportsGameDetailIfNeeded(force: Bool = false) {
        guard showsGameChrome, let game = session.activeSportsWatchGame else { return }
        if !force,
           session.sportsGameDetail != nil,
           !session.sportsGameDetailLoading {
            return
        }
        Task { await session.loadSportsGameDetail(for: game) }
    }

    private var liveChannelID: String? {
        switch route {
        case .live(let channelID), .sports(_, let channelID):
            return channelID
        case .library, .audio:
            return nil
        }
    }

    private var statusBanner: some View {
        Group {
            if let note = session.liveFailoverNote {
                Text(note)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .background(HayReelTheme.surface.opacity(0.92), in: Capsule())
                    .padding(.bottom, 20)
            } else if let notice = session.liveTuneNotice, notice.isFailure, route.supportsChannelZap {
                VStack(alignment: .leading, spacing: 10) {
                    Text(HayReelLiveTVPresentation.failedTuneBannerTitle(channelName: title))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(HayReelTheme.live)
                    Text(notice.text)
                        .font(.callout)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
                .background(HayReelTheme.surface.opacity(0.94), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.bottom, 20)
            } else if session.player.isBusy || hasFailure {
                Text(session.player.statusText)
                    .font(.headline)
                    .foregroundStyle(hasFailure ? HayReelTheme.live : HayReelTheme.textPrimary)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .background(HayReelTheme.surface.opacity(0.92), in: Capsule())
                    .padding(.bottom, 20)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 28) {
            if route.supportsChannelZap {
                Button {
                    performChannelZap(offset: -1)
                } label: {
                    Label("Previous", systemImage: "chevron.up")
                }
                .buttonStyle(.bordered)
            }

            Button {
                session.player.togglePlayPause()
                revealChrome()
            } label: {
                Label(
                    session.player.isPlaying ? "Pause" : "Play",
                    systemImage: session.player.isPlaying ? "pause.fill" : "play.fill"
                )
            }
            .buttonStyle(.borderedProminent)

            if route.supportsChannelZap, hasFailure || session.liveTuneNotice?.isFailure == true {
                Button {
                    if !session.tryAnotherLiveStream() {
                        session.recordLiveTuneFailure(session.player.statusText)
                    }
                    revealChrome()
                } label: {
                    Label("Try another stream", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.bordered)
            }

            if route.supportsChannelZap {
                Button {
                    performLastChannel()
                } label: {
                    Label(
                        HayReelLiveTVPresentation.lastChannelButtonTitle,
                        systemImage: "arrow.left.arrow.right"
                    )
                }
                .buttonStyle(.bordered)
                .disabled(!session.canSwapLastChannel)
                .opacity(session.canSwapLastChannel ? 1 : 0.45)
                .accessibilityLabel(
                    HayReelLiveTVPresentation.lastChannelAccessibilityLabel(
                        partnerName: session.lastChannel?.name,
                        available: session.canSwapLastChannel
                    )
                )
                .accessibilityIdentifier("hayreel.live.player.last")

                Button {
                    openChannelNumberPad()
                } label: {
                    Label(
                        HayReelLiveTVPresentation.channelNumberPadTitle,
                        systemImage: "number"
                    )
                }
                .buttonStyle(.bordered)
                .accessibilityHint(HayReelLiveTVPresentation.inPlayerChannelNumberAccessibilityHint)
                .accessibilityIdentifier("hayreel.live.player.channelPad")

                Button {
                    session.setLiveWatchChromeTab(.details)
                    revealChrome()
                } label: {
                    Label("Details", systemImage: "info.circle")
                }
                .buttonStyle(.bordered)

                if showsGameChrome {
                    Button {
                        session.setLiveWatchChromeTab(.game)
                        revealChrome()
                        refreshSportsGameDetailIfNeeded(force: true)
                    } label: {
                        Label("Game", systemImage: "sportscourt")
                    }
                    .buttonStyle(.bordered)
                }

                Button {
                    session.setLiveWatchChromeTab(.guide)
                    revealChrome()
                } label: {
                    Label("Guide", systemImage: "list.bullet.rectangle")
                }
                .buttonStyle(.bordered)
            }

            Button {
                leaveWatchCover()
            } label: {
                Label(route.supportsChannelZap ? "Browse" : "Close", systemImage: "xmark")
            }
            .buttonStyle(.bordered)

            if route.supportsChannelZap {
                Button {
                    session.dismissPlayback()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(.bordered)

                Button {
                    performChannelZap(offset: 1)
                } label: {
                    Label("Next", systemImage: "chevron.down")
                }
                .buttonStyle(.bordered)
            }
        }
        .focusSection()
    }

    private func leaveWatchCover() {
        if route.supportsChannelZap {
            session.minimizeLivePlayback()
        } else {
            session.dismissPlayback()
        }
    }

    @ViewBuilder
    private var playerSurface: some View {
        let _ = session.player.surfaceGeneration
        session.player.surface
    }

    private var badgeLabel: String {
        switch route {
        case .live, .sports:
            return "LIVE"
        case .library(let itemID):
            if let party = session.activeWatchParty,
               party.itemID == itemID,
               party.phase == .playing || party.phase == .paused {
                return "TOGETHER"
            }
            return "PLAYING"
        case .audio(let id):
            return session.audioTitle(forPlayableID: id)?.badge ?? "LISTEN"
        }
    }

    private var title: String {
        switch route {
        case .live(let channelID):
            return session.channel(id: channelID)?.name ?? "Live TV"
        case .sports(_, let channelID):
            return session.channel(id: channelID)?.name ?? "Sports"
        case .library(let itemID):
            return session.libraryItem(id: itemID)?.title ?? "Library"
        case .audio(let id):
            return session.audioTitle(forPlayableID: id)?.title ?? "Listen"
        }
    }

    private var subtitle: String {
        switch route {
        case .live(let channelID):
            if let channel = session.channel(id: channelID),
               let program = session.currentProgram(for: channel, at: now) {
                return program.title
            }
            return "Live channel"
        case .sports(let eventID, _):
            return session.sportsEvent(id: eventID)?.title
                ?? session.feedGame(id: eventID)?.title
                ?? "Sports event"
        case .library(let itemID):
            guard let item = session.libraryItem(id: itemID) else { return "Title" }
            if let year = item.year {
                return "\(item.kind.rawValue) · \(year)"
            }
            return item.subtitle.isEmpty ? item.kind.rawValue : item.subtitle
        case .audio(let id):
            return session.audioTitle(forPlayableID: id)?.subtitle ?? "Audio"
        }
    }

    private var hasFailure: Bool {
        if case .failed = session.player.phase { return true }
        return false
    }

    private func startRoute(_ route: HayReelPlaybackRoute) {
        switch route {
        case .live(let channelID), .sports(_, let channelID):
            guard let channel = session.channel(id: channelID) else {
                session.player.fail("Channel not found.")
                return
            }
            guard let url = channel.streamURL else {
                let message = "This channel has no playable stream."
                if session.advanceLiveFailover(after: message) {
                    return
                }
                session.recordLiveTuneFailure(message)
                session.player.fail(message)
                return
            }
            // Reopening from the sticky NOW PLAYING strip must not restart a healthy stream.
            if session.player.activeURL == url,
               session.player.hasPlayed || session.player.isPlaying,
               !hasFailure {
                session.clearLiveFailoverNote()
                return
            }
            // Preview catalog uses a finite public HLS sample; treat real IPTV as live.
            let isLive = !session.usingPreviewCatalog
            session.clearLiveFailoverNote()
            session.player.play(url: url, isLive: isLive) { [session] message in
                if session.advanceLiveFailover(after: message) {
                    return
                }
                session.recordLiveTuneFailure(message)
            }

        case .library(let itemID):
            guard session.libraryItem(id: itemID) != nil else {
                session.player.fail("Title not found.")
                return
            }
            guard let url = session.streamURL(forLibraryItemID: itemID) else {
                session.player.fail("This title has no playable stream yet.")
                return
            }
            session.player.play(url: url, isLive: false)

        case .audio(let id):
            guard session.audioTitle(forPlayableID: id) != nil else {
                session.player.fail("Audio title not found.")
                return
            }
            guard let url = session.streamURL(forAudioID: id) else {
                session.player.fail("This title has no playable stream yet.")
                return
            }
            session.player.play(url: url, isLive: false)
        }
    }

    private func revealChrome() {
        withAnimation(.easeInOut(duration: 0.2)) {
            chromeVisible = true
        }
        hideChromeTask?.cancel()
        hideChromeTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            if session.player.isPlaying && watchTab == .player {
                withAnimation(.easeInOut(duration: 0.25)) {
                    chromeVisible = false
                }
            }
            // Details / Guide tabs keep chrome visible while the pinned player continues.
        }
    }
}
