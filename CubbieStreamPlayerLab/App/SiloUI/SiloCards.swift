import SwiftUI

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Donor: jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca
//   iosApp/iosApp/Screens/Home/Feed/HomeFeedKit.swift  (HomePosterCard, HomeStillCard, HomeWatchedCheck,
//                                                     HomeSectionHeader, caption fonts, scrim, play badge)
//   iosApp/iosApp/Screens/Home/Feed/HomeFeedRow.swift  (row: header + horizontal LazyHStack with gutter
//                                                     content margins, unclipped scroll)
//   iosApp/iosApp/Components/MediaCard.swift           (grid poster card: 8pt radius, progress, check,
//                                                     2-line reserved title + 1-line year)
//   iosApp/iosApp/Components/PosterSkeletons.swift     (PosterSkeletonCard, PosterRowsSkeleton)
//   iosApp/iosApp/Components/EmptyStateView.swift, ErrorView.swift
// Modified for Kyro X (2026-11-23): Silo's SectionItem/BrowseItem → Kyro X `MediaItem`; Silo's
// router, context menus, personal-state sync, overlays, download badges and spoiler blur are not
// ported (no Kyro X equivalent). Artwork goes through `SiloItemArtwork`; taps are closures so each
// screen owns its navigation and playback stays on PlaybackCoordinator.

// MARK: - Shared bits

/// Small top-trailing check on finished titles.
struct SiloWatchedCheck: View {
    var size: CGFloat = 18
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(SiloColor.background)
            .frame(width: size, height: size)
            .background(Circle().fill(SiloColor.onSurface).shadow(color: .black.opacity(0.3), radius: 3))
            .accessibilityHidden(true)
    }
}

/// Home/Recommended section header: optional glyph, headline title.
struct SiloFeedSectionHeader: View {
    let title: String
    var icon: String? = nil
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 7) {
            if let icon {
                Image(systemName: icon).font(.footnote.weight(.semibold))
                    .foregroundStyle(SiloColor.onSurface.opacity(0.85))
            }
            Text(title).font(.siloHeadline).tracking(-0.3).foregroundStyle(SiloColor.onSurface).lineLimit(1)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing).font(.caption).foregroundStyle(SiloColor.secondaryText)
            }
        }
        .padding(.horizontal, HomeFeedMetrics.gutter)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Home poster card (fixed width, rails)

struct SiloHomePosterCard: View {
    let item: MediaItem
    let loader: SiloArtworkLoader
    var width: CGFloat = HomeFeedMetrics.posterWidth
    var showsProgress = false
    let onTap: () -> Void
    @Environment(\.displayScale) private var displayScale

    private var height: CGFloat { (width * HomeFeedMetrics.posterAspect).rounded() }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 7) {
                artwork
                VStack(alignment: .leading, spacing: 1) {
                    Text(HomeFeedMeta.cardTitle(for: item))
                        .font(.footnote.weight(.semibold)).foregroundStyle(SiloColor.onSurface)
                        .lineLimit(1).truncationMode(.tail)
                    if let second = HomeFeedMeta.siloSecondLine(for: item) {
                        Text(second).font(.caption2).foregroundStyle(SiloColor.onSurface.opacity(0.5))
                            .monospacedDigit().lineLimit(1).truncationMode(.tail)
                    }
                }
                .frame(width: width, alignment: .leading)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HomeCardPresentation.accessibilityLabel(for: item, includesResume: showsProgress))
        .accessibilityAddTraits(.isButton)
    }

    private var artwork: some View {
        SiloItemArtwork(item: item, loader: loader, style: .poster, targetPixelWidth: width * displayScale)
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: HomeFeedMetrics.posterRadius, style: .continuous))
            // A hairline lifts the poster off the pure-black background.
            .overlay(RoundedRectangle(cornerRadius: HomeFeedMetrics.posterRadius, style: .continuous)
                .stroke(.white.opacity(0.08), lineWidth: 0.5))
            .overlay(alignment: .topTrailing) {
                if HomeCardPresentation.showsWatchedCheck(item) { SiloWatchedCheck().padding(6) }
            }
            .overlay(alignment: .bottom) {
                if showsProgress, let progress = HomeFeedMeta.progress(for: item) {
                    SiloProgressBar(value: progress).padding(.horizontal, 6).padding(.bottom, 6)
                }
            }
    }
}

// MARK: - Home still card (16:9)

struct SiloHomeStillCard: View {
    let item: MediaItem
    let loader: SiloArtworkLoader
    var width: CGFloat = HomeFeedMetrics.stillWidth
    @Environment(\.displayScale) private var displayScale
    /// Reserve the resume caption line so every card in a resume row keeps one height.
    var reservesResumeLine = true
    var seriesFallback: [URL] = []
    let onTap: () -> Void
    /// Direct playback from the still's play badge; nil hides the badge.
    var onPlay: (() -> Void)? = nil

