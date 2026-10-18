import SwiftUI
import UIKit

/// Full-bleed cinematic carousel for the Home tab. It reuses the existing
/// artwork cache, playback coordinator, and detail navigation, and derives its
/// titles from the discovery data the library already loads.
struct FeaturedCarousel: View {
    let items: [MediaItem]
    let service: LibraryService
    var isActive = true

    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var position: String?
    @State private var isDragging = false
    @State private var isPressing = false
    @State private var isVisible = true
    @State private var detailItem: MediaItem?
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

    var body: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(items) { item in
                        let hasNextUp = service.nextUpEpisode(for: item) != nil
                        FeaturedPage(
                            item: item,
                            service: service,
                            loadsArtwork: isActive && currentIndex < items.count && item.id == items[currentIndex].id,
                            isPreparing: isPreparing,
                            primaryAction: FeaturedTitleSelector.primaryAction(for: item, hasNextUp: hasNextUp),
                            onPlay: { startFeaturedPlayback(item) },
                            onDetails: { detailItem = item },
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
            .onScrollPhaseChange { _, phase in isDragging = phase.isScrolling }
            .overlay(alignment: .bottomLeading) {
                if let playbackError {
                    Text(playbackError)
                        .font(.caption).foregroundStyle(KyroTheme.textPrimary)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(.red.opacity(0.7), in: Capsule())
                        .padding(24)
                }
            }
            if items.count > 1 { pageDots }
        }
        .onAppear {
            isVisible = true
            if position == nil { position = items.first?.id }
            ArtworkPrefetch.prefetch(
                items: items, around: currentIndex, service: service,
                wide: true, targetPixelWidth: 1200, ahead: 1, behind: 0)
        }
        .onChange(of: currentIndex) { _, index in
            ArtworkPrefetch.prefetch(
                items: items, around: index, service: service,
                wide: true, targetPixelWidth: 1200, ahead: 1, behind: 0)
        }
        .onDisappear { isVisible = false }
        .navigationDestination(item: $detailItem) { item in
            MediaDetailView(item: item, service: service)
        }
        .task(id: autoAdvanceEnabled) { await runAutoAdvance() }
    }

