import SwiftUI

// HayReel media cards, feed rows, skeletons, and chrome chips.
// Product behavior: poster/still rails, watched check, resume progress, browse grid.

// MARK: - Shared bits

/// Compact watched mark for finished titles.
struct HayReelWatchedCheck: View {
    var size: CGFloat = 18
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: size * 0.48, weight: .bold))
            .foregroundStyle(HayReelColor.background)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(HayReelColor.onSurface)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            )
            .accessibilityHidden(true)
    }
}

/// Home/Recommended section header: optional glyph, headline title.
struct HayReelFeedSectionHeader: View {
    let title: String
    var icon: String? = nil
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            if let icon {
                Image(systemName: icon).font(.footnote.weight(.semibold))
                    .foregroundStyle(HayReelColor.onSurface.opacity(0.85))
            }
            Text(title).font(.hayHeadline).tracking(-0.2).foregroundStyle(HayReelColor.onSurface).lineLimit(1)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing).font(.caption).foregroundStyle(HayReelColor.secondaryText)
            }
        }
        .padding(.horizontal, HomeFeedMetrics.gutter)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Home poster card (fixed width, rails)

struct HayReelHomePosterCard: View {
    let item: MediaItem
    let loader: HayReelArtworkLoader
    var width: CGFloat = HomeFeedMetrics.posterWidth
    var showsProgress = false
    let onTap: () -> Void
    @Environment(\.displayScale) private var displayScale

    private var height: CGFloat { (width * HomeFeedMetrics.posterAspect).rounded() }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                artwork
                VStack(alignment: .leading, spacing: 1) {
                    Text(HomeFeedMeta.cardTitle(for: item))
                        .font(.footnote.weight(.semibold)).foregroundStyle(HayReelColor.onSurface)
                        .lineLimit(1).truncationMode(.tail)
                    if let second = HomeFeedMeta.siloSecondLine(for: item) {
                        Text(second).font(.caption2).foregroundStyle(HayReelColor.onSurface.opacity(0.5))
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
        HayReelItemArtwork(item: item, loader: loader, style: .poster, targetPixelWidth: width * displayScale)
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: HomeFeedMetrics.posterRadius, style: .continuous))
            // A hairline lifts the poster off the pure-black background.
            .overlay(RoundedRectangle(cornerRadius: HomeFeedMetrics.posterRadius, style: .continuous)
                .stroke(.white.opacity(0.10), lineWidth: 0.6))
            .overlay(alignment: .topTrailing) {
                if HomeCardPresentation.showsWatchedCheck(item) { HayReelWatchedCheck().padding(7) }
            }
            .overlay(alignment: .bottom) {
                if showsProgress, let progress = HomeFeedMeta.progress(for: item) {
                    HayReelProgressBar(value: progress).padding(.horizontal, 7).padding(.bottom, 7)
                }
            }
    }
}

// MARK: - Home still card (16:9)