    private var height: CGFloat { HomeFeedMetrics.stillHeight(width: width) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onTap) { artwork }
                .buttonStyle(.plain)
                .overlay(alignment: .center) { playBadge }
            Button(action: onTap) { caption }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HomeCardPresentation.accessibilityLabel(for: item, includesResume: true))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { onTap() }
        .accessibilityAction(named: Text(playActionName)) { onPlay?() }
    }

    private var playActionName: String { item.resumePositionTicks > 0 ? "Resume" : "Play" }

    private var artwork: some View {
        ZStack(alignment: .bottom) {
            SiloItemArtwork(item: item, loader: loader, style: .still, targetPixelWidth: width * displayScale,
                            seriesFallback: seriesFallback)
                .frame(width: width, height: height)
                .clipped()
            // Scrim so the play affordance and rail stay legible over bright stills.
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                .frame(height: height * 0.6)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)
            if let progress = HomeFeedMeta.progress(for: item) {
                SiloProgressBar(value: progress).padding(.horizontal, 8).padding(.bottom, 7)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: HomeFeedMetrics.stillRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: HomeFeedMetrics.stillRadius, style: .continuous)
            .stroke(.white.opacity(0.08), lineWidth: 0.5))
        .overlay(alignment: .topTrailing) {
            if item.isPlayed { SiloWatchedCheck().padding(6) }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var playBadge: some View {
        if let onPlay {
            Button(action: onPlay) {
                Image(systemName: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(.black.opacity(0.32)))
                    .overlay(Circle().stroke(.white.opacity(0.38), lineWidth: 0.75))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playActionName)
        }
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(HomeFeedMeta.cardTitle(for: item))
                .font(.footnote.weight(.semibold)).foregroundStyle(SiloColor.onSurface).lineLimit(1)
            Text(HomeFeedMeta.siloSecondLine(for: item) ?? "")
                .font(.caption2).foregroundStyle(SiloColor.onSurface.opacity(0.7))
                .monospacedDigit().lineLimit(1, reservesSpace: true).truncationMode(.tail)
            if reservesResumeLine || HomeFeedMeta.resumeCaption(for: item) != nil {
                Text(HomeFeedMeta.resumeCaption(for: item) ?? "0m left")
                    .font(.caption2).foregroundStyle(SiloColor.onSurface.opacity(0.55)).lineLimit(1)
                    .opacity(HomeFeedMeta.resumeCaption(for: item) == nil ? 0 : 1)
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Feed row

/// A Home/Recommended row: header, then a horizontal rail of stills or posters.
struct SiloFeedRow: View {
    let title: String
    var icon: String? = nil
    let items: [MediaItem]
    let usesStills: Bool
    let loader: SiloArtworkLoader
    var loaderForItem: ((MediaItem) -> SiloArtworkLoader)? = nil
    var showsProgress = false
    var hasMore = false
    var onLoadMore: (() -> Void)? = nil
    var onAppearItem: ((Int) -> Void)? = nil
    var itemTaskID: ((MediaItem) -> String?)? = nil
    var resolveItemArtwork: ((MediaItem) async -> MediaItem?)? = nil
    let onSelect: (MediaItem) -> Void
    var onPlay: ((MediaItem) -> Void)? = nil
    @Environment(\.displayScale) private var displayScale

    private var style: SiloArtworkStyle { usesStills ? .still : .poster }
    private var pixelWidth: CGFloat { displayScale * (usesStills ? HomeFeedMetrics.stillWidth : HomeFeedMetrics.posterWidth) }

    var body: some View {
        VStack(alignment: .leading, spacing: HomeFeedMetrics.headerGap) {
            SiloFeedSectionHeader(title: title, icon: icon)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: HomeFeedMetrics.cardSpacing) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let itemLoader = loaderForItem?(item) ?? loader
                        SiloFeedArtworkCell(item: item, loader: itemLoader, style: style, width: pixelWidth,
                                            identity: itemTaskID?(item), resolve: resolveItemArtwork) { shown in
                            if usesStills {
                                SiloHomeStillCard(item: shown, loader: itemLoader, onTap: { onSelect(item) },
                                                  onPlay: onPlay.map { play in { play(item) } })
                            } else {
                                SiloHomePosterCard(item: shown, loader: itemLoader, showsProgress: showsProgress) {
                                    onSelect(item)
                                }
                            }
                        }
                        .onAppear { onAppearItem?(index) }
                        .task(id: lookaheadID(after: index)) {
                            // Build 111's small, cancellable lookahead warms the same
                            // decode the card will draw, without requesting item detail.
                            guard index.isMultiple(of: 3) else { return }
                            let first = min(index + 2, items.count)
                            let end = min(first + 3, items.count)
                            for neighbor in items[first..<end] {
                                guard !Task.isCancelled else { return }
                                let nextLoader = loaderForItem?(neighbor) ?? loader
                                await nextLoader.warm(neighbor, style: style, width: pixelWidth)
                            }
                        }
                    }
                    if hasMore, let onLoadMore {
                        ProgressView().tint(SiloColor.onSurface)
                            .frame(width: 50, height: usesStills ? HomeFeedMetrics.stillHeight()
                                                              : HomeFeedMetrics.posterHeight())
                            .onAppear(perform: onLoadMore)
                    }
                }
            }
            .contentMargins(.horizontal, HomeFeedMetrics.gutter, for: .scrollContent)
            .scrollClipDisabled()
        }
    }

    private func lookaheadID(after index: Int) -> [ArtworkRequestKey] {
        guard index.isMultiple(of: 3) else { return [] }
        let first = min(index + 2, items.count)
        let end = min(first + 3, items.count)
        let style: SiloArtworkStyle = usesStills ? .still : .poster
        return items[first..<end].compactMap { item in
            guard let url = SiloArtworkPlan.candidates(for: item, style: style).first else { return nil }
            return (loaderForItem?(item) ?? loader).scoped(to: item).key(at: url, width: pixelWidth)
        }
    }
}