    private var pageDots: some View {
        HStack(spacing: 6) {
            ForEach(items.indices, id: \.self) { index in
                Capsule()
                    .fill(index == currentIndex ? KyroTheme.highlight : KyroTheme.textSecondary.opacity(0.35))
                    .frame(width: index == currentIndex ? 18 : 6, height: 6)
                    .animation(reduceMotion ? nil : KyroTheme.Motion.selection, value: currentIndex)
            }
        }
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
            detailItem = item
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
                        detailItem = item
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
    let loadsArtwork: Bool
    let isPreparing: Bool
    let primaryAction: FeaturedPrimaryAction
    let onPlay: () -> Void
    let onDetails: () -> Void
    let onPressChange: (Bool) -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            FeaturedBackdrop(item: item, service: service, loadsArtwork: loadsArtwork)
            LinearGradient(
                stops: [.init(color: KyroTheme.background.opacity(0.02), location: 0),
                        .init(color: KyroTheme.background.opacity(0.12), location: 0.5),
                        .init(color: KyroTheme.background.opacity(0.82), location: 0.85),
                        .init(color: KyroTheme.background, location: 1.0)],
                startPoint: .top, endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 14) {
                Spacer(minLength: 0)
                titleView
                Text(FeaturedTitleSelector.metadataLine(for: item))
                    .font(.subheadline.weight(.medium)).foregroundStyle(KyroTheme.textSecondary)
                if let overview = item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.subheadline).foregroundStyle(KyroTheme.textSecondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                actionRow
                    .padding(.top, 6)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 34)
        }
        .frame(height: 470)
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
                playButton(title: title)
                detailsButton
            }
        case .details:
            singleDetailsButton
        }
    }

    @ViewBuilder private var titleView: some View {
        if let logoURL = item.logoURL {
            FeaturedLogo(url: logoURL, title: item.title, service: service, loadsArtwork: loadsArtwork)
        } else {
            titleText
        }
    }

    private var titleText: some View {
        Text(item.title)
            .font(.system(size: 32, weight: .bold, design: .rounded))
            .tracking(-0.5).foregroundStyle(KyroTheme.textPrimary)
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            .shadow(color: KyroTheme.background.opacity(0.55), radius: 8, y: 2)
    }

    private func playButton(title: String) -> some View {
        Button(action: onPlay) {
            HStack(spacing: 8) {
                Image(systemName: isPreparing ? "hourglass" : "play.fill")
                    .font(.subheadline.weight(.bold))
                Text(isPreparing ? "Preparing…" : title)
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(KyroTheme.textPrimary)
            .padding(.horizontal, 20).frame(height: 46)
            .background(KyroTheme.accent, in: Capsule())
        }
        .buttonStyle(PressTrackingButtonStyle(onChange: onPressChange))
        .disabled(isPreparing)
    }

    private var detailsButton: some View {
        Button(action: onDetails) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle").font(.subheadline.weight(.bold))
                Text("Details").font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(KyroTheme.textPrimary)
            .padding(.horizontal, 18).frame(height: 46)
            .background(KyroTheme.surface, in: Capsule())
            .overlay(Capsule().stroke(KyroTheme.textSecondary.opacity(0.25)))
        }
        .buttonStyle(PressTrackingButtonStyle(onChange: onPressChange))
    }

    /// Single affordance for titles that cannot be played directly, so the card
    /// never shows two identical Details buttons.
    private var singleDetailsButton: some View {
        Button(action: onDetails) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle").font(.subheadline.weight(.bold))
                Text("Details").font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(KyroTheme.textPrimary)
            .padding(.horizontal, 20).frame(height: 46)
            .background(KyroTheme.accent, in: Capsule())
        }
        .buttonStyle(PressTrackingButtonStyle(onChange: onPressChange))
    }
}

private struct FeaturedLogo: View {
    let url: URL
    let title: String
    let service: LibraryService
    let loadsArtwork: Bool
    @State private var image: UIImage?
    @State private var loadedKey: ArtworkRequestKey?

