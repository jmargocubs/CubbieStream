import SwiftUI

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Donor: jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca
//   iosApp/iosApp/Screens/Detail/Phone/PhoneSeasonChips.swift   (chip row, filled/outlined capsules, scroll
//                                                               the selection to centre)
//   iosApp/iosApp/Screens/Detail/Phone/PhoneEpisodeRail.swift   (240pt 16:9 still cards; tapping a card
//                                                               selects it as the page's episode, a separate
//                                                               play button plays it; NOW VIEWING tag; white
//                                                               outline; progress rail; watched dimming +
//                                                               badge; "S01E02 · Title", metadata, 3-line
//                                                               description; scroll position follows the
//                                                               current episode)
//   iosApp/iosApp/Screens/Detail/Phone/PhoneEpisodeCarousel.swift / PhoneEpisodeRailSkeleton.swift
//   iosApp/iosApp/Screens/Detail/SeriesDetailContent.swift      (episodesSection: chips → header → rail,
//                                                               season skeleton, retry, empty text)
// Modified for Kyro X (2026-11-23): `EpisodeListItem`/`Season` → `MediaItem`; artwork through
// `SiloItemArtwork` with the series' wide art as the still fallback; context menus (watched/favourite/
// watch party), spoiler blur and machine-translation markers are not ported. Playback still goes through
// the owning detail screen's PlaybackCoordinator path. See docs/silo-agpl-compliance.md.

/// Kept for call sites that predate the Silo port.
typealias SeriesSectionHeader = SiloDetailSectionHeader

/// Horizontal season chips. Selected = filled white capsule with dark text; the rest outlined.
struct SeriesSeasonChips: View {
    let seasons: [MediaItem]
    let selectedID: String?
    let onSelect: (MediaItem) -> Void
    var horizontalPadding: CGFloat = SiloMetrics.safePadding

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(seasons) { season in chip(season).id(season.id) }
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, 4)
            }
            .onAppear { scroll(to: selectedID, proxy, animated: false) }
            .onChange(of: selectedID) { _, id in scroll(to: id, proxy, animated: !reduceMotion) }
        }
    }

    private func scroll(to id: String?, _ proxy: ScrollViewProxy, animated: Bool) {
        guard let id else { return }
        if animated { withAnimation(.easeOut(duration: SiloMetrics.fastDuration)) { proxy.scrollTo(id, anchor: .center) } }
        else { proxy.scrollTo(id, anchor: .center) }
    }

    private func chip(_ season: MediaItem) -> some View {
        let selected = season.id == selectedID
        return Button { onSelect(season) } label: {
            Text(SeriesSeasonPresentation.label(for: season))
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.black : SiloColor.onSurface)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(minHeight: 44)
                .background {
                    Capsule().fill(selected ? Color.white : Color.clear)
                        .overlay(Capsule().stroke(selected ? Color.clear : Color.white.opacity(0.25), lineWidth: 1))
                        .padding(.vertical, 4)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

enum SeriesEpisodeMetrics {
    static let cardWidth: CGFloat = 240
    static let stillHeight: CGFloat = (cardWidth * 9 / 16).rounded()
    static let spacing: CGFloat = 14
    static let stillRadius: CGFloat = 8
}

/// One episode in the rail. Tapping the still or caption makes it the page's episode; the round
/// button plays it.
struct SeriesEpisodeCard: View {
    let episode: MediaItem
    let loader: SiloArtworkLoader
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
            ZStack {
                Button(action: onSelect) { still }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(SeriesEpisodeCaption.accessibilityLabel(for: episode, isUpNext: isCurrent && announcesUpNext))
                    .accessibilityHint("Selects this episode")
                    .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
                Button(action: onPlay) {
                    Image(systemName: isBusy ? "hourglass" : "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Color.white.opacity(0.94)))
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .accessibilityLabel(playLabel)
            }
            Button(action: onSelect) { caption }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
        }
        .frame(width: SeriesEpisodeMetrics.cardWidth, alignment: .leading)
    }

    private var playLabel: String {
        if let season = episode.seasonNumber, let number = episode.episodeNumber {
            return "Play Season \(season), Episode \(number)"
        }
        return "Play \(episode.title)"
    }

    private var still: some View {
        ZStack(alignment: .bottom) {
            SiloItemArtwork(item: episode, loader: loader, style: .still, targetPixelWidth: 720,
                            seriesFallback: seriesFallback)
                .frame(width: SeriesEpisodeMetrics.cardWidth, height: SeriesEpisodeMetrics.stillHeight)
                .clipped()
            if episode.isPlayed {
                Color.black.opacity(0.32)
                    .overlay(alignment: .topTrailing) { SiloWatchedCheck(size: 22).padding(8) }
            }
            if let fraction = SeriesEpisodeCaption.progress(for: episode) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.black.opacity(0.6))
                    Rectangle().fill(Color.white).frame(width: SeriesEpisodeMetrics.cardWidth * fraction)
                }
                .frame(height: 3)
            }
        }
        .frame(width: SeriesEpisodeMetrics.cardWidth, height: SeriesEpisodeMetrics.stillHeight)
        .clipShape(RoundedRectangle(cornerRadius: SeriesEpisodeMetrics.stillRadius))
        .overlay(RoundedRectangle(cornerRadius: SeriesEpisodeMetrics.stillRadius)
            .stroke(isCurrent ? Color.white.opacity(0.7) : .clear, lineWidth: isCurrent ? 2 : 0))
        .animation(.easeOut(duration: 0.18), value: isCurrent)
        .contentShape(Rectangle())
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let tag {
                Text(tag).font(.caption2.weight(.heavy)).tracking(0.8).foregroundStyle(.black)
                    .padding(.horizontal, 5).padding(.vertical, 2).background(Capsule().fill(Color.white))
            }
            Text(SeriesEpisodeCaption.railTitle(for: episode))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isCurrent ? SiloColor.onSurface : SiloColor.onSurface.opacity(0.92))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : titleLineLimit)
                .multilineTextAlignment(.leading)
            if let metadata = SeriesEpisodeCaption.railMetadata(for: episode) {
                Text(metadata).font(.caption.weight(.medium)).foregroundStyle(SiloColor.secondaryText).lineLimit(1)
            }
            if let overview = episode.overview, !overview.isEmpty {
                let text = Text(overview).font(.caption).foregroundStyle(SiloColor.secondaryText)
                    .lineSpacing(2).multilineTextAlignment(.leading)
                if dynamicTypeSize.isAccessibilitySize { text } else { text.lineLimit(3, reservesSpace: true) }
            }
        }
        .frame(width: SeriesEpisodeMetrics.cardWidth, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Placeholder cards with the real card's height, so a season switch does not move the page.
struct SeriesEpisodeRailSkeleton: View {
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: SeriesEpisodeMetrics.spacing) {
                ForEach(0..<3, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: SeriesEpisodeMetrics.stillRadius).fill(SiloColor.skeleton)
                            .frame(width: SeriesEpisodeMetrics.cardWidth, height: SeriesEpisodeMetrics.stillHeight)
                        RoundedRectangle(cornerRadius: 4).fill(SiloColor.skeleton).frame(width: 150, height: 14)
                        RoundedRectangle(cornerRadius: 4).fill(SiloColor.skeleton).frame(width: 90, height: 12)
                        Color.clear.frame(height: 48)
                    }
                    .frame(width: SeriesEpisodeMetrics.cardWidth, alignment: .leading)
                }
            }
        }
        .contentMargins(.horizontal, SiloMetrics.safePadding, for: .scrollContent)
        .scrollDisabled(true)
        .accessibilityElement()
        .accessibilityLabel("Loading episodes")
    }
}