/// Keep detail fallback local to one cell; artwork arrivals never invalidate the whole feed.
private struct SiloFeedArtworkCell<Content: View>: View {
    let item: MediaItem
    let loader: SiloArtworkLoader
    let style: SiloArtworkStyle
    let width: CGFloat
    let identity: String?
    let resolve: ((MediaItem) async -> MediaItem?)?
    @ViewBuilder let content: (MediaItem) -> Content
    @State private var resolved: MediaItem?
    @State private var resolvedIdentity: String?

    private struct Request: Hashable {
        let identity: String?
        let urls: [URL]
    }

    var body: some View {
        let urls = SiloArtworkPlan.candidates(for: item, style: style)
        let direct = urls.contains { $0.scheme != "kyro-artwork" }
        let shown = !direct && resolvedIdentity == identity ? resolved ?? item : item
        content(shown).task(id: Request(identity: identity, urls: urls)) {
            guard let identity, let resolve, !direct, resolvedIdentity != identity else { return }
            let scoped = loader.scoped(to: item)
            for url in urls {
                guard let key = scoped.key(at: url, width: width) else { continue }
                if ArtworkDecoding.cachedVariant(for: key) != nil { return }
                if await scoped.image(for: key) != nil { return }
                guard !Task.isCancelled else { return }
            }
            guard !Task.isCancelled, let result = await resolve(item), !Task.isCancelled,
                  !SiloArtworkPlan.candidates(for: result, style: style).isEmpty else { return }
            resolved = result
            resolvedIdentity = identity
        }
    }
}

// MARK: - Grid poster card (flexible width)

/// Browse-grid card: a 2:3 poster that fills its column, a two-line reserved title, then the
/// year (or the episode code) on one line.
struct SiloGridPosterCard: View {
    let item: MediaItem
    let loader: SiloArtworkLoader
    var watched: Bool? = nil
    var reservesYear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SiloItemArtwork(item: item, loader: loader, style: .poster, targetPixelWidth: 420)
                .aspectRatio(SiloMetrics.posterCardWidth / SiloMetrics.posterCardHeight, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) {
                    if let progress = HomeFeedMeta.progress(for: item), !(watched ?? item.isPlayed) {
                        SiloProgressBar(value: progress)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if watched ?? item.isPlayed {
                        SiloWatchedCheck(size: 20).padding(6)
                    } else if let count = item.unplayedItemCount, count > 0 {
                        Text("\(count)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(SiloColor.background)
                            .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
                            .background(Capsule().fill(SiloColor.onSurface))
                            .padding(6)
                            .accessibilityLabel("\(count) unwatched episodes")
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: SiloMetrics.cornerRadius))
            Text(HomeFeedMeta.cardTitle(for: item))
                .font(.siloSubheadline).foregroundStyle(SiloColor.onSurface)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            let second = HomeFeedMeta.siloSecondLine(for: item)
            if second != nil || reservesYear {
                Text(second ?? " ").font(.siloCaption).foregroundStyle(SiloColor.secondaryText)
                    .lineLimit(1).truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HomeCardPresentation.accessibilityLabel(for: item, includesResume: false))
        .accessibilityAddTraits(.isButton)
    }
}

/// A collection card for the Collections tab: poster plus title.
struct SiloCollectionCard: View {
    let collection: MediaCollection
    let loader: SiloArtworkLoader

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SiloURLArtwork(candidates: [collection.imageURL, collection.backdropURL].compactMap { $0 },
                           loader: loader, targetPixelWidth: 420, placeholderSymbol: "square.stack")
                .aspectRatio(SiloMetrics.posterCardWidth / SiloMetrics.posterCardHeight, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: SiloMetrics.cornerRadius))
            Text(collection.title)
                .font(.siloSubheadline).foregroundStyle(SiloColor.onSurface)
                .lineLimit(2, reservesSpace: true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Grid layout

/// Silo's phone grid: three flexible columns, 8pt column gap, 12pt row gap.
enum SiloPosterGrid {
    static let rowSpacing: CGFloat = 12
    static let columnSpacing: CGFloat = 8
    static func columns(accessibilitySize: Bool) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: columnSpacing, alignment: .top),
              count: accessibilitySize ? 2 : 3)
    }
}