    var body: some View {
        let key = ArtworkDecoding.requestKey(at: url, service: service, targetPixelWidth: 600)
        let visibleImage = ArtworkDecoding.cachedImage(for: key) ?? (key != nil && loadedKey == key ? image : nil)
        Group {
            if let visibleImage {
                Image(uiImage: visibleImage).resizable().scaledToFit().frame(maxHeight: 56)
            } else {
                Text(title)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .tracking(-0.5).foregroundStyle(KyroTheme.textPrimary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: loadsArtwork ? key : nil) {
            guard loadsArtwork else { return }
            guard let key else { return }
            if let cached = ArtworkDecoding.cachedImage(for: key) {
                image = cached; loadedKey = key
                return
            }
            guard let decoded = await ArtworkDecoding.image(for: key, service: service),
                  !Task.isCancelled else { return }
            image = decoded
            loadedKey = key
        }
    }
}

private struct FeaturedBackdrop: View {
    let item: MediaItem
    let service: LibraryService
    let loadsArtwork: Bool
    @State private var image: UIImage?
    @State private var loadedKey: ArtworkRequestKey?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let source = ArtworkPriority.preferred(wide: true, for: item) ?? item.imageURL
        let key = ArtworkDecoding.requestKey(at: source, service: service, targetPixelWidth: 1200)
        let cachedArtwork = ArtworkDecoding.cachedImage(for: key)
        let stateHit = key != nil && loadedKey == key && image != nil
        let visibleImage = cachedArtwork ?? (stateHit ? image : nil)
#if DEBUG || ARTWORK_DIAGNOSTICS
        let branch = ArtworkPaint.branch(
            cacheHit: cachedArtwork != nil, stateHit: stateHit, requestsEmpty: key == nil, failed: false)
        let paintToken = "\(branch.rawValue)|\(key.map { "\(ArtworkDiagnostics.asset($0.url)):\($0.pixelWidth)" } ?? "none")"
#endif
        GeometryReader { geometry in
            ZStack {
                LinearGradient(colors: [KyroTheme.surface, KyroTheme.background],
                               startPoint: .top, endPoint: .bottom)
                if let visibleImage {
                    Image(uiImage: visibleImage).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .transition(.opacity)
                }
            }
        }
#if DEBUG || ARTWORK_DIAGNOSTICS
        .onAppear {
            ArtworkCacheMonitor.logPaint(
                event: "paint-appear", surface: "featured", mediaID: item.id, requestedWidth: 1200,
                requests: key.map { [$0] } ?? [], branch: branch,
                stateHit: stateHit, cacheHit: cachedArtwork != nil,
                liveCacheHit: ArtworkDecoding.cachedImage(for: key) != nil)
        }
        .onChange(of: paintToken) { _, _ in
            ArtworkCacheMonitor.logPaint(
                event: "paint-branch", surface: "featured", mediaID: item.id, requestedWidth: 1200,
                requests: key.map { [$0] } ?? [], branch: branch,
                stateHit: stateHit, cacheHit: cachedArtwork != nil,
                liveCacheHit: ArtworkDecoding.cachedImage(for: key) != nil)
        }
#endif
        .task(id: loadsArtwork ? key : nil) {
            guard loadsArtwork else { return }
            guard let key else {
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("display-missing media=\(ArtworkDiagnostics.media(item.id)) kind=\(item.kind.rawValue) surface=featured")
#endif
                return
            }
            if let cached = ArtworkDecoding.cachedImage(for: key) {
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("display-hit media=\(ArtworkDiagnostics.media(item.id)) kind=\(item.kind.rawValue) asset=\(ArtworkDiagnostics.asset(key.url)) art=\(ArtworkDiagnostics.kind(key.url)) width=\(key.pixelWidth) surface=featured")
#endif
                image = cached; loadedKey = key
                return
            }
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.record("display-wait media=\(ArtworkDiagnostics.media(item.id)) kind=\(item.kind.rawValue) asset=\(ArtworkDiagnostics.asset(key.url)) art=\(ArtworkDiagnostics.kind(key.url)) width=\(key.pixelWidth) surface=featured")
#endif
            let decoded = await ArtworkDecoding.image(for: key, service: service)
            if Task.isCancelled {
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("display-cancelled media=\(ArtworkDiagnostics.media(item.id)) asset=\(ArtworkDiagnostics.asset(key.url)) art=\(ArtworkDiagnostics.kind(key.url)) surface=featured")
#endif
                return
            }
            guard let decoded else {
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("display-fallback media=\(ArtworkDiagnostics.media(item.id)) kind=\(item.kind.rawValue) attempts=1 surface=featured")
#endif
                return
            }
            // Reject a result that no longer matches the active request key.
            guard loadsArtwork else {
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("display-stale media=\(ArtworkDiagnostics.media(item.id)) asset=\(ArtworkDiagnostics.asset(key.url)) art=\(ArtworkDiagnostics.kind(key.url)) surface=featured")
#endif
                return
            }
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.record("display-success media=\(ArtworkDiagnostics.media(item.id)) kind=\(item.kind.rawValue) asset=\(ArtworkDiagnostics.asset(key.url)) art=\(ArtworkDiagnostics.kind(key.url)) surface=featured")
#endif
            // Only a finished download fades in; the cache paths above do not.
            let fade = ArtworkReveal.fades(isNewDownload: true, reduceMotion: reduceMotion)
            withAnimation(fade ? KyroTheme.Motion.artworkFade : nil) {
                image = decoded
                loadedKey = key
            }
        }
    }
}

private struct PressTrackingButtonStyle: ButtonStyle {
    let onChange: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in onChange(pressed) }
    }
}
