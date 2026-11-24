import SwiftUI
import UIKit

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Donor: jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca
//   iosApp/iosApp/Screens/Detail/Phone/PhoneDetailHero.swift      (PhoneDetailPageSurface blurred backdrop,
//       PhoneDetailParallaxArtwork, compact header: artwork 1.18×width clamped 430–540, top scrim, centred
//       title/logo, facts text, actions, overview, credit line; PhoneDetailOverview 3-line + MORE pill;
//       PhoneHeroTitle heavy title + uppercase subtitle)
//   iosApp/iosApp/Screens/Detail/Phone/PhoneDetailActions.swift   (PhonePrimaryPillButton)
//   iosApp/iosApp/Screens/Detail/Phone/PhoneDetailActionRow.swift (PhoneLabeledAction, PhoneLabeledActionRow,
//       PhoneLabeledActionColumns, PhoneLabeledActionLayout)
//   iosApp/iosApp/Screens/Detail/Phone/PhoneSectionHeader.swift
//   iosApp/iosApp/Screens/Detail/Phone/PhoneCastRail.swift       (round 76pt portraits, 96pt cards)
//   iosApp/iosApp/Screens/Detail/Phone/PhoneDetailFactsSection.swift
// Modified for Kyro X (2026-11-23): Silo's thumbhash AsyncImageView → `SiloItemArtwork` /
// `SiloURLArtwork`; tint sampling, film grain, split/iPad/Mac layouts, ratings providers, advisory badges,
// title-art preference, watch-party, downloads and personal-state actions are not ported. The action row
// only carries actions Kyro X can perform.

// MARK: - Scroll space

enum SiloDetailScroll {
    static let name = "kyrox-silo-detail-scroll"

    /// Compact hero artwork height for a page width (Silo: 1.18 × width, 430…540).
    static func heroHeight(width: CGFloat) -> CGFloat {
        let width = width > 0 ? width : 390
        return min(max(width * 1.18, 430), 540)
    }
}

// MARK: - Page surface

