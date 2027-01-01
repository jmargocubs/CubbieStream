import SwiftUI
import UIKit

// HayReel Live TV home. Near-black chrome; programme art and titles carry the color.

struct HayReelLiveTVHomeModel {
    var providers: [IPTVProvider] = []
    var selectedProviderID: UUID?
    var channelCount = 0
    var isLoading = false
    var contentState: IPTVHomeContentState = .setup
    var errorMessage: String?
    var sections: HayReelLiveTVHomeSections = .empty
    var upNext: [IPTVHomeUpNext] = []
    var categories: [String] = []
    var carouselEnabled = true

    var selectedProvider: IPTVProvider? {
        providers.first { $0.id == selectedProviderID }
    }
}

struct HayReelLiveTVHomeEPG {
    private let lookup: (IPTVChannel, Date) -> EPGProgram?

    init(_ lookup: @escaping (IPTVChannel, Date) -> EPGProgram?) {
        self.lookup = lookup
    }

    func callAsFunction(_ channel: IPTVChannel, at date: Date) -> EPGProgram? {
        lookup(channel, date)
    }

    static let none = HayReelLiveTVHomeEPG { _, _ in nil }
}

struct HayReelLiveTVHomeActions {
    var play: (IPTVChannel) -> Void = { _ in }
    var toggleFavorite: (IPTVChannel) -> Void = { _ in }
    var browse: (HayReelLiveTVBrowserFilters) -> Void = { _ in }
    var showAllCategories: () -> Void = {}
    var showGuide: () -> Void = {}
    var showSettings: () -> Void = {}
    var selectProvider: (UUID) -> Void = { _ in }
    var retry: () -> Void = {}
    var isFavorite: (IPTVChannel) -> Bool = { _ in false }
    var loadPrograms: (IPTVChannel) -> HayReelLiveTVProgramPair = { _ in
        HayReelLiveTVProgramPair(current: nil, next: nil)
    }
}

enum HayReelLiveTVHomeQuickDestination: CaseIterable, Hashable, Identifiable, Sendable {
    case guide
    case allChannels
    case favoriteChannels

    var id: Self { self }

    var title: String {
        switch self {
        case .guide: "Guide"
        case .allChannels: "All Channels"
        case .favoriteChannels: "Favorite Channels"
        }
    }

    var symbol: String {
        switch self {
        case .guide: "calendar.day.timeline.left"
        case .allChannels: "rectangle.grid.2x2"
        case .favoriteChannels: "star.fill"
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .guide: "liveTVHomeGuide"
        case .allChannels: "liveTVHomeAllChannels"
        case .favoriteChannels: "liveTVHomeFavoriteChannels"
        }
    }

    func activate(_ actions: HayReelLiveTVHomeActions) {
        switch self {
        case .guide:
            actions.showGuide()
        case .allChannels:
            actions.browse(.channels)
        case .favoriteChannels:
            actions.browse(.favorites)
        }
    }
}

enum HayReelLiveTVHomeCarouselPolicy {
    static let interval: Duration = .seconds(7)

    struct TimerKey: Hashable {
        let rotating: Bool
        let page: String?
        let ids: [String]
    }

    static func shouldRotate(
        candidateCount: Int,
        enabled: Bool,
        visible: Bool,
        interacting: Bool,
        infoPresented: Bool,
        reduceMotion: Bool,
        voiceOver: Bool
    ) -> Bool {
        candidateCount > 1
            && enabled
            && visible
            && !interacting
            && !infoPresented
            && !reduceMotion
            && !voiceOver
    }

    static func isUserScroll(_ phase: ScrollPhase) -> Bool {
        switch phase {
        case .tracking, .interacting, .decelerating:
            return true
        case .idle, .animating:
            return false
        }
    }

    /// Fewer than two ids never advance. A missing current id is treated as index 0, then advanced, and the last id wraps to the first.
    static func page(after current: String?, in ids: [String]) -> String? {
        guard ids.count >= 2 else { return nil }
        let index = current.flatMap { ids.firstIndex(of: $0) } ?? 0
        return ids[(index + 1) % ids.count]
    }