// MARK: - Skeletons and states

struct SiloPosterSkeletonCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: SiloMetrics.cornerRadius, style: .continuous)
                .fill(SiloColor.skeleton)
                .aspectRatio(SiloMetrics.posterCardWidth / SiloMetrics.posterCardHeight, contentMode: .fit)
                .frame(maxWidth: .infinity)
            Capsule().fill(SiloColor.skeleton).frame(width: 70, height: 10)
        }
        .accessibilityHidden(true)
    }
}

/// Placeholder rows while a feed loads: a header bar over a row of posters (first row stills).
struct SiloPosterRowsSkeleton: View {
    var rowCount = 3
    var cardCount = 6
    var leadingStillRow = true

    var body: some View {
        VStack(alignment: .leading, spacing: SiloMetrics.largePadding) {
            ForEach(0..<rowCount, id: \.self) { row in
                let still = leadingStillRow && row == 0
                VStack(alignment: .leading, spacing: 12) {
                    Capsule().fill(Color.white.opacity(0.14)).frame(width: 140, height: 16)
                    HStack(spacing: still ? HomeFeedMetrics.cardSpacing : 12) {
                        ForEach(0..<(still ? 2 : cardCount), id: \.self) { _ in
                            RoundedRectangle(cornerRadius: still ? HomeFeedMetrics.stillRadius : SiloMetrics.cornerRadius,
                                             style: .continuous)
                                .fill(SiloColor.skeleton)
                                .frame(width: still ? HomeFeedMetrics.stillWidth : SiloMetrics.posterCardWidth,
                                       height: still ? HomeFeedMetrics.stillHeight() : SiloMetrics.posterCardHeight)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, SiloMetrics.padding)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }
}

struct SiloEmptyStateView: View {
    let icon: String
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(SiloColor.onSurface.opacity(0.3))
            Text(title).font(.siloSubheadline).foregroundStyle(SiloColor.onSurface).multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle).font(.siloCaption).foregroundStyle(SiloColor.secondaryText)
                    .multilineTextAlignment(.center).padding(.horizontal, SiloMetrics.largePadding)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct SiloErrorView: View {
    var title = "Something went wrong"
    let message: String
    var retryTitle = "Try Again"
    var onRetry: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: SiloMetrics.padding) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 44))
                .foregroundStyle(SiloColor.onSurface.opacity(0.55))
            Text(title).font(.siloHeadline).foregroundStyle(SiloColor.onSurface).multilineTextAlignment(.center)
            Text(message).font(.siloBody).foregroundStyle(SiloColor.secondaryText)
                .multilineTextAlignment(.center).padding(.horizontal, SiloMetrics.largePadding)
            if let onRetry {
                Button(retryTitle, action: onRetry).buttonStyle(SiloPrimaryButtonStyle()).frame(width: 200)
                    .padding(.top, SiloMetrics.smallPadding)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Silo's compact control chip (sort / filter): glyph, label, optional trailing label and badge.
struct SiloControlChip: View {
    let icon: String
    let text: String
    var trailing: String? = nil
    var badge: Int? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
            Text(text).font(.siloBody)
            if let trailing { Text(trailing).font(.siloCaption).foregroundStyle(SiloColor.secondaryText) }
            if let badge, badge > 0 {
                Text("\(badge)").font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(SiloColor.background)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(SiloColor.onSurface))
            }
        }
        .foregroundStyle(SiloColor.onSurface)
        .padding(.horizontal, 13).padding(.vertical, 8)
        .siloGlassCapsule()
        .lineLimit(1)
    }
}