/// A heavily blurred, saturated copy of the artwork fixed behind the page, so the colour field
/// stays as the sharp hero scrolls away.
struct SiloDetailPageSurface<Artwork: View>: View {
    @ViewBuilder let artwork: () -> Artwork
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            Color.black
            if !reduceTransparency {
                GeometryReader { geometry in
                    artwork()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .scaleEffect(1.18)
                        .saturation(1.28)
                        .brightness(-0.10)
                        .blur(radius: 46, opaque: true)
                        .clipped()
                }
                Color.black.opacity(0.42)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Hero

struct SiloDetailHero<Artwork: View, Actions: View, BelowOverview: View>: View {
    let title: String
    var logo: (urls: [URL], loader: SiloArtworkLoader)? = nil
    var eyebrow: String? = nil
    let metadata: [String]
    var overview: String? = nil
    var creditText: String? = nil
    let width: CGFloat
    @ViewBuilder let artwork: () -> Artwork
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let belowOverview: () -> BelowOverview

    @State private var showFullOverview = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var artworkHeight: CGFloat { SiloDetailScroll.heroHeight(width: width) }

    var body: some View {
        VStack(spacing: 0) {
            compactArtwork
            VStack(spacing: 16) {
                if !metadata.isEmpty { metadataText }
                actions().padding(.top, 2)
                if let overview, !overview.isEmpty {
                    SiloDetailOverview(text: overview, isExpanded: $showFullOverview)
                }
                if let creditText, !creditText.isEmpty {
                    Text(creditText)
                        .siloScaledFont(size: 13, weight: .medium, relativeTo: .footnote)
                        .foregroundStyle(SiloColor.onSurface.opacity(0.58))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                belowOverview()
            }
            .padding(.horizontal, SiloMetrics.safePadding)
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
    }

    private var compactArtwork: some View {
        ZStack(alignment: .bottom) {
            parallaxArtwork
            LinearGradient(colors: [Color.black.opacity(0.34), .clear], startPoint: .top, endPoint: .center)
                .allowsHitTesting(false)
            VStack(spacing: 6) {
                if let eyebrow, !eyebrow.isEmpty {
                    Text(eyebrow.uppercased())
                        .siloScaledFont(size: 11, weight: .bold, relativeTo: .caption2)
                        .tracking(1.2)
                        .foregroundStyle(SiloColor.onSurface.opacity(0.75))
                        .lineLimit(1)
                }
                titleBlock
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 6)
        }
        .frame(height: artworkHeight)
        .clipped()
        .accessibilityElement(children: .contain)
    }

    /// Artwork drifts at about half the scroll speed and dims as it leaves.
    private var parallaxArtwork: some View {
        let parallax = !reduceMotion
        return ZStack {
            artwork()
                .frame(width: width, height: artworkHeight)
                .clipped()
                .visualEffect { content, proxy in
                    let minY = proxy.frame(in: .named(SiloDetailScroll.name)).minY
                    let offset = min(max(0, -minY), 540)
                    return content.offset(y: parallax ? offset * 0.52 : 0)
                }
            Color.black
                .visualEffect { content, proxy in
                    let minY = proxy.frame(in: .named(SiloDetailScroll.name)).minY
                    let offset = min(max(0, -minY), 540)
                    return content.opacity(parallax ? 0.30 * min(max(offset / 360, 0), 1) : 0)
                }
                .allowsHitTesting(false)
        }
        .frame(height: artworkHeight)
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.72),
                                     .init(color: .black.opacity(0.76), location: 0.84),
                                     .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .accessibilityHidden(true)
    }

    @ViewBuilder private var titleBlock: some View {
        if let logo, !logo.urls.isEmpty {
            SiloLogoTitle(urls: logo.urls, loader: logo.loader, title: title,
                          height: min(max(artworkHeight * 0.24, 104), 138))
        } else {
            SiloHeroTitle(title: title)
        }
    }

    private var metadataText: some View {
        Text(metadata.joined(separator: "  ·  "))
            .siloScaledFont(size: 14, weight: .medium, relativeTo: .subheadline)
            .foregroundStyle(SiloColor.onSurface.opacity(0.84))
            .multilineTextAlignment(.center)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }
}

/// Heavy centred title, split into a primary line and an uppercase subtitle at ": " / " — ".
struct SiloHeroTitle: View {
    let title: String

    var body: some View {
        let parts = SiloDetailPresentation.splitTitle(title)
        VStack(spacing: 4) {
            Text(parts.primary)
                .siloScaledFont(size: 32, weight: .heavy, relativeTo: .largeTitle)
                .foregroundStyle(SiloColor.onSurface)
                .lineLimit(2).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .shadow(color: .black.opacity(0.5), radius: 8)
            if let subtitle = parts.subtitle {
                Text(subtitle.uppercased())
                    .siloScaledFont(size: 13, weight: .heavy, relativeTo: .footnote)
                    .tracking(1.2)
                    .foregroundStyle(SiloColor.onSurface.opacity(0.80))
                    .lineLimit(2).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The title's logo art when the provider has one; the text title until (and unless) it loads.
struct SiloLogoTitle: View {
    let urls: [URL]
    let loader: SiloArtworkLoader
    let title: String
    let height: CGFloat
    @State private var image: UIImage?
    @State private var loadedKey: ArtworkRequestKey?

    var body: some View {
        let keys = urls.compactMap { loader.key(at: $0, width: 900) }
        let retained = loadedKey.flatMap { keys.contains($0) ? image : nil }
        let shown = retained ?? keys.lazy.compactMap { ArtworkDecoding.cachedImage(for: $0) }.first
        Group {
            if let image = shown {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity).frame(height: height)
                    .shadow(color: .black.opacity(0.4), radius: 10)
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(.isHeader)
                    .transition(.opacity)
            } else {
                SiloHeroTitle(title: title)
            }
        }
        .task(id: keys) {
            for key in keys {
                if key == loadedKey, image != nil { return }
                let loaded = await loader.image(for: key)
                guard !Task.isCancelled else { return }
                if let loaded {
                    withAnimation(.easeOut(duration: SiloMetrics.slowDuration)) { image = loaded; loadedKey = key }
                    return
                }
            }
        }
    }
}

// MARK: - Overview

/// The overview, three lines until tapped; when text is hidden the last line fades out before a
/// MORE pill, so the pill never sits on top of words.
struct SiloDetailOverview: View {
    let text: String
    @Binding var isExpanded: Bool

    private static let collapsedLineLimit = 3
    private static let lineSpacing: CGFloat = 3
    private static let pillGap: CGFloat = 4

    @ScaledMetric(relativeTo: .subheadline) private var fadeWidth: CGFloat = 32
    @State private var collapsedHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0
    @State private var pillWidth: CGFloat = 0

    var body: some View {
        styledText
            .lineLimit(isExpanded ? nil : Self.collapsedLineLimit)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { collapsedHeight = $0 }
            .background {
                styledText.fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                    .hidden()
            }
            .mask { visibleTextMask }
            .overlay(alignment: .bottomTrailing) {
                if isTruncated {
                    morePill
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pillWidth = $0 }
                        .frame(height: lastLineHeight)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: SiloMetrics.normalDuration)) { isExpanded.toggle() }
            }
            .accessibilityElement(children: .combine)
            .accessibilityHint(isTruncated ? "Shows the full description" : "")
    }

    private var styledText: some View {
        Text(text)
            .siloScaledFont(size: 15, relativeTo: .subheadline)
            .foregroundStyle(SiloColor.onSurface.opacity(0.80))
            .lineSpacing(Self.lineSpacing)
            .multilineTextAlignment(.leading)
    }

    private var isTruncated: Bool { !isExpanded && fullHeight > collapsedHeight + 1 }

    private var lastLineHeight: CGFloat {
        let lines = CGFloat(Self.collapsedLineLimit)
        return max((collapsedHeight - Self.lineSpacing * (lines - 1)) / lines, 0)
    }

    @ViewBuilder private var visibleTextMask: some View {
        if isTruncated {
            VStack(spacing: 0) {
                Color.black
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: fadeWidth)
                    Color.clear.frame(width: pillWidth + Self.pillGap)
                }
                .frame(height: lastLineHeight + Self.lineSpacing / 2)
            }
        } else {
            Color.black
        }
    }

    private var morePill: some View {
        Button {
            withAnimation(.easeInOut(duration: SiloMetrics.normalDuration)) { isExpanded = true }
        } label: {
            Text("MORE")
                .siloScaledFont(size: 10, weight: .heavy, relativeTo: .caption2)
                .tracking(0.6)
                .foregroundStyle(SiloColor.onSurface)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color.black.opacity(0.54)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Actions

/// Solid-white capsule play button with an optional resume track along its bottom.
struct SiloPrimaryPillButton: View {
    let icon: String
    let title: String
    let action: () -> Void
    var fullWidth = true
    var progress: Double? = nil

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.body.bold())
                Text(title).font(.body.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(.black)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .padding(.horizontal, 24).padding(.vertical, 12)
            .frame(minHeight: 52)
            .background {
                ZStack {
                    Capsule().fill(Color.white)
                    if let progress, progress > 0 { progressTrack(progress) }
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func progressTrack(_ progress: Double) -> some View {
        GeometryReader { geometry in
            let width = max(0, geometry.size.width - 48)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.14))
                Capsule().fill(Color.black.opacity(0.78)).frame(width: max(4, width * min(1, progress)))
            }
            .frame(width: width, height: 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 6)
        }
        .accessibilityHidden(true)
    }
}

/// One named secondary action: a filled circle over a caption.
struct SiloLabeledAction: View {
    let icon: String
    let label: String
    var accessibilityLabelOverride: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(SiloColor.onSurface)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(Color.white.opacity(0.10)))
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(SiloColor.onSurface.opacity(0.6))
                    .lineLimit(1)
                    .minimumScaleFactor(SiloLabeledActionColumns.minimumCaptionScale)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabelOverride ?? label)
    }
}

/// Evenly distributes the named actions and rules them off from the overview below.
struct SiloLabeledActionRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 12) {
            SiloLabeledActionLayout { content() }.frame(maxWidth: .infinity)
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
        }
    }
}

