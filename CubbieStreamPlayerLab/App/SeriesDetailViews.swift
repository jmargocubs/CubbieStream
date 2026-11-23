import SwiftUI

// Provenance: Kyro X views adapting the Series detail screen of the Silo Apple client
// (AGPL-3.0-or-later, jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca):
//   iosApp/iosApp/Screens/Detail/Phone/PhoneSeasonChips.swift   (chip row, filled/outlined capsules)
//   iosApp/iosApp/Screens/Detail/Phone/PhoneEpisodeRail.swift   (16:9 still cards, progress rail,
//                                                               watched badge, tag, play button)
//   iosApp/iosApp/Screens/Detail/Phone/PhoneEpisodeCarousel.swift / PhoneEpisodeRailSkeleton.swift
//   iosApp/iosApp/Screens/Detail/Phone/PhoneSectionHeader.swift (title + trailing count)
// Rewritten against `MediaItem` and `LibraryService` artwork loading; nothing is shared with the
// Silo codebase beyond the layout structure. Playback is untouched: cards call back into the
// existing `MediaDetailView.startPlayback` path. See docs/silo-agpl-compliance.md.

/// Section title with a trailing count that drops under the title when they do not fit together.
struct SeriesSectionHeader: View {
    let title: String
    var trailingText: String?

    var body: some View {
        if let trailingText, !trailingText.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    titleText
                    Spacer(minLength: 8)
                    trailing(trailingText)
                }
                VStack(alignment: .leading, spacing: 4) {
                    titleText
                    trailing(trailingText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        } else {
            HStack(alignment: .firstTextBaseline) { titleText; Spacer(minLength: 8) }
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var titleText: some View { Text(title).font(.title3.weight(.bold)) }
    private func trailing(_ text: String) -> some View {
        Text(text).font(.footnote.weight(.medium)).foregroundStyle(KyroTheme.textSecondary)
    }
}

/// Horizontal season chips. The selected chip is a filled capsule, the rest are outlined; the
/// selection scrolls to centre when it changes.
struct SeriesSeasonChips: View {
    let seasons: [MediaItem]
    let selectedID: String?
    let onSelect: (MediaItem) -> Void
    var horizontalPadding: CGFloat = 0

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
        if animated { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) } }
        else { proxy.scrollTo(id, anchor: .center) }
    }

    private func chip(_ season: MediaItem) -> some View {
        let selected = season.id == selectedID
        return Button { onSelect(season) } label: {
            Text(SeriesSeasonPresentation.label(for: season))
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.black : KyroTheme.textPrimary)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(minHeight: 44)
                .background {
                    Capsule().fill(selected ? Color.white : Color.white.opacity(0.06))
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

/// One episode in the rail: a 16:9 still with progress rail, watched dimming, an up-next tag and a
/// play affordance, then "S01E02 · Title", year/runtime and a three-line description.
struct SeriesEpisodeCard: View {
    let episode: MediaItem
    let service: LibraryService
    let primaryEpisodeID: String?
    let isBusy: Bool
    let onPlay: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isUpNext: Bool { SeriesEpisodeCaption.tag(for: episode, primaryEpisodeID: primaryEpisodeID) != nil }

    var body: some View {
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 8) {
                still
                caption
            }
            .frame(width: SeriesEpisodeMetrics.cardWidth, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SeriesEpisodeCaption.accessibilityLabel(for: episode, isUpNext: isUpNext))
        .accessibilityHint("Starts playback immediately")
        .accessibilityAddTraits(.isButton)
    }

    private var still: some View {
        ZStack(alignment: .bottom) {
            ArtworkView(item: episode, service: service, wide: true, targetPixelWidth: 480)
                .frame(width: SeriesEpisodeMetrics.cardWidth, height: SeriesEpisodeMetrics.stillHeight)
                .clipped()
            if episode.isPlayed {
                Color.black.opacity(0.32)
                    .overlay(alignment: .topTrailing) { watchedBadge.padding(8) }
            }
            Image(systemName: isBusy ? "hourglass" : "play.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.white.opacity(0.94)))
                .frame(maxHeight: .infinity, alignment: .center)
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
            .stroke(isUpNext ? Color.white.opacity(0.7) : .clear, lineWidth: 2))
    }

    private var watchedBadge: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
            .frame(width: 22, height: 22)
            .background(Circle().fill(Color.white).shadow(color: .black.opacity(0.3), radius: 2))
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let tag = SeriesEpisodeCaption.tag(for: episode, primaryEpisodeID: primaryEpisodeID) {
                Text(tag).font(.caption2.weight(.heavy)).tracking(0.8).foregroundStyle(.black)
                    .padding(.horizontal, 5).padding(.vertical, 2).background(Capsule().fill(Color.white))
            }
            Text(SeriesEpisodeCaption.railTitle(for: episode))
                .font(.subheadline.weight(.semibold)).foregroundStyle(KyroTheme.textPrimary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .multilineTextAlignment(.leading)
            if let metadata = SeriesEpisodeCaption.railMetadata(for: episode) {
                Text(metadata).font(.caption.weight(.medium)).foregroundStyle(KyroTheme.textSecondary).lineLimit(1)
            }
            if let overview = episode.overview, !overview.isEmpty {
                let text = Text(overview).font(.caption).foregroundStyle(KyroTheme.textSecondary)
                    .lineSpacing(2).multilineTextAlignment(.leading)
                if dynamicTypeSize.isAccessibilitySize { text } else { text.lineLimit(3, reservesSpace: true) }
            }
        }
        .frame(width: SeriesEpisodeMetrics.cardWidth, alignment: .leading)
    }
}

/// Placeholder cards with the real card's height, so a season switch does not move the page.
struct SeriesEpisodeRailSkeleton: View {
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: SeriesEpisodeMetrics.spacing) {
                ForEach(0..<3, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: SeriesEpisodeMetrics.stillRadius).fill(KyroTheme.surface)
                            .frame(width: SeriesEpisodeMetrics.cardWidth, height: SeriesEpisodeMetrics.stillHeight)
                        RoundedRectangle(cornerRadius: 4).fill(KyroTheme.surface).frame(width: 150, height: 14)
                        RoundedRectangle(cornerRadius: 4).fill(KyroTheme.surface).frame(width: 90, height: 12)
                        Color.clear.frame(height: 48)
                    }
                    .frame(width: SeriesEpisodeMetrics.cardWidth, alignment: .leading)
                }
            }
        }
        .scrollDisabled(true)
        .accessibilityElement()
        .accessibilityLabel("Loading episodes")
    }
}

