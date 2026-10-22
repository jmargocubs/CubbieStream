import SwiftUI
import UIKit

/// Full-bleed cinematic carousel for the Home tab. It reuses the existing
/// artwork cache, playback coordinator, and detail navigation, and derives its
/// titles from the discovery data the library already loads.
struct FeaturedCarousel: View {
    let items: [MediaItem]
    let service: LibraryService
    /// Full hero size, including the area behind the status bar (`HomeHeroLayout`).
    var width: CGFloat = 390
    var height: CGFloat = 560
    var isActive = true
    /// Home owns the one navigation destination; the carousel only reports what was chosen.
    let onSelect: (HomeSelection) -> Void

    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var position: String?
    @State private var isDragging = false
    @State private var isPressing = false
    @State private var isVisible = true
    @State private var isPreparing = false
    @State private var playbackError: String?

    private var currentIndex: Int {
        guard let position, let index = items.firstIndex(where: { $0.id == position }) else { return 0 }
        return index
    }

    private var autoAdvanceEnabled: Bool {
        FeaturedAutoAdvance.isEnabled(itemCount: items.count, reduceMotion: reduceMotion,
                                       isVisible: isVisible && isActive,
                                       isInteracting: isDragging || isPressing,
                                       isAppActive: scenePhase == .active)
    }

    @Environment(\.displayScale) private var displayScale

    /// The exact decode width the visible backdrop requests, so a prefetch fills the same cache entry.
    private var backdropPixelWidth: CGFloat {
        TMDBImage.renderedPixelWidth(width: width, height: height, scale: displayScale)
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(items) { item in
                    let hasNextUp = service.nextUpEpisode(for: item) != nil
                    FeaturedPage(
                        item: item,
                        service: service,
                        height: height,
                        loadsArtwork: isActive && currentIndex < items.count && item.id == items[currentIndex].id,
                        isPreparing: isPreparing,
                        primaryAction: FeaturedTitleSelector.primaryAction(for: item, hasNextUp: hasNextUp),
                        onPlay: { startFeaturedPlayback(item) },
                        onDetails: { onSelect(.library(item)) },
                        onPressChange: { pressed in isPressing = pressed }
                    )
                    .containerRelativeFrame(.horizontal)
                    .id(item.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $position)
        .scrollIndicators(.hidden)
        .frame(height: height)
        .onScrollPhaseChange { _, phase in isDragging = phase.isScrolling }
        // Page dots and errors sit just above the row that overlaps the hero's faded edge.
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if let playbackError {
                    Text(playbackError)
                        .font(.caption).foregroundStyle(KyroTheme.textPrimary)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(.red.opacity(0.7), in: Capsule())
                        .padding(.horizontal, 24)
                }
                if items.count > 1 { pageDots }
            }
            .padding(.bottom, HomeHeroLayout.indicatorBottomInset)
        }
        .onAppear {
            isVisible = true
            if position == nil { position = items.first?.id }
            ArtworkPrefetch.prefetch(
                items: items, around: currentIndex, service: service,
                wide: true, targetPixelWidth: backdropPixelWidth, ahead: 1, behind: 0)
        }
        .onChange(of: currentIndex) { _, index in
            ArtworkPrefetch.prefetch(
                items: items, around: index, service: service,
                wide: true, targetPixelWidth: backdropPixelWidth, ahead: 1, behind: 0)
        }
        .onDisappear { isVisible = false }
        .task(id: autoAdvanceEnabled) { await runAutoAdvance() }
    }

    private var pageDots: some View {
        HStack(spacing: 6) {
            ForEach(items.indices, id: \.self) { index in
                Capsule()
                    .fill(index == currentIndex ? KyroTheme.textPrimary.opacity(0.92) : KyroTheme.textPrimary.opacity(0.3))
                    .frame(width: index == currentIndex ? 18 : 6, height: 6)
                    .animation(reduceMotion ? nil : KyroTheme.Motion.selection, value: currentIndex)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(.black.opacity(0.22), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Featured titles")
        .accessibilityValue("\(currentIndex + 1) of \(items.count)")
    }

    @MainActor private func runAutoAdvance() async {
        guard autoAdvanceEnabled else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(8))
            if Task.isCancelled { return }
            guard autoAdvanceEnabled, items.count > 1 else { return }
            let next = FeaturedAutoAdvance.nextIndex(current: currentIndex, count: items.count)
            withAnimation(.easeInOut(duration: 0.55)) { position = items[next].id }
        }
    }

    private func startFeaturedPlayback(_ item: MediaItem) {
        playbackError = nil
        if playback.isCurrent(itemID: item.id) { playback.expand(); return }
        let nextUp = service.nextUpEpisode(for: item)
        switch FeaturedPlaybackRouter.plan(for: item, nextUpID: nextUp?.id) {
        case .openDetails:
            onSelect(.library(item))
        case .play(let resolvedID):
            if resolvedID == item.id {
                Task { await play(item) }
            } else if let nextUp {
                Task { await play(nextUp) }
            } else {
                Task {
                    if let fetched = try? await service.fetchNextUpEpisode(for: item) {
                        await play(fetched)
                    } else {
                        onSelect(.library(item))
                    }
                }
            }
        }
    }

    @MainActor private func play(_ target: MediaItem) async {
        guard !isPreparing else { return }
        isPreparing = true
        defer { isPreparing = false }
        do {
            let source = try await service.playbackSource(for: target)
            playback.start(source: source, itemID: target.id, title: target.title, item: target)
        } catch {
            playbackError = error.localizedDescription
        }
    }
}

