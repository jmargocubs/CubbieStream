import SwiftUI

/// In-player Sports Game chrome for Apple TV.
/// Scoreboard header, same-league live zap targets, follow chips, and shared
/// game details (stats / box / news) while the AetherEngine session keeps playing.
struct HayReelSportsWatchPanel: View {
    let title: String
    let detail: String
    let league: SportsLeague?
    let game: SportsFeedGame?
    let sameLeagueLive: [SportsFeedGame]
    let detailPayload: SportsFeedDetail?
    let detailLoading: Bool
    let detailStale: Bool
    let detailError: String?
    let isFavoriteAway: Bool
    let isFavoriteHome: Bool
    let isFavoriteLeague: Bool
    let onToggleAway: () -> Void
    let onToggleHome: () -> Void
    let onToggleLeague: () -> Void
    let onRetryDetail: () -> Void
    let canChooseManually: Bool
    let feedStale: Bool
    let onChooseManually: () -> Void
    let onWatchLiveGame: (SportsFeedGame) -> Void
    let onOpenMatchup: (SportsFeedGame) -> Void
    let onOpenFullSports: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                followRow
                if canChooseManually {
                    Button(action: onChooseManually) {
                        Label("Choose channel manually", systemImage: "magnifyingglass")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                            .padding(.horizontal, 20)
                    }
                    .buttonStyle(.card)
                } else if feedStale, game?.isLive == true {
                    Text("Scoreboard data is stale — scores will refresh, then manual pick unlocks.")
                        .font(.callout)
                        .foregroundStyle(HayReelTheme.textSecondary)
                }
                if !sameLeagueLive.isEmpty {
                    alsoLiveSection
                }
                if let game {
                    HayReelSportsGameDetailsView(
                        game: game,
                        detail: detailPayload,
                        loading: detailLoading,
                        stale: detailStale,
                        error: detailError,
                        onRetry: onRetryDetail
                    )
                } else {
                    Text("Scoreboard details appear when this matchup is on today's feed.")
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                }
                Button(action: onOpenFullSports) {
                    Label("Open Sports Hub", systemImage: "sportscourt")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                        .padding(.horizontal, 20)
                }
                .buttonStyle(.card)
            }
            .padding(28)
        }
        .frame(maxWidth: 760, maxHeight: 620, alignment: .leading)
        .background(HayReelTheme.surface.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(HayReelTheme.border, lineWidth: 1)
        )
        .focusSection()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if let league {
                    Text(league.rawValue)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(HayReelTheme.accent)
                }
                Text("GAME")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.live)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(HayReelTheme.surfaceElevated, in: Capsule())
            }
            if let game, let awayScore = game.awayScore, let homeScore = game.homeScore {
                HStack(spacing: 20) {
                    scoreBlock(name: game.away, score: awayScore)
                    Text("–")
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(HayReelTheme.textSecondary)
                    scoreBlock(name: game.home, score: homeScore)
                }
                if let status = game.status, !status.isEmpty {
                    Text(status)
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                }
            } else {
                Text(title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .lineLimit(2)
                Text(detail)
                    .font(.body)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(2)
            }
        }
    }

    private func scoreBlock(name: String, score: String) -> some View {
        VStack(spacing: 4) {
            Text(score)
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .foregroundStyle(HayReelTheme.textPrimary)
                .monospacedDigit()
            Text(name)
                .font(.callout.weight(.semibold))
                .foregroundStyle(HayReelTheme.textSecondary)
                .lineLimit(1)
        }
        .frame(minWidth: 120)
    }

    private var followRow: some View {
        HStack(spacing: 14) {
            if let game {
                followChip(title: game.away, selected: isFavoriteAway, action: onToggleAway)
                followChip(title: game.home, selected: isFavoriteHome, action: onToggleHome)
                if let league {
                    followChip(title: league.rawValue, selected: isFavoriteLeague, action: onToggleLeague)
                }
            } else if let league {
                followChip(title: league.rawValue, selected: isFavoriteLeague, action: onToggleLeague)
            }
        }
    }

    private func followChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: selected ? "star.fill" : "star")
                .font(.headline)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
        }
        .buttonStyle(.card)
        .tint(selected ? HayReelTheme.highlight : HayReelTheme.textSecondary)
    }

    private var alsoLiveSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Also Live")
                .font(.headline)
                .foregroundStyle(HayReelTheme.accent)
            ForEach(sameLeagueLive.prefix(6)) { liveGame in
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(liveGame.title)
                            .font(.headline)
                            .foregroundStyle(HayReelTheme.textPrimary)
                            .lineLimit(1)
                        Text(scoreLine(for: liveGame))
                            .font(.callout)
                            .foregroundStyle(HayReelTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if liveGame.channels.first != nil {
                        Button {
                            onWatchLiveGame(liveGame)
                        } label: {
                            VStack(spacing: 4) {
                                Label("Watch", systemImage: "play.fill")
                                    .font(.headline)
                                if let best = liveGame.bestStreamConfidence {
                                    Text(best.label)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(
                                            best == .high ? HayReelTheme.live : HayReelTheme.textSecondary
                                        )
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.card)
                    } else {
                        Button {
                            onOpenMatchup(liveGame)
                        } label: {
                            Label("Matchup", systemImage: "info.circle")
                                .font(.headline)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(16)
                .background(HayReelTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private func scoreLine(for game: SportsFeedGame) -> String {
        if let away = game.awayScore, let home = game.homeScore {
            let status = game.status.map { " · \($0)" } ?? ""
            return "\(away)–\(home)\(status)"
        }
        if let status = game.status, !status.isEmpty { return status }
        return game.start.formatted(date: .omitted, time: .shortened)
    }
}
