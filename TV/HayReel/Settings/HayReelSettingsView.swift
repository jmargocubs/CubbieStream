import SwiftUI

struct HayReelSettingsView: View {
    @Environment(HayReelSession.self) private var session

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HayReelSectionHeader(
                    title: "Settings",
                    subtitle: "HayReel on Apple TV. Provider connections follow in a later round."
                )

                infoCard(
                    title: "Catalog",
                    detail: session.usingPreviewCatalog
                        ? "Using the built-in preview catalog (\(session.channels.count) channels · \(session.movies.count) movies · \(session.series.count) series)."
                        : "\(session.channels.count) channels · \(session.movies.count) movies · \(session.series.count) series."
                )

                infoCard(
                    title: "Sports",
                    detail: sportsDetailText
                )

                infoCard(
                    title: "Live TV",
                    detail: "Mode \(session.liveTVMode.rawValue) · \(session.channels.count) channels · \(session.favoriteChannelIDs.count) favorites · \(session.recentChannelIDs.count) recent · presentation \(String(describing: session.livePresentation)) · tune notice \(session.liveTuneNotice == nil ? "none" : "active") · guide search \(session.guideQuery.isEmpty ? "off" : "on") · live search \(session.liveSearchQuery.isEmpty ? "off" : "on")"
                )

                infoCard(
                    title: "Library",
                    detail: "\(session.movies.count) movies · \(session.series.count) series · \(session.collections.count) collections · \(session.favoriteLibraryIDs.count) favorites · \(session.continueWatching.count) continue watching"
                )

                infoCard(
                    title: "Listen",
                    detail: "\(session.audiobooks.count) audiobooks · \(session.podcastShows.count) shows · \(session.podcastEpisodes.count) episodes · \(session.continueListening.count) continue listening · \(session.favoriteAudiobookIDs.count + session.favoritePodcastShowIDs.count) favorites"
                )

                infoCard(
                    title: "Downloads",
                    detail: "\(session.readyDownloads.count) ready · \(session.activeDownloads.count) active · \(session.downloads.count) total · \(session.downloadStorageLabel) cached"
                )

                infoCard(
                    title: "Requests",
                    detail: "\(session.openMediaRequests.count) in progress · \(session.availableMediaRequests.count) available · \(session.mediaRequests.count) total · \(session.requestDiscoverTitles.count) discover"
                )

                infoCard(
                    title: "Watch Together",
                    detail: session.activeWatchParty.map {
                        "Active \($0.phase.title.lowercased()) · code \($0.code) · \($0.participantCount) people · \(session.watchParties.count) recent"
                    } ?? "\(session.activeWatchParties.count) active · \(session.watchParties.count) recent parties"
                )

                infoCard(
                    title: "Alerts",
                    detail: "\(session.unreadNotifications.count) unread · \(session.notifications.count) total · \(HayReelNotificationCategory.allCases.filter { session.notificationPreferences.isEnabled($0) }.count)/\(HayReelNotificationCategory.allCases.count) categories on"
                )

                topShelfSection

                Button {
                    session.loadPreviewCatalog()
                } label: {
                    Label("Reload Preview Catalog", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
                        .padding(.horizontal, 24)
                }
                .buttonStyle(.card)

                Button {
                    Task { await session.refreshSportsFeed() }
                } label: {
                    Label(session.feedLoading ? "Refreshing Sports…" : "Refresh Sports Feeds",
                          systemImage: "sportscourt")
                        .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
                        .padding(.horizontal, 24)
                }
                .buttonStyle(.card)
                .disabled(session.feedLoading)

                infoCard(
                    title: "Playback",
                    detail: session.player.engineVersion.isEmpty
                        ? "AetherEngine linked (jmargocubs fork @ 420ceccb). First tune creates the engine."
                        : "AetherEngine \(session.player.engineVersion) · last status: \(session.player.statusText)"
                )

                Text("Preview channels and library titles stream Apple’s public HLS sample so Live TV, Sports, and Library playback exercise the engine before providers are connected.")
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            .padding(60)
        }
        .background(HayReelBackdrop())
        .navigationTitle("Settings")
    }

    private var topShelfSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HayReelSectionHeader(
                title: "Top Shelf",
                subtitle: session.topShelfPublished
                    ? "Published to the App Group for the Apple TV Top Shelf extension."
                    : "Snapshot built in-app. App Group publish needs a signed build with group.com.cubbiestream.hayreel."
            )

            infoCard(
                title: "Snapshot",
                detail: "\(session.topShelfSnapshot.sections.count) sections · \(session.topShelfSnapshot.sections.reduce(0) { $0 + $1.items.count }) items · updated \(session.topShelfSnapshot.updatedAt.formatted(date: .abbreviated, time: .shortened))"
            )

            ForEach(session.topShelfSnapshot.sections) { section in
                VStack(alignment: .leading, spacing: 10) {
                    Text(section.title)
                        .font(.headline)
                        .foregroundStyle(HayReelTheme.accent)
                    ForEach(section.items.prefix(4)) { item in
                        HStack(spacing: 12) {
                            if let badge = item.badge {
                                Text(badge)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(HayReelTheme.live)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(HayReelTheme.textPrimary)
                                if let subtitle = item.subtitle {
                                    Text(subtitle)
                                        .font(.caption)
                                        .foregroundStyle(HayReelTheme.textSecondary)
                                }
                            }
                            Spacer()
                        }
                    }
                    if section.items.count > 4 {
                        Text("+\(section.items.count - 4) more")
                            .font(.caption)
                            .foregroundStyle(HayReelTheme.textSecondary)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

            Button {
                session.publishTopShelf()
            } label: {
                Label("Publish Top Shelf Now", systemImage: "rectangle.stack.fill.badge.plus")
                    .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
                    .padding(.horizontal, 24)
            }
            .buttonStyle(.card)
            .focusSection()
        }
    }

    private var sportsDetailText: String {
        let liveNow = SportsHubPresentation.liveNowSummary(from: session.feedGames)
        var parts = [
            liveNow.headline,
            "\(session.sportsEvents.count) guide matchups",
            "\(session.feedGames.count) feed games",
            "\(session.favoriteTeams.count) teams",
            "\(session.favoriteLeagues.count) leagues"
        ]
        if let standings = session.standings {
            let teams = standings.groups.reduce(0) { $0 + $1.teams.count }
            parts.append("\(standings.league.rawValue) table \(teams) teams")
        } else if session.standingsLoading {
            parts.append("standings loading")
        } else if let error = session.standingsError {
            parts.append(error)
        }
        return parts.joined(separator: " · ")
    }

    private func infoCard(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(HayReelTheme.accent)
            Text(detail)
                .font(.body)
                .foregroundStyle(HayReelTheme.textPrimary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
