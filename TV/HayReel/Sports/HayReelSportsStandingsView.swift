import SwiftUI

/// Focus-first league standings tables for Apple TV. Reuses ESPN standings
/// mapping from `SportsFeedMapping` / `SportsHubPresentation` — fresh tvOS chrome.
struct HayReelSportsStandingsSection: View {
    @Environment(HayReelSession.self) private var session
    @State private var collapsedGroups: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Standings",
                subtitle: standingsSubtitle
            )

            if let league = session.selectedLeague, league == .soccer {
                soccerCompetitionStrip
            }

            if session.selectedLeague == nil {
                Text("Pick a league above to load the table.")
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
            } else if session.standingsLoading && session.standings == nil {
                ProgressView("Loading standings…")
                    .tint(HayReelTheme.accent)
            } else if let error = session.standingsError, session.standings == nil {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.live)
            } else if let standings = session.standings {
                if session.standingsStale {
                    Label("Saved standings; table may have changed", systemImage: "clock.arrow.circlepath")
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.textSecondary)
                }
                ForEach(standings.groups) { group in
                    standingGroup(group, league: standings.league)
                }
            }
        }
        .focusSection()
    }

    private var standingsSubtitle: String? {
        guard let league = session.selectedLeague else {
            return "League tables appear when a filter is selected."
        }
        if !SportsFeedMapping.supportsStandings(league) {
            return "\(league.rawValue) uses rankings, not this table."
        }
        if let standings = session.standings {
            let teams = standings.groups.reduce(0) { $0 + $1.teams.count }
            return "\(standings.groups.count) groups · \(teams) teams"
        }
        return nil
    }

    private var soccerCompetitionStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 14) {
                ForEach(SportsSoccerRegistry.verified, id: \.key) { competition in
                    Button {
                        session.setSelectedSoccerKey(competition.key)
                    } label: {
                        Text(competition.name)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.card)
                    .tint(session.selectedSoccerKey == competition.key
                          ? HayReelTheme.accent
                          : HayReelTheme.textSecondary)
                }
            }
            .padding(.vertical, 4)
        }
        .focusSection()
    }

    private func standingGroup(_ group: SportsStandingGroup, league: SportsLeague) -> some View {
        let collapsed = collapsedGroups.contains(group.id)
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                if collapsed {
                    collapsedGroups.remove(group.id)
                } else {
                    collapsedGroups.insert(group.id)
                }
            } label: {
                HStack {
                    Text(group.name)
                        .font(.headline)
                        .foregroundStyle(HayReelTheme.textPrimary)
                    Spacer()
                    Text(collapsed ? "Show" : "Hide")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.accent)
                    Text("\(group.teams.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(HayReelTheme.textSecondary)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(HayReelTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.card)

            if !collapsed {
                VStack(spacing: 8) {
                    ForEach(Array(group.teams.enumerated()), id: \.element.id) { index, team in
                        standingRow(team, rank: index + 1, league: league)
                    }
                }
            }
        }
    }

    private func standingRow(_ team: SportsStandingTeam, rank: Int, league: SportsLeague) -> some View {
        let favorited = session.isFavoriteTeam(team.name, league: league)
        return Button {
            session.toggleFavoriteTeam(team.name, league: league)
        } label: {
            HStack(spacing: 16) {
                Text("\(rank)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(HayReelTheme.accent)
                    .frame(width: 36, alignment: .trailing)
                if let seed = team.seed {
                    Text("#\(seed)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HayReelTheme.highlight)
                        .frame(width: 36)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(team.name)
                        .font(.headline)
                        .foregroundStyle(HayReelTheme.textPrimary)
                        .lineLimit(1)
                    let secondary = SportsHubPresentation.secondaryStandingText(for: team, league: league)
                    if !secondary.isEmpty {
                        Text(secondary)
                            .font(.caption)
                            .foregroundStyle(HayReelTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 12)
                Text(SportsHubPresentation.recordText(for: team, league: league))
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Image(systemName: favorited ? "star.fill" : "star")
                    .foregroundStyle(favorited ? HayReelTheme.highlight : HayReelTheme.textSecondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.card)
        .contextMenu {
            Button {
                session.toggleFavoriteTeam(team.name, league: league)
            } label: {
                Label(
                    favorited ? "Remove from My Teams" : "Follow Team",
                    systemImage: favorited ? "star.slash" : "star"
                )
            }
        }
    }
}
