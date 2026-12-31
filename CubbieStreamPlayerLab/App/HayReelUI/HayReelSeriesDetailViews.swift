import SwiftUI

// HayReel series episode chrome: season picker, episode rail, section shell.
// Product behavior: pick a season, browse episode stills, select vs play, show
// Now Viewing / Up Next tags, resume progress, watched state. Original layout.

typealias SeriesSectionHeader = HayReelDetailSectionHeader

enum HayReelSeriesEpisodeMetrics {
    static let cardWidth: CGFloat = 196
    static let stillHeight: CGFloat = (cardWidth * 9 / 16).rounded()
    static let spacing: CGFloat = 12
    static let stillRadius: CGFloat = 12
}

/// Season picker: soft pills with an underline on the selection.
struct HayReelSeriesSeasonChips: View {
    let seasons: [MediaItem]
    let selectedID: String?
    let onSelect: (MediaItem) -> Void
    var horizontalPadding: CGFloat = HayReelMetrics.safePadding

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(seasons) { season in
                        chip(season).id(season.id)
                    }
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, 2)
            }
            .onAppear { scroll(to: selectedID, proxy, animated: false) }
            .onChange(of: selectedID) { _, id in
                scroll(to: id, proxy, animated: !reduceMotion)
            }
        }
    }

    private func scroll(to id: String?, _ proxy: ScrollViewProxy, animated: Bool) {
        guard let id else { return }
        if animated {
            withAnimation(.easeOut(duration: HayReelMetrics.fastDuration)) {
                proxy.scrollTo(id, anchor: .center)
            }
        } else {
            proxy.scrollTo(id, anchor: .center)
        }
    }

    private func chip(_ season: MediaItem) -> some View {
        let selected = season.id == selectedID
        return Button { onSelect(season) } label: {
            VStack(spacing: 7) {
                Text(SeriesSeasonPresentation.label(for: season))
                    .font(.subheadline.weight(selected ? .semibold : .medium))
                    .foregroundStyle(selected ? HayReelColor.onSurface : HayReelColor.secondaryText)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                Capsule()
                    .fill(selected ? HayReelColor.onSurface : Color.clear)
                    .frame(height: 2)
                    .padding(.horizontal, 6)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Episode still + caption. Still/caption select; play control starts playback.
struct HayReelSeriesEpisodeCard: View {
    let episode: MediaItem
    let loader: HayReelArtworkLoader
    var seriesFallback: [URL] = []
    var titleLineLimit: Int = 1
    var announcesUpNext = true
    let isCurrent: Bool
    let tag: String?
    let isBusy: Bool
    let onSelect: () -> Void
    let onPlay: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                Button(action: onSelect) { still }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        SeriesEpisodeCaption.accessibilityLabel(
                            for: episode,
                            isUpNext: isCurrent && announcesUpNext
                        )
                    )
                    .accessibilityHint("Selects this episode")
                    .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)

                Button(action: onPlay) {
                    HStack(spacing: 5) {
                        Image(systemName: isBusy ? "hourglass" : "play.fill")
                            .font(.caption.weight(.bold))
                        Text(isBusy ? "…" : "Play")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(HayReelColor.background)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(HayReelColor.onSurface.opacity(0.95)))
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .padding(8)
                .accessibilityLabel(playLabel)
            }

            Button(action: onSelect) { caption }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
        }
        .frame(width: HayReelSeriesEpisodeMetrics.cardWidth, alignment: .leading)
        .overlay(alignment: .leading) {
            if isCurrent {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(HayReelColor.onSurface)
                    .frame(width: 3)
                    .padding(.vertical, 4)
            }
        }
    }

    private var playLabel: String {
        if let season = episode.seasonNumber, let number = episode.episodeNumber {
            return "Play Season \(season), Episode \(number)"
        }
        return "Play \(episode.title)"
    }

    private var still: some View {
        ZStack(alignment: .bottom) {
            HayReelItemArtwork(
                item: episode,
                loader: loader,
                style: .still,
                targetPixelWidth: 640,
                seriesFallback: seriesFallback
            )
            .frame(width: HayReelSeriesEpisodeMetrics.cardWidth, height: HayReelSeriesEpisodeMetrics.stillHeight)
            .clipped()

            if episode.isPlayed {
                Color.black.opacity(0.28)
                    .overlay(alignment: .topTrailing) {
                        HayReelWatchedCheck(size: 20).padding(7)
                    }
            }

            if let fraction = SeriesEpisodeCaption.progress(for: episode) {
                HayReelProgressBar(value: fraction)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
            }
        }
        .frame(width: HayReelSeriesEpisodeMetrics.cardWidth, height: HayReelSeriesEpisodeMetrics.stillHeight)
        .clipShape(RoundedRectangle(cornerRadius: HayReelSeriesEpisodeMetrics.stillRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: HayReelSeriesEpisodeMetrics.stillRadius, style: .continuous)
                .stroke(isCurrent ? Color.white.opacity(0.45) : Color.white.opacity(0.08), lineWidth: 1)
        )
        .contentShape(Rectangle())
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let tag {
                Text(tag)
                    .font(.caption2.weight(.bold))
                    .tracking(0.4)
                    .foregroundStyle(HayReelColor.background)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(HayReelColor.onSurface)
                    )
            }
            Text(SeriesEpisodeCaption.railTitle(for: episode))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(HayReelColor.onSurface)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : titleLineLimit)
                .multilineTextAlignment(.leading)
            if let metadata = SeriesEpisodeCaption.railMetadata(for: episode) {
                Text(metadata)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(HayReelColor.secondaryText)
                    .lineLimit(1)
            }
            if let overview = episode.overview, !overview.isEmpty {
                let text = Text(overview)
                    .font(.caption2)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .lineSpacing(1)
                    .multilineTextAlignment(.leading)
                if dynamicTypeSize.isAccessibilitySize {
                    text
                } else {
                    text.lineLimit(2, reservesSpace: true)
                }
            }
        }
        .frame(width: HayReelSeriesEpisodeMetrics.cardWidth, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct HayReelSeriesEpisodeRailSkeleton: View {
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: HayReelSeriesEpisodeMetrics.spacing) {
                ForEach(0..<3, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: HayReelSeriesEpisodeMetrics.stillRadius, style: .continuous)
                            .fill(HayReelColor.skeleton)
                            .frame(
                                width: HayReelSeriesEpisodeMetrics.cardWidth,
                                height: HayReelSeriesEpisodeMetrics.stillHeight
                            )
                        RoundedRectangle(cornerRadius: 4).fill(HayReelColor.skeleton)
                            .frame(width: 130, height: 12)
                        RoundedRectangle(cornerRadius: 4).fill(HayReelColor.skeleton)
                            .frame(width: 80, height: 10)
                        Color.clear.frame(height: 36)
                    }
                    .frame(width: HayReelSeriesEpisodeMetrics.cardWidth, alignment: .leading)
                }
            }
        }
        .contentMargins(.horizontal, HayReelMetrics.safePadding, for: .scrollContent)
        .scrollDisabled(true)
        .accessibilityElement()
        .accessibilityLabel("Loading episodes")
    }
}