enum SiloLabeledActionColumns {
    static let minimumCaptionScale: CGFloat = 0.8

    /// Every action on one line while the widest fits its share; otherwise the fewest balanced lines.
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

struct SiloLabeledActionLayout: Layout {
    var lineSpacing: CGFloat = 10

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
                subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                      proposal: ProposedViewSize(width: line.columnWidth, height: nil))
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
        let columns = SiloLabeledActionColumns.count(itemCount: subviews.count, widestItemWidth: widest,
                                                     availableWidth: width)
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

/// Section title with a trailing count that drops under the title when they do not fit together.
struct SiloDetailSectionHeader: View {
    let title: String
    var trailingText: String? = nil

    var body: some View {
        Group {
            if let trailingText, !trailingText.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) { titleText; Spacer(minLength: 8); trailing(trailingText) }
                    VStack(alignment: .leading, spacing: 4) { titleText; trailing(trailingText) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(alignment: .firstTextBaseline) { titleText; Spacer(minLength: 8) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var titleText: some View {
        Text(title).siloScaledFont(size: 22, weight: .semibold, relativeTo: .title2).foregroundStyle(SiloColor.onSurface)
    }

    private func trailing(_ text: String) -> some View {
        Text(text).siloScaledFont(size: 13, weight: .medium, relativeTo: .footnote).foregroundStyle(SiloColor.secondaryText)
    }
}

/// One person in the cast rail, from TMDB or from the provider.
struct SiloCastEntry: Identifiable, Hashable {
    enum Portrait: Hashable {
        case tmdb(path: String?)
        case server(URL?)
    }
    let id: String
    let name: String
    let role: String?
    let portrait: Portrait
    /// TMDB person ID, when the person page can be opened.
    let tmdbPersonID: Int?

    var tmdbProfilePath: String? {
        if case .tmdb(let path) = portrait { return path }
        return nil
    }
}

/// Round portraits with the name and character beneath.
struct SiloCastRail: View {
    let cast: [SiloCastEntry]
    let loader: SiloArtworkLoader
    let service: LibraryService?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(cast.prefix(24)) { member in
                    if let personID = member.tmdbPersonID, let service {
                        NavigationLink {
                            PersonDetailView(personID: personID, fallbackName: member.name,
                                             fallbackPortrait: member.tmdbProfilePath,
                                             service: service)
                        } label: { SiloCastCard(member: member, loader: loader) }
                        .buttonStyle(.plain)
                    } else {
                        SiloCastCard(member: member, loader: loader)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .contentMargins(.horizontal, SiloMetrics.safePadding, for: .scrollContent)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

private struct SiloCastCard: View {
    let member: SiloCastEntry
    let loader: SiloArtworkLoader
    private let photoSize: CGFloat = 76
    @ScaledMetric(relativeTo: .caption) private var cardWidth: CGFloat = 96

    var body: some View {
        VStack(spacing: 8) {
            photo
            VStack(spacing: 2) {
                Text(member.name)
                    .siloScaledFont(size: 12, weight: .semibold, relativeTo: .caption)
                    .foregroundStyle(SiloColor.onSurface)
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
                if let role = member.role, !role.isEmpty {
                    Text(role).siloScaledFont(size: 11, relativeTo: .caption2)
                        .foregroundStyle(SiloColor.secondaryText).lineLimit(1).multilineTextAlignment(.center)
                }
            }
        }
        .frame(width: cardWidth)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var photo: some View {
        ZStack {
            SiloColor.surfaceElevated
            switch member.portrait {
            case .tmdb(let path?):
                TMDBImageView(path: path, size: .profile, targetPixelWidth: 228, cornerRadius: 0)
            case .server(let url?):
                SiloURLArtwork(candidates: [url], loader: loader, targetPixelWidth: 228, placeholderSymbol: "person.fill")
            default:
                Image(systemName: "person.fill").font(.system(size: photoSize * 0.4)).foregroundStyle(SiloColor.secondaryText)
            }
        }
        .frame(width: photoSize, height: photoSize)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.10), lineWidth: 1))
        .accessibilityHidden(true)
    }
}

/// "Details" key/value list with hairline dividers.
struct SiloDetailFactsList: View {
    let facts: [SiloDetailFact]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption2) private var labelWidth: CGFloat = 100

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(facts.enumerated()), id: \.element.label) { index, fact in
                if index > 0 { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
                row(fact).padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ fact: SiloDetailFact) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) { label(fact); value(fact) }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .top, spacing: 16) {
                label(fact).frame(width: labelWidth, alignment: .leading)
                value(fact)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func label(_ fact: SiloDetailFact) -> some View {
        Text(fact.label.uppercased())
            .siloScaledFont(size: 11, weight: .bold, relativeTo: .caption2)
            .tracking(1.2)
            .foregroundStyle(SiloColor.onSurface.opacity(0.5))
    }

    private func value(_ fact: SiloDetailFact) -> some View {
        Text(fact.value).siloScaledFont(size: 14, relativeTo: .subheadline)
            .foregroundStyle(SiloColor.onSurface)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
