import SwiftUI
import UIKit

// HayReel detail chrome: hero, actions, cast, facts.
// Product behavior: cinematic title page, play/resume, secondary actions, expandable overview,
// cast portraits, key/value facts. Original HayReel layout — not adapted from Silo.

// MARK: - Scroll space

enum HayReelDetailScroll {
    static let name = "hayreel-detail-scroll"

    /// Banner height for a phone-width page: short landscape band, not a tall poster stack.
    static func heroHeight(width: CGFloat) -> CGFloat {
        let width = width > 0 ? width : 390
        return min(max(width * 0.72, 280), 420)
    }
}

// MARK: - Page surface

/// Soft colour wash from hero art behind the scrolling page.
struct HayReelDetailPageSurface<Artwork: View>: View {
    @ViewBuilder let artwork: () -> Artwork
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            HayReelColor.background
            if !reduceTransparency {
                GeometryReader { geometry in
                    artwork()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .scaleEffect(1.08)
                        .blur(radius: 58, opaque: true)
                        .opacity(0.55)
                        .clipped()
                }
                LinearGradient(
                    colors: [HayReelColor.background.opacity(0.35), HayReelColor.background.opacity(0.92)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Hero

struct HayReelDetailHero<Artwork: View, Actions: View, BelowOverview: View>: View {
    let title: String
    var logo: (urls: [URL], loader: HayReelArtworkLoader)? = nil
    var eyebrow: String? = nil
    let metadata: [String]
    var overview: String? = nil
    var creditText: String? = nil
    /// Prominent centered poster card overlapping the backdrop (Knight-style detail).
    var posterItem: (item: MediaItem, loader: HayReelArtworkLoader)? = nil
    let width: CGFloat
    @ViewBuilder let artwork: () -> Artwork
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let belowOverview: () -> BelowOverview

    @State private var showFullOverview = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var artworkHeight: CGFloat { HayReelDetailScroll.heroHeight(width: width) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottom) {
                banner
                if let posterItem {
                    posterCard(item: posterItem.item, loader: posterItem.loader)
                        .offset(y: posterOverlap)
                }
            }
            VStack(alignment: posterItem == nil ? .leading : .center, spacing: 14) {
                titleBlock
                if !metadata.isEmpty { metadataChips }
                actions()
                if let overview, !overview.isEmpty {
                    HayReelDetailOverview(text: overview, isExpanded: $showFullOverview)
                }
                if let creditText, !creditText.isEmpty {
                    Text(creditText)
                        .hayScaledFont(size: 13, weight: .medium, relativeTo: .footnote)
                        .foregroundStyle(HayReelColor.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                belowOverview()
            }
            .padding(.horizontal, HayReelMetrics.safePadding)
            .padding(.top, posterItem == nil ? 14 : posterOverlap + 18)
            .padding(.bottom, 10)
        }
    }

    private var posterWidth: CGFloat { min(max(width * 0.44, 140), 190) }
    private var posterOverlap: CGFloat { posterWidth * 0.42 }

    private func posterCard(item: MediaItem, loader: HayReelArtworkLoader) -> some View {
        HayReelItemArtwork(item: item, loader: loader, style: .poster, targetPixelWidth: 600)
            .frame(width: posterWidth, height: posterWidth * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.22), lineWidth: 1))
            .shadow(color: .black.opacity(0.65), radius: 28, y: 16)
            .accessibilityLabel("\(title) poster")
    }

    private var banner: some View {
        ZStack(alignment: .bottomLeading) {
            driftingArtwork
            LinearGradient(
                colors: [.clear, HayReelColor.background.opacity(0.85), HayReelColor.background],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: artworkHeight * 0.55)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .allowsHitTesting(false)
            if let eyebrow, !eyebrow.isEmpty {
                Text(eyebrow.uppercased())
                    .hayScaledFont(size: 11, weight: .bold, relativeTo: .caption2)
                    .tracking(1.6)
                    .foregroundStyle(HayReelColor.onSurface.opacity(0.78))
                    .padding(.horizontal, HayReelMetrics.safePadding)
                    .padding(.bottom, 10)
                    .lineLimit(1)
            }
        }
        .frame(height: artworkHeight)
        .clipped()
        .accessibilityElement(children: .contain)
    }

    private var driftingArtwork: some View {
        let parallax = !reduceMotion
        return artwork()
            .frame(width: width, height: artworkHeight)
            .clipped()
            .visualEffect { content, proxy in
                let minY = proxy.frame(in: .named(HayReelDetailScroll.name)).minY
                let offset = min(max(0, -minY), 360)
                return content.offset(y: parallax ? offset * 0.35 : 0)
            }
            .overlay {
                Color.black
                    .visualEffect { content, proxy in
                        let minY = proxy.frame(in: .named(HayReelDetailScroll.name)).minY
                        let offset = min(max(0, -minY), 360)
                        return content.opacity(parallax ? 0.28 * min(max(offset / 280, 0), 1) : 0)
                    }
                    .allowsHitTesting(false)
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var titleBlock: some View {
        if let logo, !logo.urls.isEmpty {
            HayReelLogoTitle(urls: logo.urls, loader: logo.loader, title: title,
                             height: min(max(artworkHeight * 0.28, 72), 110),
                             centered: posterItem != nil)
                .frame(maxWidth: .infinity, alignment: posterItem == nil ? .leading : .center)
        } else {
            HayReelHeroTitle(title: title, centered: posterItem != nil)
        }
    }

    private var metadataChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(metadata.enumerated()), id: \.offset) { _, token in
                    Text(token)
                        .hayScaledFont(size: 12, weight: .semibold, relativeTo: .caption)
                        .foregroundStyle(HayReelColor.onSurface.opacity(0.9))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(HayReelColor.chromeRestingFill)
                                .overlay(Capsule().stroke(HayReelColor.chromeRestingBorder, lineWidth: 1))
                        )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: posterItem == nil ? .leading : .center)
    }
}

/// Title; optional subtitle after ":" or " — ". Centered under the poster card.
struct HayReelHeroTitle: View {
    let title: String
    var centered = false