/// Season chips + header + episode rail with loading / error / empty states.
struct HayReelSeriesEpisodesSection: View {
    let seasons: [MediaItem]
    let selectedSeasonID: String?
    let episodes: [MediaItem]
    let currentEpisodeID: String?
    let currentIsViewerPick: Bool
    let isLoading: Bool
    let isLoadingSeasons: Bool
    let isPreparingPlayback: Bool
    let loader: HayReelArtworkLoader
    var seriesFallback: [URL] = []
    var episodeLoader: ((MediaItem) -> HayReelArtworkLoader)? = nil
    var episodeTitleLineLimit: Int = 1
    var currentIsVerifiedNextUp = true
    var errorMessage: String? = nil
    var onRetry: (() -> Void)? = nil
    let onSelectSeason: (MediaItem) -> Void
    let onSelectEpisode: (MediaItem) -> Void
    let onPlay: (MediaItem) -> Void

    @State private var visibleEpisodeID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selectedSeason: MediaItem? { seasons.first { $0.id == selectedSeasonID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if seasons.isEmpty {
                if isLoadingSeasons {
                    HStack(spacing: 8) {
                        ForEach(0..<3, id: \.self) { _ in
                            Capsule().fill(HayReelColor.skeleton).frame(width: 88, height: 28)
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, HayReelMetrics.safePadding)
                    .accessibilityLabel("Loading seasons")
                }
            } else if seasons.count > 1 {
                HayReelSeriesSeasonChips(
                    seasons: seasons,
                    selectedID: selectedSeasonID,
                    onSelect: onSelectSeason
                )
            }

            HayReelDetailSectionHeader(
                title: SeriesSeasonPresentation.episodesTitle(for: selectedSeason),
                trailingText: SeriesSeasonPresentation.countText(episodes.isEmpty ? nil : episodes.count)
            )
            .padding(.horizontal, HayReelMetrics.safePadding)

            if let errorMessage, episodes.isEmpty {
                HStack(spacing: 12) {
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(HayReelColor.secondaryText)
                    if let onRetry {
                        Button("Retry", action: onRetry)
                            .font(.subheadline.weight(.semibold))
                    }
                }
                .padding(.horizontal, HayReelMetrics.safePadding)
            } else if isLoading && episodes.isEmpty {
                HayReelSeriesEpisodeRailSkeleton()
            } else if episodes.isEmpty {
                Text("No episodes available")
                    .font(.subheadline)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .padding(.horizontal, HayReelMetrics.safePadding)
            } else {
                rail
            }
        }
    }

    private var rail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: HayReelSeriesEpisodeMetrics.spacing) {
                ForEach(episodes) { episode in
                    let isCurrent = episode.id == currentEpisodeID
                    HayReelSeriesEpisodeCard(
                        episode: episode,
                        loader: episodeLoader?(episode) ?? loader,
                        seriesFallback: seriesFallback,
                        titleLineLimit: episodeTitleLineLimit,
                        announcesUpNext: currentIsVerifiedNextUp
                            || SeriesEpisodeCaption.progress(for: episode) != nil,
                        isCurrent: isCurrent,
                        tag: isCurrent
                            && (currentIsViewerPick
                                || currentIsVerifiedNextUp
                                || SeriesEpisodeCaption.progress(for: episode) != nil)
                            ? SeriesEpisodeCaption.tag(
                                for: episode,
                                primaryEpisodeID: currentEpisodeID,
                                pickedByViewer: currentIsViewerPick
                            ) : nil,
                        isBusy: isPreparingPlayback,
                        onSelect: { onSelectEpisode(episode) },
                        onPlay: { onPlay(episode) }
                    )
                    .id(episode.id)
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 4)
        }
        .contentMargins(.horizontal, HayReelMetrics.safePadding, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $visibleEpisodeID, anchor: .leading)
        .opacity(isLoading ? 0.55 : 1)
        .animation(.easeInOut(duration: 0.16), value: isLoading)
        .onAppear { visibleEpisodeID = currentEpisodeID ?? episodes.first?.id }
        .onChange(of: episodes.map(\.id)) { _, ids in
            guard !ids.isEmpty, !ids.contains(visibleEpisodeID ?? "") else { return }
            visibleEpisodeID = ids.contains(currentEpisodeID ?? "") ? currentEpisodeID : ids.first
        }
        .onChange(of: currentEpisodeID) { _, id in
            guard let id, episodes.contains(where: { $0.id == id }), visibleEpisodeID != id else { return }
            if reduceMotion {
                visibleEpisodeID = id
            } else {
                withAnimation(.snappy(duration: 0.28, extraBounce: 0)) { visibleEpisodeID = id }
            }
        }
    }
}

typealias SeriesSeasonChips = HayReelSeriesSeasonChips
typealias SeriesEpisodeMetrics = HayReelSeriesEpisodeMetrics
typealias SeriesEpisodeCard = HayReelSeriesEpisodeCard
typealias SeriesEpisodeRailSkeleton = HayReelSeriesEpisodeRailSkeleton
typealias SeriesEpisodesSection = HayReelSeriesEpisodesSection