struct HayReelHomeStillCard: View {
    let item: MediaItem
    let loader: HayReelArtworkLoader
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
        VStack(alignment: .leading, spacing: 9) {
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
            HayReelItemArtwork(item: item, loader: loader, style: .still, targetPixelWidth: width * displayScale,
                            seriesFallback: seriesFallback)
                .frame(width: width, height: height)
                .clipped()
            // Scrim so the play affordance and rail stay legible over bright stills.
            LinearGradient(colors: [.clear, .black.opacity(0.50)], startPoint: .center, endPoint: .bottom)
                .frame(height: height * 0.55)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)
            if let progress = HomeFeedMeta.progress(for: item) {
                HayReelProgressBar(value: progress).padding(.horizontal, 9).padding(.bottom, 8)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: HomeFeedMetrics.stillRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: HomeFeedMetrics.stillRadius, style: .continuous)
            .stroke(.white.opacity(0.10), lineWidth: 0.6))
        .overlay(alignment: .topTrailing) {
            if item.isPlayed { HayReelWatchedCheck().padding(6) }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var playBadge: some View {
        if let onPlay {
            Button(action: onPlay) {
                HStack(spacing: 5) {
                    Image(systemName: "play.fill").font(.caption.weight(.bold))
                    Text(playActionName).font(.caption.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.35), lineWidth: 0.8))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playActionName)
        }
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(HomeFeedMeta.cardTitle(for: item))
                .font(.footnote.weight(.semibold)).foregroundStyle(HayReelColor.onSurface).lineLimit(1)
            Text(HomeFeedMeta.siloSecondLine(for: item) ?? "")
                .font(.caption2).foregroundStyle(HayReelColor.onSurface.opacity(0.7))
                .monospacedDigit().lineLimit(1, reservesSpace: true).truncationMode(.tail)
            if reservesResumeLine || HomeFeedMeta.resumeCaption(for: item) != nil {
                Text(HomeFeedMeta.resumeCaption(for: item) ?? "0m left")
                    .font(.caption2).foregroundStyle(HayReelColor.onSurface.opacity(0.55)).lineLimit(1)
                    .opacity(HomeFeedMeta.resumeCaption(for: item) == nil ? 0 : 1)
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Feed row

/// A Home/Recommended row: header, then a horizontal rail of stills or posters.
struct HayReelFeedRow: View {
    let title: String
    var icon: String? = nil
    let items: [MediaItem]
    let usesStills: Bool
    let loader: HayReelArtworkLoader
    var loaderForItem: ((MediaItem) -> HayReelArtworkLoader)? = nil
    var showsProgress = false
    var hasMore = false
    var onLoadMore: (() -> Void)? = nil
    var onAppearItem: ((Int) -> Void)? = nil
    var itemTaskID: ((MediaItem) -> String?)? = nil
    var resolveItemArtwork: ((MediaItem) async -> MediaItem?)? = nil
    let onSelect: (MediaItem) -> Void
    var onPlay: ((MediaItem) -> Void)? = nil
    @Environment(\.displayScale) private var displayScale

    private var style: HayReelArtworkStyle { usesStills ? .still : .poster }
    private var pixelWidth: CGFloat { displayScale * (usesStills ? HomeFeedMetrics.stillWidth : HomeFeedMetrics.posterWidth) }

    var body: some View {
        VStack(alignment: .leading, spacing: HomeFeedMetrics.headerGap) {
            HayReelFeedSectionHeader(title: title, icon: icon)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: HomeFeedMetrics.cardSpacing) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let itemLoader = loaderForItem?(item) ?? loader
                        HayReelFeedArtworkCell(item: item, loader: itemLoader, style: style, width: pixelWidth,
                                            identity: itemTaskID?(item), resolve: resolveItemArtwork) { shown in
                            if usesStills {
                                HayReelHomeStillCard(item: shown, loader: itemLoader, onTap: { onSelect(item) },
                                                  onPlay: onPlay.map { play in { play(item) } })
                            } else {
                                HayReelHomePosterCard(item: shown, loader: itemLoader, showsProgress: showsProgress) {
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
                        ProgressView().tint(HayReelColor.onSurface)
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
        let style: HayReelArtworkStyle = usesStills ? .still : .poster
        return items[first..<end].compactMap { item in
            guard let url = HayReelArtworkPlan.candidates(for: item, style: style).first else { return nil }
            return (loaderForItem?(item) ?? loader).scoped(to: item).key(at: url, width: pixelWidth)
        }
    }
}

/// Keep detail fallback local to one cell; artwork arrivals never invalidate the whole feed.
private struct HayReelFeedArtworkCell<Content: View>: View {
    let item: MediaItem
    let loader: HayReelArtworkLoader
    let style: HayReelArtworkStyle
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
        let urls = HayReelArtworkPlan.candidates(for: item, style: style)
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
                  !HayReelArtworkPlan.candidates(for: result, style: style).isEmpty else { return }
            resolved = result
            resolvedIdentity = identity
        }
    }
}

// MARK: - Grid poster card (flexible width)

/// Browse-grid card: a 2:3 poster that fills its column, a two-line reserved title, then the
/// year (or the episode code) on one line.
struct HayReelGridPosterCard: View {
    let item: MediaItem
    let loader: HayReelArtworkLoader
    var watched: Bool? = nil
    var reservesYear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HayReelItemArtwork(item: item, loader: loader, style: .poster, targetPixelWidth: 420)
                .aspectRatio(HayReelMetrics.posterCardWidth / HayReelMetrics.posterCardHeight, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) {
                    if let progress = HomeFeedMeta.progress(for: item), !(watched ?? item.isPlayed) {
                        HayReelProgressBar(value: progress)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if watched ?? item.isPlayed {
                        HayReelWatchedCheck(size: 20).padding(6)
                    } else if let count = item.unplayedItemCount, count > 0 {
                        Text("\(count)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(HayReelColor.background)
                            .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
                            .background(Capsule().fill(HayReelColor.onSurface))
                            .padding(6)
                            .accessibilityLabel("\(count) unwatched episodes")
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
            Text(HomeFeedMeta.cardTitle(for: item))
                .font(.haySubheadline).foregroundStyle(HayReelColor.onSurface)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            let second = HomeFeedMeta.siloSecondLine(for: item)
            if second != nil || reservesYear {
                Text(second ?? " ").font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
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
struct HayReelCollectionCard: View {
    let collection: MediaCollection
    let loader: HayReelArtworkLoader

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HayReelURLArtwork(candidates: [collection.imageURL, collection.backdropURL].compactMap { $0 },
                           loader: loader, targetPixelWidth: 420, placeholderSymbol: "square.stack")
                .aspectRatio(HayReelMetrics.posterCardWidth / HayReelMetrics.posterCardHeight, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
            Text(collection.title)
                .font(.haySubheadline).foregroundStyle(HayReelColor.onSurface)
                .lineLimit(2, reservesSpace: true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Grid layout

enum HayReelPosterGrid {
    static let rowSpacing: CGFloat = 14
    static let columnSpacing: CGFloat = 10
    static func columns(accessibilitySize: Bool) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: columnSpacing, alignment: .top),
              count: accessibilitySize ? 2 : 3)
    }
}

// MARK: - Skeletons and states

struct HayReelPosterSkeletonCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius, style: .continuous)
                .fill(HayReelColor.skeleton)
                .aspectRatio(HayReelMetrics.posterCardWidth / HayReelMetrics.posterCardHeight, contentMode: .fit)
                .frame(maxWidth: .infinity)
            Capsule().fill(HayReelColor.skeleton).frame(width: 70, height: 10)
        }
        .accessibilityHidden(true)
    }
}

/// Placeholder rows while a feed loads: a header bar over a row of posters (first row stills).
struct HayReelPosterRowsSkeleton: View {
    var rowCount = 3
    var cardCount = 6
    var leadingStillRow = true

    var body: some View {
        VStack(alignment: .leading, spacing: HayReelMetrics.largePadding) {
            ForEach(0..<rowCount, id: \.self) { row in
                let still = leadingStillRow && row == 0
                VStack(alignment: .leading, spacing: 12) {
                    Capsule().fill(Color.white.opacity(0.14)).frame(width: 140, height: 16)
                    HStack(spacing: still ? HomeFeedMetrics.cardSpacing : 12) {
                        ForEach(0..<(still ? 2 : cardCount), id: \.self) { _ in
                            RoundedRectangle(cornerRadius: still ? HomeFeedMetrics.stillRadius : HayReelMetrics.cornerRadius,
                                             style: .continuous)
                                .fill(HayReelColor.skeleton)
                                .frame(width: still ? HomeFeedMetrics.stillWidth : HayReelMetrics.posterCardWidth,
                                       height: still ? HomeFeedMetrics.stillHeight() : HayReelMetrics.posterCardHeight)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, HayReelMetrics.padding)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }
}

struct HayReelEmptyStateView: View {
    let icon: String
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 40)).foregroundStyle(HayReelColor.onSurface.opacity(0.3))
            Text(title).font(.haySubheadline).foregroundStyle(HayReelColor.onSurface).multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle).font(.hayCaption).foregroundStyle(HayReelColor.secondaryText)
                    .multilineTextAlignment(.center).padding(.horizontal, HayReelMetrics.largePadding)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct HayReelErrorView: View {
    var title = "Something went wrong"
    let message: String
    var retryTitle = "Try Again"
    var onRetry: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: HayReelMetrics.padding) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 40))
                .foregroundStyle(HayReelColor.onSurface.opacity(0.55))
            Text(title).font(.hayHeadline).foregroundStyle(HayReelColor.onSurface).multilineTextAlignment(.center)
            Text(message).font(.hayBody).foregroundStyle(HayReelColor.secondaryText)
                .multilineTextAlignment(.center).padding(.horizontal, HayReelMetrics.largePadding)
            if let onRetry {
                Button(retryTitle, action: onRetry).buttonStyle(HayReelPrimaryButtonStyle()).frame(width: 200)
                    .padding(.top, HayReelMetrics.smallPadding)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct HayReelControlChip: View {
    let icon: String
    let text: String
    var trailing: String? = nil
    var badge: Int? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
            Text(text).font(.hayBody)
            if let trailing { Text(trailing).font(.hayCaption).foregroundStyle(HayReelColor.secondaryText) }
            if let badge, badge > 0 {
                Text("\(badge)").font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(HayReelColor.background)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(HayReelColor.onSurface))
            }
        }
        .foregroundStyle(HayReelColor.onSurface)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .hayGlassCapsule()
        .lineLimit(1)
    }
}

typealias SiloWatchedCheck = HayReelWatchedCheck
typealias SiloFeedSectionHeader = HayReelFeedSectionHeader
typealias SiloHomePosterCard = HayReelHomePosterCard
typealias SiloHomeStillCard = HayReelHomeStillCard
typealias SiloFeedRow = HayReelFeedRow
typealias SiloGridPosterCard = HayReelGridPosterCard
typealias SiloCollectionCard = HayReelCollectionCard
typealias SiloPosterGrid = HayReelPosterGrid
typealias SiloPosterSkeletonCard = HayReelPosterSkeletonCard
typealias SiloPosterRowsSkeleton = HayReelPosterRowsSkeleton
typealias SiloEmptyStateView = HayReelEmptyStateView
typealias SiloErrorView = HayReelErrorView
typealias SiloControlChip = HayReelControlChip