    var body: some View {
        let parts = HayReelDetailPresentation.splitTitle(title)
        VStack(alignment: centered ? .center : .leading, spacing: 4) {
            Text(parts.primary)
                .hayScaledFont(size: 30, weight: .bold, relativeTo: .largeTitle)
                .foregroundStyle(HayReelColor.onSurface)
                .lineLimit(3)
                .multilineTextAlignment(centered ? .center : .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle = parts.subtitle {
                Text(subtitle)
                    .hayScaledFont(size: 15, weight: .semibold, relativeTo: .subheadline)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(centered ? .center : .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Logo art when available; text title until it loads.
struct HayReelLogoTitle: View {
    let urls: [URL]
    let loader: HayReelArtworkLoader
    let title: String
    let height: CGFloat
    var centered = false
    @State private var image: UIImage?
    @State private var loadedKey: ArtworkRequestKey?

    var body: some View {
        let keys = urls.compactMap { loader.key(at: $0, width: 900) }
        let retained = loadedKey.flatMap { keys.contains($0) ? image : nil }
        let shown = retained ?? keys.lazy.compactMap { ArtworkDecoding.cachedImage(for: $0) }.first
        Group {
            if let image = shown {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
                    .frame(height: height, alignment: centered ? .center : .leading)
                    .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(.isHeader)
                    .transition(.opacity)
            } else {
                HayReelHeroTitle(title: title, centered: centered)
            }
        }
        .task(id: keys) {
            for key in keys {
                if key == loadedKey, image != nil { return }
                let loaded = await loader.image(for: key)
                guard !Task.isCancelled else { return }
                if let loaded {
                    withAnimation(.easeOut(duration: HayReelMetrics.slowDuration)) {
                        image = loaded
                        loadedKey = key
                    }
                    return
                }
            }
        }
    }
}

// MARK: - Overview

/// Collapsed synopsis with a trailing "Read more" control under the text.
struct HayReelDetailOverview: View {
    let text: String
    @Binding var isExpanded: Bool

    private static let collapsedLineLimit = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .hayScaledFont(size: 15, relativeTo: .subheadline)
                .foregroundStyle(HayReelColor.onSurface.opacity(0.82))
                .lineSpacing(4)
                .lineLimit(isExpanded ? nil : Self.collapsedLineLimit)
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeInOut(duration: HayReelMetrics.normalDuration), value: isExpanded)

            Button {
                withAnimation(.easeInOut(duration: HayReelMetrics.normalDuration)) {
                    isExpanded.toggle()
                }
            } label: {
                Text(isExpanded ? "Show less" : "Read more")
                    .hayScaledFont(size: 13, weight: .semibold, relativeTo: .footnote)
                    .foregroundStyle(HayReelColor.onSurface)
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? "Collapses the description" : "Shows the full description")
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Actions

/// Full-width play control with optional resume progress under the label.
struct HayReelPrimaryPillButton: View {
    let icon: String
    let title: String
    let action: () -> Void
    var fullWidth = true
    var progress: Double? = nil

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: icon).font(.body.bold())
                    Text(title).font(.body.weight(.semibold)).lineLimit(1)
                }
                .foregroundStyle(HayReelColor.background)
                if let progress, progress > 0 {
                    progressTrack(progress)
                }
            }
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .frame(minHeight: 52)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(HayReelColor.onSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func progressTrack(_ progress: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(HayReelColor.background.opacity(0.22))
                Capsule()
                    .fill(HayReelColor.background.opacity(0.85))
                    .frame(width: max(4, geometry.size.width * min(1, progress)))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

/// Secondary action: soft square tile with caption.
struct HayReelLabeledAction: View {
    let icon: String
    let label: String
    var accessibilityLabelOverride: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(HayReelColor.onSurface)
                    .frame(width: 46, height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(HayReelColor.surfaceElevated)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(HayReelColor.outline, lineWidth: 1)
                    )
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(HayReelColor.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(HayReelLabeledActionColumns.minimumCaptionScale)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabelOverride ?? label)
    }
}

/// Even row of secondary actions with a soft divider beneath.
struct HayReelLabeledActionRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 14) {
            HayReelLabeledActionLayout { content() }
                .frame(maxWidth: .infinity)
            Rectangle()
                .fill(HayReelColor.outline.opacity(0.7))
                .frame(height: 1)
        }
    }
}

enum HayReelLabeledActionColumns {
    static let minimumCaptionScale: CGFloat = 0.75

    static func count(itemCount: Int, widestItemWidth: CGFloat, availableWidth: CGFloat) -> Int {
        guard itemCount > 0 else { return 0 }
        guard availableWidth.isFinite, availableWidth > 0 else { return itemCount }
        let required = widestItemWidth * minimumCaptionScale
        var columns = itemCount
        while columns > 1, availableWidth / CGFloat(columns) < required { columns -= 1 }
        let lines = (itemCount + columns - 1) / columns
        return (itemCount + lines - 1) / lines
    }
}

struct HayReelLabeledActionLayout: Layout {
    var lineSpacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let widest = widestIdealWidth(subviews)
        let width = proposal.width ?? widest * CGFloat(subviews.count)
        let lines = lines(subviews: subviews, width: width, widest: widest)
        let height = lines.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, lines.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let widest = widestIdealWidth(subviews)
        var y = bounds.minY
        for line in lines(subviews: subviews, width: bounds.width, widest: widest) {
            let lineWidth = line.columnWidth * CGFloat(line.indices.count)
            var x = bounds.minX + (bounds.width - lineWidth) / 2
            for index in line.indices {
                subviews[index].place(
                    at: CGPoint(x: x, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: line.columnWidth, height: nil)
                )
                x += line.columnWidth
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line {
        var indices: Range<Int>
        var columnWidth: CGFloat
        var height: CGFloat
    }

    private func widestIdealWidth(_ subviews: Subviews) -> CGFloat {
        subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
    }

    private func lines(subviews: Subviews, width: CGFloat, widest: CGFloat) -> [Line] {
        let columns = HayReelLabeledActionColumns.count(
            itemCount: subviews.count,
            widestItemWidth: widest,
            availableWidth: width
        )
        let columnWidth = width / CGFloat(max(columns, 1))
        return stride(from: 0, to: subviews.count, by: max(columns, 1)).map { start in
            let indices = start..<min(start + max(columns, 1), subviews.count)
            let height = indices.map {
                subviews[$0].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
            }.max() ?? 0
            return Line(indices: indices, columnWidth: columnWidth, height: height)
        }
    }
}

// MARK: - Sections

/// Section title with optional trailing count; stacks when space is tight.
struct HayReelDetailSectionHeader: View {
    let title: String
    var trailingText: String? = nil

    var body: some View {
        Group {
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
            } else {
                HStack(alignment: .firstTextBaseline) {
                    titleText
                    Spacer(minLength: 8)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var titleText: some View {
        Text(title)
            .hayScaledFont(size: 18, weight: .bold, relativeTo: .title3)
            .foregroundStyle(HayReelColor.onSurface)
            .tracking(-0.2)
    }

    private func trailing(_ text: String) -> some View {
        Text(text)
            .hayScaledFont(size: 12, weight: .medium, relativeTo: .caption)
            .foregroundStyle(HayReelColor.secondaryText)
    }
}

/// One person in the cast rail.
struct HayReelCastEntry: Identifiable, Hashable {
    enum Portrait: Hashable {
        case tmdb(path: String?)
        case server(URL?)
    }

    let id: String
    let name: String
    let role: String?
    let portrait: Portrait
    let tmdbPersonID: Int?

    var tmdbProfilePath: String? {
        if case .tmdb(let path) = portrait { return path }
        return nil
    }
}

/// Squircle portraits with name and character beneath.
struct HayReelCastRail: View {
    let cast: [HayReelCastEntry]
    let loader: HayReelArtworkLoader
    let service: LibraryService?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(cast.prefix(24)) { member in
                    if let personID = member.tmdbPersonID, let service {
                        NavigationLink {
                            PersonDetailView(
                                personID: personID,
                                fallbackName: member.name,
                                fallbackPortrait: member.tmdbProfilePath,
                                service: service
                            )
                        } label: {
                            HayReelCastCard(member: member, loader: loader)
                        }
                        .buttonStyle(.plain)
                    } else {
                        HayReelCastCard(member: member, loader: loader)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .contentMargins(.horizontal, HayReelMetrics.safePadding, for: .scrollContent)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

private struct HayReelCastCard: View {
    let member: HayReelCastEntry
    let loader: HayReelArtworkLoader
    private let photoSize: CGFloat = 72
    @ScaledMetric(relativeTo: .caption) private var cardWidth: CGFloat = 88

    var body: some View {
        VStack(spacing: 8) {
            photo
            VStack(spacing: 2) {
                Text(member.name)
                    .hayScaledFont(size: 12, weight: .semibold, relativeTo: .caption)
                    .foregroundStyle(HayReelColor.onSurface)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center)
                if let role = member.role, !role.isEmpty {
                    Text(role)
                        .hayScaledFont(size: 11, relativeTo: .caption2)
                        .foregroundStyle(HayReelColor.secondaryText)
                        .lineLimit(1)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .frame(width: cardWidth)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var photo: some View {
        ZStack {
            HayReelColor.surfaceElevated
            switch member.portrait {
            case .tmdb(let path?):
                TMDBImageView(path: path, size: .profile, targetPixelWidth: 216, cornerRadius: 0)
            case .server(let url?):
                HayReelURLArtwork(
                    candidates: [url],
                    loader: loader,
                    targetPixelWidth: 216,
                    placeholderSymbol: "person.fill"
                )
            default:
                Image(systemName: "person.fill")
                    .font(.system(size: photoSize * 0.38))
                    .foregroundStyle(HayReelColor.secondaryText)
            }
        }
        .frame(width: photoSize, height: photoSize)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .accessibilityHidden(true)
    }
}

/// Soft card list of detail facts.
struct HayReelDetailFactsList: View {
    let facts: [HayReelDetailFact]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 8) {
            ForEach(Array(facts.enumerated()), id: \.element.label) { _, fact in
                row(fact)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(HayReelColor.surfaceElevated.opacity(0.72))
                    )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ fact: HayReelDetailFact) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                label(fact)
                value(fact)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .top, spacing: 12) {
                label(fact)
                    .frame(width: 96, alignment: .leading)
                value(fact)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func label(_ fact: HayReelDetailFact) -> some View {
        Text(fact.label)
            .hayScaledFont(size: 12, weight: .semibold, relativeTo: .caption)
            .foregroundStyle(HayReelColor.secondaryText)
    }

    private func value(_ fact: HayReelDetailFact) -> some View {
        Text(fact.value)
            .hayScaledFont(size: 14, relativeTo: .subheadline)
            .foregroundStyle(HayReelColor.onSurface)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

