import SwiftUI

/// Focus-first Sports game summary for Apple TV: tennis sets, team stats,
/// filtered box score, and news — over shared `SportsFeedDetail` / `SportsHubPresentation`.
struct HayReelSportsGameDetailsView: View {
    let game: SportsFeedGame
    let detail: SportsFeedDetail?
    let loading: Bool
    let stale: Bool
    let error: String?
    let onRetry: () -> Void

    @State private var boxFilter: SportsHubPresentation.BoxScoreTeam = .all

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            metaSection
            if !game.sets.isEmpty {
                setsSection
            }
            statusSection
            if let detail {
                if !detail.statistics.isEmpty {
                    statisticsSection(detail.statistics)
                }
                if !detail.players.isEmpty {
                    boxScoreSection(detail.players)
                }
                if !detail.news.isEmpty {
                    newsSection(detail.news)
                }
                if detail.statistics.isEmpty && detail.players.isEmpty && detail.news.isEmpty {
                    Text("No statistics or news reported for this game.")
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                }
            }
        }
        .focusSection()
    }

    private var metaSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HayReelSectionHeader(
                title: "Game Details",
                subtitle: "Scoreboard data from \(game.source)"
            )
            if let competition = game.competition, !competition.isEmpty {
                Text(competition)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(HayReelTheme.textPrimary)
            }
            if let round = game.round, !round.isEmpty {
                Text(round)
                    .font(.body)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            if let venue = game.venue, !venue.isEmpty {
                Label(venue, systemImage: "mappin")
                    .font(.body)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            if let broadcast = game.broadcast, !broadcast.isEmpty {
                Text("Listed broadcaster: \(broadcast)")
                    .font(.body)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
        }
    }

    private var setsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Set Scores")
                .font(.headline)
                .foregroundStyle(HayReelTheme.accent)
            ForEach(game.sets, id: \.number) { set in
                HStack {
                    Text(set.away ?? "—")
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Set \(set.number)")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(HayReelTheme.textSecondary)
                    Text(set.home ?? "—")
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            Text("Serve, return, ranking, and head-to-head statistics are unavailable from the enabled sources.")
                .font(.callout)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        if loading {
            ProgressView("Loading game details")
                .tint(HayReelTheme.accent)
                .padding(.vertical, 8)
        }
        if stale {
            Text("Showing saved game details")
                .font(.callout)
                .foregroundStyle(HayReelTheme.textSecondary)
        }
        if let error {
            VStack(alignment: .leading, spacing: 16) {
                Text(error)
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
                Button(action: onRetry) {
                    Label("Retry", systemImage: "arrow.clockwise")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                        .padding(.horizontal, 24)
                }
                .buttonStyle(.card)
            }
        }
    }

    private func statisticsSection(_ statistics: [SportsFeedDetail.Statistic]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Team Statistics")
                .font(.headline)
                .foregroundStyle(HayReelTheme.accent)
            ForEach(statistics, id: \.name) { stat in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(stat.away)
                            .font(.title3.monospacedDigit().weight(.bold))
                            .foregroundStyle(HayReelTheme.textPrimary)
                        Spacer()
                        Text(stat.name)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(HayReelTheme.textSecondary)
                        Spacer()
                        Text(stat.home)
                            .font(.title3.monospacedDigit().weight(.bold))
                            .foregroundStyle(HayReelTheme.textPrimary)
                    }
                    if let shares = SportsHubPresentation.comparisonShares(away: stat.away, home: stat.home) {
                        GeometryReader { geo in
                            HStack(spacing: 4) {
                                Capsule()
                                    .fill(HayReelTheme.accent)
                                    .frame(width: max(8, geo.size.width * shares.away))
                                Capsule()
                                    .fill(HayReelTheme.highlight.opacity(0.85))
                                    .frame(width: max(8, geo.size.width * shares.home))
                            }
                        }
                        .frame(height: 10)
                    }
                }
                .padding(20)
                .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private func boxScoreSection(_ players: [SportsFeedDetail.Player]) -> some View {
        let filtered = SportsHubPresentation.filteredPlayers(
            players,
            filter: boxFilter,
            away: game.away,
            home: game.home
        )
        let columns = SportsHubPresentation.boxScoreColumnLabels(from: filtered)
        return VStack(alignment: .leading, spacing: 14) {
            Text("Player Box Score")
                .font(.headline)
                .foregroundStyle(HayReelTheme.accent)
            HStack(spacing: 16) {
                ForEach(SportsHubPresentation.BoxScoreTeam.allCases) { filter in
                    Button {
                        boxFilter = filter
                    } label: {
                        Text(filter.rawValue)
                            .font(.headline)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.card)
                    .tint(boxFilter == filter ? HayReelTheme.accent : HayReelTheme.textSecondary)
                }
            }
            .focusSection()
            if filtered.isEmpty {
                Text("No players for this filter.")
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
            } else if columns.isEmpty {
                ForEach(Array(filtered.enumerated()), id: \.offset) { _, player in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(player.name) · \(player.team)")
                            .font(.headline)
                            .foregroundStyle(HayReelTheme.textPrimary)
                        Text(player.line)
                            .font(.body)
                            .foregroundStyle(HayReelTheme.textSecondary)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(player.name). \(player.line)")
                }
            } else {
                boxScoreTable(players: filtered, columns: columns)
            }
        }
    }

    private func boxScoreTable(
        players: [SportsFeedDetail.Player],
        columns: [String]
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Player")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(columns, id: \.self) { label in
                    Text(label)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .frame(width: 56, alignment: .trailing)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, 20)

            ForEach(Array(players.enumerated()), id: \.offset) { _, player in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(player.name)
                            .font(.headline)
                            .foregroundStyle(HayReelTheme.textPrimary)
                            .lineLimit(1)
                        if !player.team.isEmpty {
                            Text(player.team)
                                .font(.caption)
                                .foregroundStyle(HayReelTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(columns, id: \.self) { label in
                        Text(SportsHubPresentation.boxScoreValue(for: player, label: label))
                            .font(.body.monospacedDigit().weight(.semibold))
                            .foregroundStyle(HayReelTheme.textPrimary)
                            .frame(width: 56, alignment: .trailing)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .padding(20)
                .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(player.name). \(player.line)")
            }
        }
    }

    private func newsSection(_ articles: [SportsFeedDetail.Article]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("News")
                .font(.headline)
                .foregroundStyle(HayReelTheme.accent)
            ForEach(Array(articles.enumerated()), id: \.offset) { _, article in
                newsCard(article)
            }
        }
    }

    private func newsCard(_ article: SportsFeedDetail.Article) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(article.title)
                .font(.headline)
                .foregroundStyle(HayReelTheme.textPrimary)
                .lineLimit(3)
            if let meta = SportsHubPresentation.newsMetaLine(for: article) {
                Text(meta)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HayReelTheme.accent)
            }
            if let summary = article.summary, !summary.isEmpty {
                Text(summary)
                    .font(.body)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(4)
            }
            if article.url != nil {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.caption.weight(.bold))
                    Text("Article link ready — open on iPhone or Mac")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(HayReelTheme.highlight)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            if article.url != nil {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(HayReelTheme.accent.opacity(0.45), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SportsHubPresentation.newsAccessibilityLabel(for: article))
        .accessibilityHint(article.url == nil ? "" : "Link available on a companion device")
        .accessibilityIdentifier("hayreel.sports.newsCard")
    }
}
