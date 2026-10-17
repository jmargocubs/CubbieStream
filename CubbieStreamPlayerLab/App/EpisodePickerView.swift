import SwiftUI

/// Dark, in-player episode browser. Presented only for series playback (an
/// episode item, never live IPTV or movies) so a viewer can switch episodes
/// without leaving the player. Selecting an episode hands the item back to the
/// caller, which reuses the same `playbackSource` → `playback.start` path as
/// "next episode" so the Aether lifecycle is never duplicated.
struct EpisodePickerSheet: View {
    let seriesID: String
    let seriesName: String?
    let currentEpisodeID: String?
    let currentSeasonNumber: Int?
    let service: LibraryService
    let isPreparing: Bool
    let onSelect: (MediaItem) -> Void
    let onClose: () -> Void

    @State private var seasons: [MediaItem] = []
    @State private var episodes: [MediaItem] = []
    @State private var selectedSeasonID: String?
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if seasons.count > 1 { seasonSelector }
                    content
                }
                .padding(20)
            }
            .background(AppPalette.background.ignoresSafeArea())
            .navigationTitle(seriesName ?? "Episodes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", action: onClose)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppPalette.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
        .task { await loadSeasons() }
    }

    private var seasonSelector: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(seasons) { season in
                    let isSelected = season.id == selectedSeasonID
                    Button {
                        selectedSeasonID = season.id
                        Task { await loadEpisodes(seasonID: season.id) }
                    } label: {
                        Text(season.subtitle)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.black : .white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(isSelected ? AppPalette.accent : Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading {
            HStack {
                Spacer()
                ProgressView().tint(.white).padding(.vertical, 40)
                Spacer()
            }
        } else if let errorMessage {
            Text(errorMessage)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.8))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 40)
        } else if episodes.isEmpty {
            Text("No episodes found.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 40)
        } else {
            LazyVStack(spacing: 12) {
                ForEach(episodes) { episode in
                    episodeRow(episode)
                }
            }
        }
    }

    private func episodeRow(_ episode: MediaItem) -> some View {
        let isCurrent = EpisodePlaybackLogic.isCurrent(episode: episode, currentEpisodeID: currentEpisodeID)
        return Button {
            onSelect(episode)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                ArtworkView(item: episode, service: service, wide: true, targetPixelWidth: 360)
                    .frame(width: 120, height: 68)
                    .clipped()
                    .overlay {
                        if isCurrent {
                            ZStack {
                                Color.black.opacity(0.4)
                                Image(systemName: "waveform")
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(AppPalette.accent)
                            }
                        }
                    }

                VStack(alignment: .leading, spacing: 4) {
                    Text(EpisodePlaybackLogic.episodeLabel(for: episode))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let overview = episode.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 8)

                if isPreparing && isCurrent {
                    ProgressView().controlSize(.small).tint(.white)
                } else if isCurrent {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(AppPalette.accent)
                }
            }
            .padding(10)
            .background(isCurrent ? AppPalette.surface : Color.white.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isCurrent ? AppPalette.accent.opacity(0.6) : Color.white.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .disabled(isPreparing)
    }

    @MainActor
    private func loadSeasons() async {
        isLoading = true
        errorMessage = nil
        do {
            let loaded = try await service.seasons(seriesID: seriesID)
            seasons = loaded
            let preferred = EpisodePlaybackLogic.defaultSeasonID(seasons: loaded, currentSeasonNumber: currentSeasonNumber)
            selectedSeasonID = preferred
            if let preferred { await loadEpisodes(seasonID: preferred) }
            else { isLoading = false }
        } catch {
            errorMessage = "Couldn’t load episodes."
            isLoading = false
        }
    }

    @MainActor
    private func loadEpisodes(seasonID: String) async {
        isLoading = true
        errorMessage = nil
        do {
            episodes = EpisodePlaybackLogic.sortedEpisodes(try await service.episodes(seriesID: seriesID, seasonID: seasonID))
        } catch {
            episodes = []
            errorMessage = "Couldn’t load episodes."
        }
        isLoading = false
    }
}