/// The series page's episodes: season chips, "Season N Episodes · count", then the rail with
/// loading, error and empty states. Laid out edge to edge; text keeps the page gutter.
struct SeriesEpisodesSection: View {
    let seasons: [MediaItem]
    let selectedSeasonID: String?
    let episodes: [MediaItem]
    /// The page's current episode (the viewer's pick, else the verified Next Up / premiere).
    let currentEpisodeID: String?
    /// Whether the current episode was picked by the viewer (NOW VIEWING) rather than by policy.
    let currentIsViewerPick: Bool
    let isLoading: Bool
    let isLoadingSeasons: Bool
    let isPreparingPlayback: Bool
    let loader: SiloArtworkLoader
    var seriesFallback: [URL] = []
    var episodeLoader: ((MediaItem) -> SiloArtworkLoader)? = nil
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
        VStack(alignment: .leading, spacing: 14) {
            if seasons.isEmpty {
                if isLoadingSeasons {
                    HStack(spacing: 10) {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 10).fill(SiloColor.skeleton).frame(width: 100, height: 36)
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, SiloMetrics.safePadding)
                    .accessibilityLabel("Loading seasons")
                }
            } else if seasons.count > 1 {
                SeriesSeasonChips(seasons: seasons, selectedID: selectedSeasonID, onSelect: onSelectSeason)
            }
            SiloDetailSectionHeader(title: SeriesSeasonPresentation.episodesTitle(for: selectedSeason),
                                    trailingText: SeriesSeasonPresentation.countText(episodes.isEmpty ? nil : episodes.count))
                .padding(.horizontal, SiloMetrics.safePadding)
            if let errorMessage, episodes.isEmpty {
                HStack(spacing: 12) {
                    Text(errorMessage).font(.subheadline).foregroundStyle(SiloColor.secondaryText)
                    if let onRetry { Button("Retry", action: onRetry).font(.subheadline.weight(.semibold)) }
                }
                .padding(.horizontal, SiloMetrics.safePadding)
            } else if isLoading && episodes.isEmpty {
                SeriesEpisodeRailSkeleton()
            } else if episodes.isEmpty {
                Text("No episodes available").font(.subheadline).foregroundStyle(SiloColor.secondaryText)
                    .padding(.horizontal, SiloMetrics.safePadding)
            } else {
                rail
            }
        }
    }

    private var rail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Lazy, so the visible stills are requested before offscreen ones.
            LazyHStack(alignment: .top, spacing: SeriesEpisodeMetrics.spacing) {
                ForEach(episodes) { episode in
                    let isCurrent = episode.id == currentEpisodeID
                    SeriesEpisodeCard(
                        episode: episode, loader: episodeLoader?(episode) ?? loader, seriesFallback: seriesFallback,
                        titleLineLimit: episodeTitleLineLimit,
                        announcesUpNext: currentIsVerifiedNextUp || SeriesEpisodeCaption.progress(for: episode) != nil,
                        isCurrent: isCurrent,
                        tag: isCurrent && (currentIsViewerPick || currentIsVerifiedNextUp || SeriesEpisodeCaption.progress(for: episode) != nil)
                            ? SeriesEpisodeCaption.tag(for: episode, primaryEpisodeID: currentEpisodeID,
                                                       pickedByViewer: currentIsViewerPick) : nil,
                        isBusy: isPreparingPlayback,
                        onSelect: { onSelectEpisode(episode) },
                        onPlay: { onPlay(episode) })
                    .id(episode.id)
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 4)
        }
        .contentMargins(.horizontal, SiloMetrics.safePadding, for: .scrollContent)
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
            if reduceMotion { visibleEpisodeID = id }
            else { withAnimation(.snappy(duration: 0.28, extraBounce: 0)) { visibleEpisodeID = id } }
        }
    }
}