/// The Series page's episodes: season chips, "Season N Episodes · count" header, then the rail
/// with loading, error and empty states.
struct SeriesEpisodesSection: View {
    let seasons: [MediaItem]
    let selectedSeasonID: String?
    let episodes: [MediaItem]
    let primaryEpisodeID: String?
    let isLoading: Bool
    let isPreparingPlayback: Bool
    let service: LibraryService
    let onSelectSeason: (MediaItem) -> Void
    let onPlay: (MediaItem) -> Void

    private var selectedSeason: MediaItem? { seasons.first { $0.id == selectedSeasonID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if seasons.count > 1 {
                SeriesSeasonChips(seasons: seasons, selectedID: selectedSeasonID, onSelect: onSelectSeason)
            }
            SeriesSectionHeader(title: SeriesSeasonPresentation.episodesTitle(for: selectedSeason),
                                trailingText: SeriesSeasonPresentation.countText(episodes.isEmpty ? nil : episodes.count))
            if isLoading && episodes.isEmpty {
                SeriesEpisodeRailSkeleton()
            } else if episodes.isEmpty {
                Text("No episodes available.").font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    // Lazy, so the visible stills are requested before offscreen ones.
                    LazyHStack(alignment: .top, spacing: SeriesEpisodeMetrics.spacing) {
                        ForEach(episodes) { episode in
                            SeriesEpisodeCard(episode: episode, service: service, primaryEpisodeID: primaryEpisodeID,
                                              isBusy: isPreparingPlayback) { onPlay(episode) }
                        }
                    }
                }
                .contentMargins(.trailing, 22)
                .opacity(isLoading ? 0.55 : 1)
                .animation(.easeInOut(duration: 0.16), value: isLoading)
            }
        }
    }
}