    static func selection(keeping current: String?, in ids: [String]) -> String? {
        if let current, ids.contains(current) { return current }
        return ids.first
    }
}

enum HayReelLiveTVHomeChannelInfo {
    static func summary(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum HayReelLiveTVHomeText {
    static func timeRange(_ program: EPGProgram) -> String {
        let start = program.startDate.formatted(date: .omitted, time: .shortened)
        let end = program.endDate.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }

    /// Channel name is included only when requested. Blank name or category is left out.
    static func meta(channel: IPTVChannel, program: EPGProgram, includesChannel: Bool) -> String {
        var parts: [String] = []
        if includesChannel {
            let name = channel.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { parts.append(name) }
        }
        let category = channel.category.trimmingCharacters(in: .whitespacesAndNewlines)
        if !category.isEmpty { parts.append(category) }
        parts.append(timeRange(program))
        return parts.joined(separator: " · ")
    }

    static func elapsedFraction(_ program: EPGProgram, at date: Date) -> Double {
        let duration = program.endDate.timeIntervalSince(program.startDate)
        guard duration > 0, date >= program.startDate else { return 0 }
        return min(1, date.timeIntervalSince(program.startDate) / duration)
    }

    static func accessibility(channel: IPTVChannel, program: EPGProgram?) -> String {
        let name = channel.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let program else { return "\(name), live" }
        let title = program.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return "\(name), live" }
        return "\(name), live now: \(title), \(timeRange(program))"
    }
}

struct HayReelLiveTVChannelInfo: Identifiable {
    let channel: IPTVChannel
    let programs: HayReelLiveTVProgramPair
    var highlightedProgram: EPGProgram? = nil

    var id: String { channel.id }

    var summary: String? {
        HayReelLiveTVHomeChannelInfo.summary(programs.current?.synopsis)
    }

