import SwiftUI

struct HayReelSettingsView: View {
    @Environment(HayReelSession.self) private var session

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HayReelSectionHeader(
                    title: "Settings",
                    subtitle: "HayReel on Apple TV. Library detail, providers, and Top Shelf follow in later rounds."
                )

                infoCard(
                    title: "Catalog",
                    detail: session.usingPreviewCatalog
                        ? "Using the built-in preview Live TV catalog (\(session.channels.count) channels)."
                        : "\(session.channels.count) channels loaded."
                )

                infoCard(
                    title: "Sports",
                    detail: "\(session.sportsEvents.count) guide matchups · \(session.feedGames.count) feed games · \(session.favoriteTeams.count) teams · \(session.favoriteLeagues.count) leagues"
                )

                infoCard(
                    title: "Live TV",
                    detail: "\(session.channels.count) channels · \(session.favoriteChannelIDs.count) favorites · \(session.recentChannelIDs.count) recent"
                )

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

                Text("Preview channels stream Apple’s public HLS sample so Live TV and Sports tunes exercise the engine before IPTV is connected.")
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            .padding(60)
        }
        .background(HayReelBackdrop())
        .navigationTitle("Settings")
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
