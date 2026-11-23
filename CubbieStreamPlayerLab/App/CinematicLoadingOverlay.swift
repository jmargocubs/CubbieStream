import SwiftUI
import UIKit

/// Loading surface for the player. It is a pure overlay above the single
/// Aether surface, never a second video surface, and it is driven by
/// `PlaybackLoadingPolicy.LoadingPresentation`. The cinematic `.splash` is only
/// ever produced for a new session's first frame; seeks and rebuffers map to
/// `.compact`, so artwork cannot flash during playback.
///
/// - `.splash`: darkened backdrop, centered logo (or the title as text), and a
///   small "Buffering…" label. Artwork loads off the playback path and fades in
///   when it arrives; with none available it is the plain black spinner state.
///   After `slowStartThreshold` the label becomes "Still loading…".
/// - `.compact`: small rebuffer pill shown over the live video.
struct CinematicLoadingOverlay: View {
    enum Style {
        case splash
        case compact
    }

    let style: Style
    var item: MediaItem?
    var service: LibraryService?

    @State private var backdrop: UIImage?
    @State private var isSlow = false
    @State private var backdropSettled = false
    @State private var artworkPaths: TMDBArtworkPaths?
    @State private var deadlinePassed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(style: Style, item: MediaItem? = nil, service: LibraryService? = nil) {
        self.style = style
        self.item = item
        self.service = service
    }

    private var backdropURL: URL? { TMDBImage.url(path: artworkPaths?.backdropPath, size: .backdrop) }

    var body: some View {
        Group {
            switch style {
            case .splash: splash
            case .compact: compact
            }
        }
        .allowsHitTesting(false)
        .task(id: style == .splash) {
            guard style == .splash else { return }
            isSlow = false
            deadlinePassed = false
            try? await Task.sleep(for: .seconds(PlaybackLoadingPolicy.artworkComposeDeadline))
            guard !Task.isCancelled else { return }
            deadlinePassed = true
            try? await Task.sleep(for: .seconds(PlaybackLoadingPolicy.slowStartThreshold
                                                - PlaybackLoadingPolicy.artworkComposeDeadline))
            guard !Task.isCancelled else { return }
            isSlow = true
        }
        // Artwork never gates playback: these run beside the engine and only
        // paint when a decoded image arrives. A decoded-cache hit shows at once.
        .task(id: style == .splash ? "\(item?.kind.rawValue ?? ""):" + String(item?.tmdbID ?? 0) : nil) {
            guard style == .splash, let item, let id = item.tmdbID else { return }
            let kind: TrendingKind = item.kind == .movie ? .movie : .tv
            artworkPaths = await TMDBArtworkCatalog.shared.paths(kind: kind, id: id)
            guard let url = backdropURL else { backdropSettled = true; return }
            if let cached = TMDBImageLoader.shared.cached(url, maxPixel: TMDBImage.Size.backdrop.maxPixel) { backdrop = cached; backdropSettled = true; return }
            let image = await TMDBImageLoader.shared.image(for: url, maxPixel: TMDBImage.Size.backdrop.maxPixel)
            guard !Task.isCancelled else { return }
            backdrop = image
            backdropSettled = true
        }
    }

    /// Backdrop and logo are shown together once both are settled (or after a
    /// short deadline), so the backdrop never appears alone first. Images already
    /// in the decoded cache count as settled on the first frame.
    private var composed: Bool {
        let cachedBackdrop = backdrop != nil || backdropURL.map {
            TMDBImageLoader.shared.cached($0, maxPixel: TMDBImage.Size.backdrop.maxPixel) != nil
        } == true
        return PlaybackLoadingPolicy.isSplashComposed(
            hasBackdropRequest: item?.tmdbID != nil, backdropSettled: backdropSettled || cachedBackdrop,
            hasLogoRequest: false, logoSettled: true,
            deadlinePassed: deadlinePassed)
    }

    /// Series name for an episode, otherwise the item's own title.
    private var titleText: String {
        guard let item else { return "" }
        if item.kind == .episode, let series = item.seriesName { return series }
        return item.title
    }

    private var splash: some View {
        let shownBackdrop = composed ? (backdrop ?? backdropURL.flatMap {
            TMDBImageLoader.shared.cached($0, maxPixel: TMDBImage.Size.backdrop.maxPixel)
        }) : nil
        let shownLogo: UIImage? = nil
        let hasArtwork = shownBackdrop != nil || shownLogo != nil
        return ZStack {
            Color.black
            if let backdrop = shownBackdrop {
                Image(uiImage: backdrop)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
            if shownBackdrop != nil {
                LinearGradient(
                    colors: [.black.opacity(0.55), .black.opacity(0.35), .black.opacity(0.65)],
                    startPoint: .top, endPoint: .bottom)
            }
            VStack(spacing: 14) {
                if let logo = shownLogo {
                    Image(uiImage: logo)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 320, maxHeight: 120)
                        .shadow(color: .black.opacity(0.5), radius: 8)
                        .transition(.opacity)
                } else if !titleText.isEmpty && hasArtwork {
                    Text(titleText)
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.horizontal, 48)
                        .shadow(color: .black.opacity(0.5), radius: 8)
                }
                if !hasArtwork {
                    ProgressView().controlSize(.regular).tint(.white.opacity(0.85))
                }
                Text(isSlow ? "Still loading…" : "Buffering…")
                    .font(.footnote.weight(.medium))
                    .tracking(0.6)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .animation(reduceMotion ? nil : KyroTheme.Motion.artworkFade, value: hasArtwork)
        .clipped()
        .ignoresSafeArea()
    }

    private var compact: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.regular)
                .tint(.white)
            Text("Buffering…")
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.08)))
    }
}