    var hasGuide: Bool {
        programs.current != nil || programs.next != nil
    }
}

struct HayReelLiveTVHomeContent: View {
    let model: HayReelLiveTVHomeModel
    let epg: HayReelLiveTVHomeEPG
    let actions: HayReelLiveTVHomeActions
    var topRunway: CGFloat = 0

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var channelInfo: HayReelLiveTVChannelInfo?

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: HayReelMetrics.spacing) {
                Color.clear
                    .frame(height: topRunway)
                    .accessibilityHidden(true)
                if let message = visibleError {
                    errorCard(message)
                }
                stateBody
            }
            .padding(.horizontal, HayReelMetrics.padding)
            .padding(.bottom, HayReelMetrics.largePadding)
        }
        .scrollIndicators(.hidden)
        .background(HayReelColor.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sheet(item: $channelInfo) { info in
            HayReelLiveTVChannelInfoSheet(info: info, actions: actions)
                .id(info.id)
        }
    }

    private var visibleError: String? {
        HayReelLiveTVHomeChannelInfo.summary(model.errorMessage)
    }

    @ViewBuilder
    private var stateBody: some View {
        switch model.contentState {
        case .ready:
            readyRails
        case .loading:
            surfaceCard {
                ProgressView()
                    .tint(HayReelColor.onSurface)
                    .accessibilityHidden(true)
                Text("Loading channels…")
                    .font(.hayHeadline)
                    .foregroundStyle(HayReelColor.onSurface)
            }
        case .failed(let message):
            surfaceCard {
                Text("Couldn’t Load Channels")
                    .font(.hayTitle)
                    .foregroundStyle(HayReelColor.onSurface)
                Text(message)
                    .font(.hayBody)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try Again", action: actions.retry)
                    .buttonStyle(HayReelPrimaryButtonStyle())
            }
        case .setup:
            surfaceCard {
                Text("Set Up Live TV")
                    .font(.hayTitle)
                    .foregroundStyle(HayReelColor.onSurface)
                Text("Add an M3U playlist or Xtream Codes account to browse live channels.")
                    .font(.hayBody)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Add Playlist", action: actions.showSettings)
                    .buttonStyle(HayReelPrimaryButtonStyle())
            }
        case .noChannels:
            surfaceCard {
                Text("No Channels")
                    .font(.hayTitle)
                    .foregroundStyle(HayReelColor.onSurface)
                Text("Refresh your playlist to load channels.")
                    .font(.hayBody)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Refresh", action: actions.retry)
                    .buttonStyle(HayReelPrimaryButtonStyle())
            }
        }
    }

    private var readyRails: some View {
        VStack(alignment: .leading, spacing: HayReelMetrics.largePadding) {
            destinations
            heroSection
            if !model.sections.continueWatching.isEmpty {
                section(title: "Continue Watching") {
                    horizontalRail {
                        ForEach(model.sections.continueWatching, id: \.channel.id) { card in
                            HayReelLiveTVContinueCard(card: card, epg: epg) {
                                actions.play(card.channel)
                            }
                        }
                    }
                }
            }
            favoritesSection
            if !model.sections.recentlyWatched.isEmpty {
                section(title: "Recently Watched") {
                    horizontalRail {
                        ForEach(model.sections.recentlyWatched, id: \.channel.id) { card in
                            HayReelLiveTVContinueCard(card: card, epg: epg) {
                                actions.play(card.channel)
                            }
                        }
                    }
                }
            }
            if !model.upNext.isEmpty {
                section(title: "Up Next") {
                    VStack(spacing: HayReelMetrics.spacing) {
                        ForEach(model.upNext) { item in
                            upNextRow(item)
                        }
                    }
                }
            }
            if !model.categories.isEmpty {
                section(title: "Live TV Categories", viewAll: actions.showAllCategories) {
                    horizontalRail {
                        ForEach(Array(HayReelLiveTVHomeSelection.categories(from: model.categories)), id: \.self) { name in
                            categoryTile(name)
                        }
                    }
                }
            }
        }
    }

    private var destinations: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: HayReelMetrics.spacing))
            : AnyLayout(HStackLayout(alignment: .top, spacing: HayReelMetrics.spacing))
        return layout {
            ForEach(HayReelLiveTVHomeQuickDestination.allCases) { destination in
                destinationButton(destination, stacked: stacked)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live TV destinations")
    }

    private func destinationButton(_ destination: HayReelLiveTVHomeQuickDestination, stacked: Bool) -> some View {
        Button {
            destination.activate(actions)
        } label: {
            Group {
                if stacked {
                    HStack(spacing: HayReelMetrics.spacing) {
                        Image(systemName: destination.symbol)
                            .accessibilityHidden(true)
                        Text(destination.title)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    VStack(spacing: HayReelMetrics.smallPadding) {
                        Image(systemName: destination.symbol)
                            .accessibilityHidden(true)
                        Text(destination.title)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .font(.hayCaption.weight(.semibold))
            .foregroundStyle(HayReelColor.onSurface)
            .padding(HayReelMetrics.smallPadding)
            .frame(maxWidth: .infinity, minHeight: HayReelMetrics.topBarIconHitSize)
            .background(
                HayReelColor.surface,
                in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                    .stroke(HayReelColor.outline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(destination.accessibilityIdentifier)
    }

    @ViewBuilder
    private var heroSection: some View {
        if UIDevice.current.userInterfaceIdiom != .phone {
            if model.sections.featured.isEmpty {
                welcomeCard
            } else {
                HayReelLiveTVFeaturedCarousel(
                    cards: model.sections.featured,
                    enabled: model.carouselEnabled,
                    infoPresented: channelInfo != nil,
                    epg: epg,
                    actions: actions,
                    onInfo: presentChannelInfo)
            }
        }
    }

    private var welcomeCard: some View {
        surfaceCard {
            Image(systemName: "tv")
                .font(.largeTitle)
                .foregroundStyle(HayReelColor.secondaryText)
                .accessibilityHidden(true)
            Text("Live TV")
                .font(.hayTitle)
                .foregroundStyle(HayReelColor.onSurface)
            Text("Browse channels to start watching.")
                .font(.hayBody)
                .foregroundStyle(HayReelColor.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button("Browse Channels") {
                actions.browse(.channels)
            }
            .buttonStyle(HayReelPrimaryButtonStyle())
        }
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: HayReelMetrics.spacing) {
            sectionHeader(
                "Favorites",
                identifier: "liveTVHomeFavoritesHeader",
                viewAll: model.sections.lineup.isEmpty ? nil : { actions.browse(.favorites) })
            if model.sections.lineup.isEmpty {
                Button {
                    actions.browse(.channels)
                } label: {
                    Text("No favorite channels yet")
                        .font(.hayBody)
                        .foregroundStyle(HayReelColor.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(HayReelMetrics.padding)
                }
                .buttonStyle(.plain)
                .background(
                    HayReelColor.surface,
                    in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                        .stroke(HayReelColor.outline, lineWidth: 1))
            } else {
                horizontalRail {
                    ForEach(model.sections.lineup, id: \.channel.id) { card in
                        favoriteTile(card)
                    }
                }
            }
        }
    }

    private func favoriteTile(_ card: HayReelLiveTVHomeCard) -> some View {
        VStack(alignment: .leading, spacing: HayReelMetrics.smallPadding) {
            Button {
                actions.play(card.channel)
            } label: {
                VStack(alignment: .leading, spacing: HayReelMetrics.smallPadding) {
                    IPTVChannelArtwork(channel: card.channel)
                        .frame(maxWidth: .infinity)
                        .frame(height: HayReelMetrics.thumbnailCardHeight)
                    Text(card.channel.name)
                        .font(.hayCaption.weight(.semibold))
                        .foregroundStyle(HayReelColor.onSurface)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(card.channel.name)")

            Button {
                actions.toggleFavorite(card.channel)
            } label: {
                Label("Remove", systemImage: "star.slash")
                    .font(.haySmall)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: HayReelMetrics.topBarIconHitSize, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove Favorite")
        }
        .padding(HayReelMetrics.smallPadding)
        .frame(width: HayReelMetrics.posterCardWidth, alignment: .leading)
        .background(
            HayReelColor.surface,
            in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1))
    }

    private func upNextRow(_ item: IPTVHomeUpNext) -> some View {
        HStack(alignment: .center, spacing: HayReelMetrics.spacing) {
            IPTVChannelArtwork(channel: item.channel)
                .frame(width: HayReelMetrics.thumbnailCardHeight, height: HayReelMetrics.thumbnailCardHeight)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.program.title)
                    .font(.haySubheadline)
                    .foregroundStyle(HayReelColor.onSurface)
                    .lineLimit(2)
                Text(item.channel.name)
                    .font(.hayCaption)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .lineLimit(1)
                Text(item.program.startDate.formatted(date: .omitted, time: .shortened))
                    .font(.hayCaption)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(upNextLabel(item))

            favoriteButton(item.channel)
            playButton(item.channel)
        }
        .padding(HayReelMetrics.smallPadding)
        .background(
            HayReelColor.surface,
            in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1))
    }

    private func upNextLabel(_ item: IPTVHomeUpNext) -> String {
        let caption = HayReelLiveTVPresentation.upNextCaption(
            title: item.program.title,
            start: item.program.startDate)
        if let caption {
            return "\(caption), \(item.channel.name)"
        }
        return "\(item.program.title), \(item.channel.name)"
    }

    private func categoryTile(_ name: String) -> some View {
        Button {
            actions.browse(.category(name))
        } label: {
            VStack(spacing: HayReelMetrics.smallPadding) {
                Image(systemName: HayReelLiveTVCategorySymbol.symbol(for: name))
                    .font(.title3)
                    .foregroundStyle(HayReelColor.onSurface)
                    .accessibilityHidden(true)
                Text(name)
                    .font(.hayCaption)
                    .foregroundStyle(HayReelColor.onSurface)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .padding(HayReelMetrics.smallPadding)
            .frame(width: HayReelMetrics.posterCardWidth, height: HayReelMetrics.posterCardWidth)
            .background(
                HayReelColor.surface,
                in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                    .stroke(HayReelColor.outline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func favoriteButton(_ channel: IPTVChannel) -> some View {
        let favorite = actions.isFavorite(channel)
        return Button {
            actions.toggleFavorite(channel)
        } label: {
            Image(systemName: favorite ? "star.fill" : "star")
                .font(.body)
                .foregroundStyle(HayReelColor.onSurface)
                .frame(width: HayReelMetrics.topBarIconHitSize, height: HayReelMetrics.topBarIconHitSize)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(favorite ? "Remove Favorite" : "Add Favorite")
    }

    private func playButton(_ channel: IPTVChannel) -> some View {
        Button {
            actions.play(channel)
        } label: {
            Image(systemName: "play.fill")
                .font(.body)
                .foregroundStyle(HayReelColor.onSurface)
                .frame(width: HayReelMetrics.topBarIconHitSize, height: HayReelMetrics.topBarIconHitSize)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(channel.name)")
    }

    private func presentChannelInfo(_ channel: IPTVChannel) {
        channelInfo = HayReelLiveTVChannelInfo(
            channel: channel,
            programs: actions.loadPrograms(channel))
    }

    private func errorCard(_ message: String) -> some View {
        Text(message)
            .font(.hayBody)
            .foregroundStyle(HayReelColor.error)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(HayReelMetrics.padding)
            .background(
                HayReelColor.surface,
                in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                    .stroke(HayReelColor.outline, lineWidth: 1))
    }

    private func surfaceCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: HayReelMetrics.spacing) {
            content()
        }
        .padding(HayReelMetrics.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            HayReelColor.surface,
            in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                .stroke(HayReelColor.outline, lineWidth: 1))
    }

    private func section<Content: View>(
        title: String,
        viewAll: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: HayReelMetrics.spacing) {
            sectionHeader(title, viewAll: viewAll)
            content()
        }
    }

    private func sectionHeader(
        _ title: String,
        identifier: String? = nil,
        viewAll: (() -> Void)? = nil
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: HayReelMetrics.spacing) {
            Text(title)
                .font(.hayHeadline)
                .foregroundStyle(HayReelColor.onSurface)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: HayReelMetrics.spacing)
            if let viewAll {
                Button(action: viewAll) {
                    Text("View All")
                        .font(.hayCaption.weight(.semibold))
                        .foregroundStyle(HayReelColor.secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .modifier(HayReelLiveTVIdentifier(identifier))
    }

    private func horizontalRail<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: HayReelMetrics.spacing) {
                content()
            }
        }
        .scrollIndicators(.hidden)
    }
}

private struct HayReelLiveTVIdentifier: ViewModifier {
    let identifier: String?

    init(_ identifier: String?) {
        self.identifier = identifier
    }

    @ViewBuilder func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

private struct HayReelLiveTVFeaturedCarousel: View {
    let cards: [HayReelLiveTVHomeCard]
    let enabled: Bool
    let infoPresented: Bool
    let epg: HayReelLiveTVHomeEPG
    let actions: HayReelLiveTVHomeActions
    let onInfo: (IPTVChannel) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var page: String?
    @State private var visible = false
    @State private var interacting = false

    private var ids: [String] { cards.map(\.channel.id) }

    private var displayedPage: String? {
        HayReelLiveTVHomeCarouselPolicy.selection(keeping: page, in: ids)
    }

    private var rotating: Bool {
        HayReelLiveTVHomeCarouselPolicy.shouldRotate(
            candidateCount: ids.count,
            enabled: enabled,
            visible: visible,
            interacting: interacting,
            infoPresented: infoPresented,
            reduceMotion: reduceMotion,
            voiceOver: voiceOver)
    }

    private var timerKey: HayReelLiveTVHomeCarouselPolicy.TimerKey {
        HayReelLiveTVHomeCarouselPolicy.TimerKey(rotating: rotating, page: page, ids: ids)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HayReelMetrics.spacing) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(cards, id: \.channel.id) { card in
                        heroCard(card)
                            .containerRelativeFrame(.horizontal)
                            .id(card.channel.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onScrollPhaseChange { _, phase in
                interacting = HayReelLiveTVHomeCarouselPolicy.isUserScroll(phase)
            }

            if ids.count > 1 {
                pageDots
            }
        }
        .onAppear {
            visible = true
            page = HayReelLiveTVHomeCarouselPolicy.selection(keeping: page, in: ids)
        }
        .onDisappear { visible = false }
        .onScrollVisibilityChange { visible = $0 }
        .onChange(of: ids) { _, newIDs in
            page = HayReelLiveTVHomeCarouselPolicy.selection(keeping: page, in: newIDs)
        }
        .task(id: timerKey) {
            await runTimer(timerKey)
        }
    }

    private var pageDots: some View {
        HStack(spacing: HayReelMetrics.smallPadding) {
            ForEach(Array(ids.enumerated()), id: \.offset) { index, id in
                let selected = displayedPage == id
                Button {
                    withAnimation(HayReelMetrics.Motion.allowed(reduceMotion, HayReelMetrics.Motion.selection)) {
                        page = id
                    }
                } label: {
                    Circle()
                        .fill(selected ? HayReelColor.onSurface : HayReelColor.outline)
                        .frame(width: HayReelMetrics.smallPadding, height: HayReelMetrics.smallPadding)
                        .frame(minWidth: HayReelMetrics.topBarIconHitSize, minHeight: HayReelMetrics.topBarIconHitSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Featured channel \(index + 1)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func heroCard(_ card: HayReelLiveTVHomeCard) -> some View {
        let ratio = HayReelMetrics.thumbnailCardWidth / HayReelMetrics.thumbnailCardHeight
        return Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                TimelineView(.everyMinute) { context in
                    heroBody(card, at: context.date)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                    .stroke(HayReelColor.outline, lineWidth: 1))
            .padding(.vertical, 1)
    }

    private func heroBody(_ card: HayReelLiveTVHomeCard, at date: Date) -> some View {
        let program = epg(card.channel, at: date)
        return ZStack(alignment: .bottomLeading) {
            HayReelLiveTVWideArtwork(url: card.artworkURL, channel: card.channel)
            LinearGradient(
                colors: [HayReelColor.background.opacity(0.05), HayReelColor.background.opacity(0.9)],
                startPoint: .center,
                endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: HayReelMetrics.smallPadding) {
                VStack(alignment: .leading, spacing: HayReelMetrics.smallPadding) {
                    Text(card.channel.name)
                        .font(.hayTitle)
                        .foregroundStyle(HayReelColor.onSurface)
                        .lineLimit(2)
                    if let program {
                        Text(HayReelLiveTVPresentation.nowCaption(
                            title: program.title,
                            remaining: HayReelLiveTVPresentation.remainingText(end: program.endDate, at: date)))
                            .font(.haySubheadline)
                            .foregroundStyle(HayReelColor.secondaryText)
                            .lineLimit(3)
                        Text(HayReelLiveTVHomeText.meta(channel: card.channel, program: program, includesChannel: false))
                            .font(.hayCaption)
                            .foregroundStyle(HayReelColor.secondaryText)
                            .lineLimit(1)
                        HayReelProgressBar(value: HayReelLiveTVHomeText.elapsedFraction(program, at: date))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(HayReelLiveTVHomeText.accessibility(channel: card.channel, program: program))
                HStack(spacing: HayReelMetrics.spacing) {
                    Button {
                        actions.play(card.channel)
                    } label: {
                        Label("Watch", systemImage: "play.fill")
                    }
                    .buttonStyle(HayReelPrimaryButtonStyle())
                    Button {
                        onInfo(card.channel)
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.title3)
                            .foregroundStyle(HayReelColor.onSurface)
                            .frame(width: HayReelMetrics.topBarIconHitSize, height: HayReelMetrics.topBarIconHitSize)
                            .background(HayReelColor.surface, in: Circle())
                            .overlay(Circle().stroke(HayReelColor.outline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Channel information")
                }
            }
            .padding(HayReelMetrics.padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .accessibilityElement(children: .contain)
    }

    private func runTimer(_ key: HayReelLiveTVHomeCarouselPolicy.TimerKey) async {
        guard key.rotating else { return }
        if key.page == nil {
            page = HayReelLiveTVHomeCarouselPolicy.selection(keeping: nil, in: key.ids)
            return
        }
        do {
            try await Task.sleep(for: HayReelLiveTVHomeCarouselPolicy.interval)
        } catch {
            return
        }
        guard !Task.isCancelled else { return }
        guard let next = HayReelLiveTVHomeCarouselPolicy.page(after: key.page, in: key.ids) else { return }
        withAnimation(HayReelMetrics.Motion.allowed(reduceMotion, HayReelMetrics.Motion.standard)) {
            page = next
        }
    }
}

struct HayReelLiveTVContinueCard: View {
    let card: HayReelLiveTVHomeCard
    let epg: HayReelLiveTVHomeEPG
    let play: () -> Void

    init(card: HayReelLiveTVHomeCard, epg: HayReelLiveTVHomeEPG, play: @escaping () -> Void) {
        self.card = card
        self.epg = epg
        self.play = play
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let program = epg(card.channel, at: context.date)
            Button(action: play) {
                VStack(alignment: .leading, spacing: HayReelMetrics.smallPadding) {
                    HayReelLiveTVWideArtwork(url: card.artworkURL, channel: card.channel)
                        .frame(width: HayReelMetrics.thumbnailCardWidth, height: HayReelMetrics.thumbnailCardHeight)
                        .clipShape(RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
                    Text(card.channel.name)
                        .font(.hayCaption.weight(.semibold))
                        .foregroundStyle(HayReelColor.onSurface)
                        .lineLimit(1)
                        .frame(width: HayReelMetrics.thumbnailCardWidth, alignment: .leading)
                    Text(programTitle(program))
                        .font(.haySmall)
                        .foregroundStyle(HayReelColor.secondaryText)
                        .lineLimit(2)
                        .frame(width: HayReelMetrics.thumbnailCardWidth, alignment: .leading)
                    if let program {
                        let meta = HayReelLiveTVHomeText.meta(
                            channel: card.channel, program: program, includesChannel: false)
                        if !meta.isEmpty {
                            Text(meta)
                                .font(.haySmall)
                                .foregroundStyle(HayReelColor.secondaryText)
                                .lineLimit(1)
                                .frame(width: HayReelMetrics.thumbnailCardWidth, alignment: .leading)
                        }
                        HayReelProgressBar(value: HayReelLiveTVHomeText.elapsedFraction(program, at: context.date))
                            .frame(width: HayReelMetrics.thumbnailCardWidth)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(HayReelLiveTVHomeText.accessibility(channel: card.channel, program: program))
        }
    }

    private func programTitle(_ program: EPGProgram?) -> String {
        let title = program?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? "Live" : title
    }
}

private struct HayReelLiveTVWideArtwork: View {
    let url: URL?
    let channel: IPTVChannel

    var body: some View {
        ZStack {
            HayReelColor.surface
            if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        logo
                    }
                }
            } else {
                logo
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .accessibilityHidden(true)
    }

    private var logo: some View {
        IPTVChannelArtwork(channel: channel)
            .frame(width: HayReelMetrics.posterCardWidth, height: HayReelMetrics.thumbnailCardHeight)
    }
}

struct HayReelLiveTVChannelInfoSheet: View {
    let info: HayReelLiveTVChannelInfo
    let actions: HayReelLiveTVHomeActions
    @State private var favorite: Bool

    init(info: HayReelLiveTVChannelInfo, actions: HayReelLiveTVHomeActions) {
        self.info = info
        self.actions = actions
        _favorite = State(initialValue: actions.isFavorite(info.channel))
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: HayReelMetrics.spacing) {
                    header
                    if let current = info.programs.current {
                        nowBlock(current, at: context.date)
                    } else if !info.hasGuide {
                        Text("Guide information is not available for this channel.")
                            .font(.hayBody)
                            .foregroundStyle(HayReelColor.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let next = info.programs.next {
                        caption(HayReelLiveTVPresentation.upNextCaption(for: next))
                    }
                    if showsThen {
                        caption(HayReelLiveTVPresentation.thenCaption(for: info.highlightedProgram))
                    }
                    Button {
                        actions.play(info.channel)
                    } label: {
                        Label("Watch", systemImage: "play.fill")
                    }
                    .buttonStyle(HayReelPrimaryButtonStyle())
                }
                .padding(HayReelMetrics.padding)
                .padding(.bottom, HayReelMetrics.largePadding)
            }
            .scrollIndicators(.hidden)
        }
        .background(HayReelColor.background)
        .preferredColorScheme(.dark)
        .haySheetChrome()
    }

    private var showsThen: Bool {
        guard let highlighted = info.highlightedProgram else { return false }
        return highlighted.id != info.programs.current?.id && highlighted.id != info.programs.next?.id
    }

    private var header: some View {
        HStack(alignment: .center, spacing: HayReelMetrics.spacing) {
            IPTVChannelArtwork(channel: info.channel)
                .frame(width: HayReelMetrics.posterCardWidth, height: HayReelMetrics.thumbnailCardHeight)
            VStack(alignment: .leading, spacing: 4) {
                Text(info.channel.name)
                    .font(.hayTitle)
                    .foregroundStyle(HayReelColor.onSurface)
                    .fixedSize(horizontal: false, vertical: true)
                if let number = info.channel.number?.trimmingCharacters(in: .whitespacesAndNewlines), !number.isEmpty {
                    Text(number)
                        .font(.hayCaption)
                        .foregroundStyle(HayReelColor.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                actions.toggleFavorite(info.channel)
                favorite.toggle()
            } label: {
                Image(systemName: favorite ? "star.fill" : "star")
                    .font(.body)
                    .foregroundStyle(HayReelColor.onSurface)
                    .frame(width: HayReelMetrics.topBarIconHitSize, height: HayReelMetrics.topBarIconHitSize)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favorite ? "Remove Favorite" : "Add Favorite")
        }
    }

    private func nowBlock(_ program: EPGProgram, at date: Date) -> some View {
        VStack(alignment: .leading, spacing: HayReelMetrics.smallPadding) {
            Text(HayReelLiveTVPresentation.nowCaption(
                title: program.title,
                remaining: HayReelLiveTVPresentation.remainingText(end: program.endDate, at: date)))
                .font(.haySubheadline)
                .foregroundStyle(HayReelColor.onSurface)
                .fixedSize(horizontal: false, vertical: true)
            Text(HayReelLiveTVHomeText.meta(channel: info.channel, program: program, includesChannel: false))
                .font(.hayCaption)
                .foregroundStyle(HayReelColor.secondaryText)
            HayReelProgressBar(value: HayReelLiveTVHomeText.elapsedFraction(program, at: date))
            if let summary = info.summary {
                Text(summary)
                    .font(.hayBody)
                    .foregroundStyle(HayReelColor.onSurface)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func caption(_ text: String?) -> some View {
        if let text, !text.isEmpty {
            Text(text)
                .font(.haySubheadline)
                .foregroundStyle(HayReelColor.onSurface)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
