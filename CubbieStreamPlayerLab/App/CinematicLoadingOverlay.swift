import SwiftUI
import UIKit

/// Kyro-branded loading surface for the player. It is a pure overlay
/// above the single Aether surface — never a second video surface — and it is
/// driven by `PlaybackLoadingPolicy.LoadingPresentation`, so what it shows is
/// always in step with real playback readiness rather than a fixed delay.
///
/// - `.splash`: full-cover branded moment until the engine leaves initial load.
///   Wide art (backdrop, then thumb) fills and crops behind a centered
///   wordmark; when only a poster exists it is shown as a fitted card in one
///   cohesive column instead of stretched across the widescreen frame, and
///   low-resolution art is never upscaled absurdly by the decoder.
/// - `.compact`: small unobtrusive rebuffer pill that never re-flashes the
///   full splash for an ordinary rebuffer.
struct CinematicLoadingOverlay: View {
    enum Style {
        case splash
        case compact
    }

    let style: Style
    var item: MediaItem?
    var service: LibraryService?

    @State private var artwork: UIImage?
    @State private var isLoaded = false
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(style: Style, item: MediaItem? = nil, service: LibraryService? = nil) {
        self.style = style
        self.item = item
        self.service = service
    }

    /// Wide art first; fall back to the poster only as a portrait fallback.
    private var imageURL: URL? {
        item.flatMap { ArtworkPriority.wideURLs($0).first } ?? item?.imageURL
    }

    private var hasWideArt: Bool {
        item.map { !ArtworkPriority.wideURLs($0).isEmpty } ?? false
    }

    var body: some View {
        Group {
            switch style {
            case .splash: splash
            case .compact: compact
            }
        }
        .allowsHitTesting(false)
        .task(id: style == .splash ? imageURL : nil) {
            guard style == .splash else { return }
            isLoaded = false
            artwork = await ArtworkDecoding.image(at: imageURL, service: service, targetPixelWidth: 1200)
            isLoaded = true
        }
        .onAppear {
            guard !reduceMotion, !pulse else { return }
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    private var splash: some View {
        ZStack {
            AppPalette.background
            if hasWideArt, isLoaded, let artwork { wideArtwork(artwork) }
            if hasWideArt || !isLoaded { scrim }
            content
        }
        .ignoresSafeArea()
        .clipped()
    }

    private func wideArtwork(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
    }

    private var scrim: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.55), location: 0),
                .init(color: .black.opacity(0.22), location: 0.45),
                .init(color: .black.opacity(0.55), location: 0.78),
                .init(color: AppPalette.background.opacity(0.94), location: 1.0),
            ],
            startPoint: .top, endPoint: .bottom)
    }

    @ViewBuilder
    private var content: some View {
        if hasWideArt {
            // Wordmark centered over the wide artwork.
            VStack(spacing: 18) {
                Spacer(minLength: 0)
                wordmark
                progressStatus
                Spacer(minLength: 0)
            }
        } else {
            // Only a poster: one cohesive centered column, poster capped at a
            // card height so it is never stretched edge to edge.
            VStack(spacing: 24) {
                Spacer(minLength: 0)
                if isLoaded, let artwork {
                    Image(uiImage: artwork)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: .black.opacity(0.5), radius: 22, y: 10)
                        .padding(.horizontal, 32)
                }
                wordmark
                progressStatus
                Spacer(minLength: 0)
            }
        }
    }

    private var wordmark: some View {
        VStack(spacing: 10) {
            Text("KYRO")
                .font(.system(size: 19, weight: .heavy, design: .rounded))
                .tracking(7)
                .foregroundStyle(.white)
            Capsule()
                .fill(AppPalette.accent)
                .frame(width: pulse ? 72 : 30, height: 3)
                .opacity(pulse ? 0.95 : 0.4)
        }
    }

    private var progressStatus: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
                .tint(.white.opacity(0.9))
            Text("Loading…")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white.opacity(0.62))
        }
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