private struct FeaturedPage: View {
    let item: MediaItem
    let service: LibraryService
    let height: CGFloat
    let loadsArtwork: Bool
    let isPreparing: Bool
    let primaryAction: FeaturedPrimaryAction
    let onPlay: () -> Void
    let onDetails: () -> Void
    let onPressChange: (Bool) -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            FeaturedBackdrop(item: item, service: service, height: height, loadsArtwork: loadsArtwork)
            // Top scrim keeps the status bar and KYRO header legible; the bottom fade carries the
            // artwork into the page behind the overlapping row; a soft leading shade backs the text.
            LinearGradient(
                stops: [.init(color: KyroTheme.background.opacity(0.55), location: 0),
                        .init(color: KyroTheme.background.opacity(0), location: 0.2),
                        .init(color: KyroTheme.background.opacity(0), location: 0.42),
                        .init(color: KyroTheme.background.opacity(0.55), location: 0.66),
                        .init(color: KyroTheme.background.opacity(0.86), location: 0.84),
                        .init(color: KyroTheme.background, location: 1.0)],
                startPoint: .top, endPoint: .bottom
            )
            LinearGradient(
                stops: [.init(color: KyroTheme.background.opacity(0.5), location: 0),
                        .init(color: KyroTheme.background.opacity(0), location: 0.7)],
                startPoint: .leading, endPoint: .trailing
            )
            VStack(alignment: .leading, spacing: 8) {
                titleText
                Text(FeaturedTitleSelector.metadataLine(for: item))
                    .font(.footnote.weight(.semibold)).foregroundStyle(KyroTheme.textPrimary.opacity(0.78))
                    .lineLimit(1)
                // Two lines are always reserved so the controls never shift between titles.
                Text(item.overview ?? "")
                    .font(.footnote).foregroundStyle(KyroTheme.textPrimary.opacity(0.72))
                    .lineLimit(2, reservesSpace: true)
                    .frame(maxWidth: 340, alignment: .leading)
                actionRow
                    .padding(.top, 8)
            }
            .shadow(color: .black.opacity(0.35), radius: 10, y: 2)
            .frame(maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.horizontal, 20)
            .padding(.bottom, HomeHeroLayout.contentBottomInset)
        }
        .frame(height: height)
        .task(id: item.id) {
            // Featured series absent from the prefetched Next Up window still get
            // a genuine availability check before their action collapses to
            // Details-only, so a playable show is never mislabeled.
            guard item.kind == .series, service.nextUpEpisode(for: item) == nil else { return }
            _ = await service.resolveNextUpEpisode(for: item)
        }
    }

    @ViewBuilder private var actionRow: some View {
        switch primaryAction {
        case .play(let title):
            HStack(spacing: 12) {
                Button(action: onPlay) {
                    KyroPrimaryPill(title: isPreparing ? "Preparing…" : title,
                                    systemImage: isPreparing ? "hourglass" : "play.fill")
                }
                .buttonStyle(KyroPressStyle(onPressChange: onPressChange))
                .disabled(isPreparing)
                Button(action: onDetails) { KyroCircleIcon(systemImage: "info") }
                    .buttonStyle(KyroPressStyle(onPressChange: onPressChange))
                    .accessibilityLabel("Details")
                    .accessibilityHint("Opens \(item.title)")
            }
        case .details:
            // A title that can't be played directly gets Details, never a Play it can't honor.
            Button(action: onDetails) { KyroPrimaryPill(title: "Details", systemImage: "info.circle") }
                .buttonStyle(KyroPressStyle(onPressChange: onPressChange))
                .accessibilityHint("Opens \(item.title)")
        }
    }

    private var titleText: some View {
        Text(item.title)
            .font(.system(.largeTitle, design: .rounded, weight: .bold))
            .tracking(-0.5).foregroundStyle(KyroTheme.textPrimary)
            .lineLimit(2).minimumScaleFactor(0.75)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct FeaturedBackdrop: View {
    let item: MediaItem
    let service: LibraryService
    let height: CGFloat
    let loadsArtwork: Bool
    @Environment(\.displayScale) private var displayScale
    var body: some View {
        GeometryReader { geometry in
            TMDBMediaArtworkView(item: item, service: service, wide: true, enabled: loadsArtwork,
                                 cornerRadius: 0, fitPosterFallback: true,
                                 backdropSize: .backdropOriginal,
                                 targetPixelWidth: TMDBImage.renderedPixelWidth(
                                    width: geometry.size.width, height: geometry.size.height, scale: displayScale))
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
        }
        .frame(height: height)
        .clipped()
    }
}
