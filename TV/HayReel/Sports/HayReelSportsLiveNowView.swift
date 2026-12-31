import SwiftUI

/// Sports Live Now diagnostics board for Apple TV.
/// Focus-first ranked IPTV evidence for live scoreboard games — confidence,
/// match reasons, Watch / Manual / Matchup actions. Behavior-only over shared
/// `SportsFeedGame` / `SportsStreamCandidate` / `SportsHubPresentation`.
struct HayReelSportsLiveNowView: View {
    @Environment(HayReelSession.self) private var session
    @State private var filter: SportsHubPresentation.LiveNowFilter = .all

    private var summary: SportsHubPresentation.LiveNowBoardSummary {
        SportsHubPresentation.liveNowSummary(from: session.feedGames)
    }

    private var rows: [SportsHubPresentation.LiveNowBoardRow] {
        SportsHubPresentation.liveNowRows(
            from: session.feedGames,
            filter: filter,
            isFavoriteTeam: { name, league in
                session.isFavoriteTeam(name, league: league)
            },
            isFavoriteLeague: { league in
                session.isFavoriteLeague(league)
            }
        )
    }

    var body: some View {
        @Bindable var session = session
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 28) {
                header
                filterStrip
                if session.feedLoading && session.feedGames.isEmpty {
                    loadingCard
                } else if rows.isEmpty {
                    emptyCard
                } else {
                    ForEach(rows) { row in
                        liveRow(row)
                    }
                }
                guideLiveSection
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 36)
        }
        .background(HayReelBackdrop())
        .navigationTitle("Live Now")
        .task {
            if session.feedGames.isEmpty {
                await session.refreshSportsFeed()
            }
        }
        .fullScreenCover(item: $session.sportsManualPicker) { route in
            HayReelSportsManualChannelPicker(route: route)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Live Now")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(summary.headline)
                .font(.title3.weight(.semibold))
                .foregroundStyle(HayReelTheme.accent)
            Text(summary.detail)
                .font(.body)
                .foregroundStyle(HayReelTheme.textSecondary)
            if session.feedStale {
                Text("Scoreboard data is stale — refresh before treating matches as current.")
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.live)
            }
            if let feedError = session.feedError {
                Text(feedError)
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.live)
            }
            HStack(spacing: 16) {
                Button {
                    Task { await session.refreshSportsFeed() }
                } label: {
                    Label(
                        session.feedLoading ? "Refreshing…" : "Refresh Scores",
                        systemImage: "arrow.clockwise"
                    )
                    .font(.headline)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.card)
                .disabled(session.feedLoading)

                Button {
                    session.openLiveTVGuide(jumpToNow: true)
                } label: {
                    Label("Open Guide", systemImage: "tv")
                        .font(.headline)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.card)
            }
        }
        .focusSection()
    }

    private var filterStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 14) {
                ForEach(SportsHubPresentation.LiveNowFilter.allCases) { option in
                    Button {
                        filter = option
                    } label: {
                        Text(option.rawValue)
                            .font(.headline)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.card)
                    .tint(filter == option ? HayReelTheme.accent : HayReelTheme.textSecondary)
                }
            }
            .padding(.vertical, 6)
        }
        .focusSection()
    }

    private var loadingCard: some View {
        Text("Loading live scoreboard…")
            .font(.title3)
            .foregroundStyle(HayReelTheme.textSecondary)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var emptyCard: some View {
        let message: String = {
            switch filter {
            case .all:
                return "No live scoreboard games right now. Try another day on the Sports hub, or open the guide."
            case .matched:
                return "No live games have a ranked IPTV match. Unmatched games still appear under All."
            case .unmatched:
                return "Every live game has at least one ranked stream."
            case .myTeams:
                return session.favoriteTeams.isEmpty
                    ? "Follow teams from a matchup to filter Live Now to My Teams."
                    : "None of your followed teams are live right now."
            case .myLeagues:
                return session.favoriteLeagues.isEmpty
                    ? "Follow leagues from a matchup to filter Live Now to My Leagues."
                    : "None of your followed leagues are live right now."
            }
        }()
        return Text(message)
            .font(.title3)
            .foregroundStyle(HayReelTheme.textSecondary)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func liveRow(_ row: SportsHubPresentation.LiveNowBoardRow) -> some View {
        let game = row.game
        let preview = Array(row.candidates.prefix(SportsHubPresentation.liveNowCandidatePreviewLimit))
        let extra = max(0, row.candidates.count - preview.count)

        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        Text(game.league.rawValue)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HayReelTheme.accent)
                        Text("LIVE")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HayReelTheme.live)
                        if let best = row.bestConfidence {
                            Text(best.label)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(
                                    best == .high ? HayReelTheme.live : HayReelTheme.textSecondary
                                )
                        } else {
                            Text("Unmatched")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(HayReelTheme.textSecondary)
                        }
                        Spacer(minLength: 0)
                        Text(game.source)
                            .font(.caption)
                            .foregroundStyle(HayReelTheme.textSecondary)
                    }
                    Text(game.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(HayReelTheme.textPrimary)
                        .lineLimit(2)
                    Text(SportsHubPresentation.liveNowScoreLine(for: game))
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                    if let matchLine = SportsHubPresentation.liveNowMatchLine(for: game) {
                        Text(matchLine)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(
                                row.bestConfidence == .high
                                    ? HayReelTheme.live
                                    : HayReelTheme.textSecondary
                            )
                    }
                }
                Spacer(minLength: 12)
                actionColumn(for: row)
            }

            if row.isMatched {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Ranked streams")
                        .font(.headline)
                        .foregroundStyle(HayReelTheme.accent)
                    ForEach(preview) { candidate in
                        candidateRow(candidate, game: game)
                    }
                    if extra > 0 {
                        Text("+\(extra) more ranked stream\(extra == 1 ? "" : "s") available at Watch")
                            .font(.callout)
                            .foregroundStyle(HayReelTheme.textSecondary)
                    }
                }
            } else {
                Text("No IPTV guide or channel title currently names both \(game.away) and \(game.home). Choose a channel manually or open the guide.")
                    .font(.body)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
        }
        .padding(28)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(
                    row.bestConfidence == .high
                        ? HayReelTheme.live.opacity(0.45)
                        : HayReelTheme.border,
                    lineWidth: 1
                )
        )
        .focusSection()
    }

    private func actionColumn(for row: SportsHubPresentation.LiveNowBoardRow) -> some View {
        let game = row.game
        return VStack(spacing: 12) {
            if let best = row.candidates.first {
                Button {
                    session.watchSports(game: game, channel: best.channel)
                } label: {
                    Label("Watch", systemImage: "play.fill")
                        .font(.headline)
                        .frame(minWidth: 160, minHeight: 56)
                }
                .buttonStyle(.card)
            }

            if SportsHubPresentation.allowsManualChannelPick(
                isLive: game.isLive,
                feedStale: session.feedStale
            ) {
                Button {
                    session.openSportsManualPicker(game: game)
                } label: {
                    Label("Manual", systemImage: "magnifyingglass")
                        .font(.headline)
                        .frame(minWidth: 160, minHeight: 56)
                }
                .buttonStyle(.card)
            }

            Button {
                session.openSportsDetail(game: game)
            } label: {
                Label("Matchup", systemImage: "info.circle")
                    .font(.headline)
                    .frame(minWidth: 160, minHeight: 56)
            }
            .buttonStyle(.card)
        }
    }

    private func candidateRow(_ candidate: SportsStreamCandidate, game: SportsFeedGame) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(candidate.channel.number.map { "#\($0)" } ?? "CH")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.live)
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
                    .lineLimit(1)
                Text(SportsHubPresentation.confidenceCaption(for: candidate))
                    .font(.caption)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button {
                session.watchSports(game: game, channel: candidate.channel)
            } label: {
                Image(systemName: "play.fill")
                    .font(.title3)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(.card)
        }
        .padding(16)
        .background(HayReelTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var guideLiveSection: some View {
        let events = session.liveSportsEvents
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                HayReelSectionHeader(
                    title: "Also Live in Your Guide",
                    subtitle: "Guide-parsed matchups with attached channels. Not scoreboard evidence."
                )
                ForEach(events.prefix(12)) { event in
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(event.league.rawValue)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(HayReelTheme.accent)
                            Text(event.title)
                                .font(.headline)
                                .foregroundStyle(HayReelTheme.textPrimary)
                                .lineLimit(1)
                            Text("\(event.channels.count) channel\(event.channels.count == 1 ? "" : "s")")
                                .font(.callout)
                                .foregroundStyle(HayReelTheme.textSecondary)
                        }
                        Spacer(minLength: 8)
                        if let channel = event.channels.first {
                            Button {
                                session.watchSports(event: event, channel: channel)
                            } label: {
                                Label("Watch", systemImage: "play.fill")
                                    .font(.headline)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.card)
                        }
                        Button {
                            session.openSportsDetail(event: event)
                        } label: {
                            Label("Open", systemImage: "chevron.right")
                                .font(.headline)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.card)
                    }
                    .padding(18)
                    .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .focusSection()
        }
    }
}
