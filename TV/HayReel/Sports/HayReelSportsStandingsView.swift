import SwiftUI

/// Focus-first league standings tables for Apple TV. Reuses ESPN standings
/// mapping from `SportsFeedMapping` / `SportsHubPresentation` — fresh tvOS chrome.
struct HayReelSportsStandingsSection: View {
    private static func teamKey(_ name: String, league: SportsLeague) -> String { "\(league.rawValue)|\(name)" }
    @Environment(HayReelSession.self) private var session
    /// Groups the user has collapsed. Empty until standings arrive, then seeded
    /// so favorite groups (or the first two) start expanded.
    @State private var collapsedGroups: Set<String> = []
    @State private var seededStandingsID: String?
    /// When true, the table skims to favorited clubs only.
    @State private var standingsFavoritesOnly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                HayReelSectionHeader(
                    title: "Standings",
                    subtitle: standingsSubtitle
                )
                if let badge = standingsFavoriteBadge {
                    Text(badge)
                        .font(.caption.weight(.bold))
                        .tracking(0.4)
                        .foregroundStyle(HayReelTheme.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(HayReelTheme.surfaceElevated, in: Capsule())
                }
            }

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
                standingsFilterStrip(for: standings)
                let groups = SportsHubPresentation.filteredStandingGroups(
                    standings,
                    favoriteTeamKeys: session.favoriteTeams,
                    teamKey: Self.teamKey,
                    favoritesOnly: standingsFavoritesOnly
                )
                if groups.isEmpty, standingsFavoritesOnly {
                    Text("None of your teams appear in this table yet. Star a club from the full standings.")
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                } else {
                    ForEach(groups) { group in
                        standingGroup(group, league: standings.league, fullStandings: standings)
                    }
                }
            }
        }
        .focusSection()
        .onChange(of: session.standings?.league) { _, _ in
            standingsFavoritesOnly = false
            seedCollapsedGroupsIfNeeded(force: true)
        }
        .onChange(of: session.standings?.groups.map(\.id) ?? []) { _, _ in
            seedCollapsedGroupsIfNeeded(force: false)
        }
        .onChange(of: session.favoriteTeams) { _, teams in
            if teams.isEmpty {
                standingsFavoritesOnly = false
            }
            seedCollapsedGroupsIfNeeded(force: true)
        }
        .onAppear {
            seedCollapsedGroupsIfNeeded(force: false)
        }
    }

    private var standingsFavoriteMatchCount: Int {
        guard let standings = session.standings else { return 0 }
        return SportsHubPresentation.standingFavoriteTeamCount(
            in: standings,
            favoriteTeamKeys: session.favoriteTeams,
            teamKey: Self.teamKey
        )
    }

    private var standingsFavoriteBadge: String? {
        SportsHubPresentation.standingFavoriteBadgeTitle(matchCount: standingsFavoriteMatchCount)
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
            if standingsFavoritesOnly {
                let shown = SportsHubPresentation.filteredStandingGroups(
                    standings,
                    favoriteTeamKeys: session.favoriteTeams,
                    teamKey: Self.teamKey,
                    favoritesOnly: true
                ).reduce(0) { $0 + $1.teams.count }
                if shown == 0 {
                    return "\(standings.groups.count) groups · none of your teams"
                }
                return "\(shown) of your teams"
            }
            if standingsFavoriteMatchCount > 0 {
                return "\(standings.groups.count) groups · \(teams) teams · \(standingsFavoriteMatchCount) yours"
            }
            return "\(standings.groups.count) groups · \(teams) teams"
        }
        return nil
    }

    @ViewBuilder
    private func standingsFilterStrip(for standings: SportsStandings) -> some View {
        let hasFavorites = !session.favoriteTeams.isEmpty
        if hasFavorites {
            HStack(spacing: 16) {
                standingsFilterChip(title: "All", selected: !standingsFavoritesOnly) {
                    standingsFavoritesOnly = false
                }
                standingsFilterChip(title: "My teams", selected: standingsFavoritesOnly) {
                    standingsFavoritesOnly = true
                }
                Spacer(minLength: 0)
            }
            .focusSection()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("hayreel.sports.standings.filter")
        }
    }

    private func standingsFilterChip(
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

    private func standingGroup(
        _ group: SportsStandingGroup,
        league: SportsLeague,
        fullStandings: SportsStandings
    ) -> some View {
        // Prefer ranks from the full table so My Teams skim keeps true position.
        let fullGroup = fullStandings.groups.first(where: { $0.id == group.id }) ?? group
        let rankByID: [String: Int] = Dictionary(
            uniqueKeysWithValues: fullGroup.teams.enumerated().map { ($0.element.id, $0.offset + 1) }
        )
        let collapsed = !standingsFavoritesOnly && collapsedGroups.contains(group.id)
        let preview = SportsHubPresentation.collapsedStandingPreview(
            group: fullGroup,
            league: league,
            favoriteTeamKeys: session.favoriteTeams,
            teamKey: Self.teamKey
        )
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                guard !standingsFavoritesOnly else { return }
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
                    if !standingsFavoritesOnly {
                        Text(collapsed ? "Show all" : "Hide")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HayReelTheme.accent)
                    }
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

            if collapsed {
                VStack(spacing: 8) {
                    ForEach(preview, id: \.team.id) { row in
                        standingRow(row.team, rank: row.rank, league: league)
                    }
                    if fullGroup.teams.count > preview.count {
                        Text("+\(fullGroup.teams.count - preview.count) more — Show all to expand")
                            .font(.caption)
                            .foregroundStyle(HayReelTheme.textSecondary)
                            .padding(.horizontal, 8)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(group.teams) { team in
                        standingRow(
                            team,
                            rank: rankByID[team.id] ?? 1,
                            league: league
                        )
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

    private func seedCollapsedGroupsIfNeeded(force: Bool) {
        guard let standings = session.standings else {
            collapsedGroups = []
            seededStandingsID = nil
            return
        }
        let seedID = "\(standings.league.rawValue)|\(standings.groups.map(\.id).joined(separator: ","))"
        guard force || seededStandingsID != seedID else { return }
        let expanded = SportsHubPresentation.initiallyExpandedStandingGroupIDs(
            in: standings,
            favoriteTeamKeys: session.favoriteTeams,
            teamKey: Self.teamKey
        )
        collapsedGroups = Set(standings.groups.map(\.id)).subtracting(expanded)
        seededStandingsID = seedID
    }
}
