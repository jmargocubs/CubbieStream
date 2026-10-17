import SwiftUI
import UIKit

/// CubbieStream-branded loading surface for the player. It is a pure overlay that
/// sits above the single Aether video surface — it never mounts a surface of its
/// own — and is driven entirely by `PlaybackLoadingPolicy.LoadingPresentation`.
///
/// - `.splash`: the full-cover branded moment shown from the instant a screen is
///   requested until the engine leaves its initial load. It fades into playback
///   when the engine is genuinely ready (no fixed delay), and reuses the title
///   artwork so the transition feels like a continuation of the app.
/// - `.compact`: a small, unobtrusive rebuffer indicator for mid-playback stalls,
///   so ordinary rebuffering never re-flashes the full splash.
struct CinematicLoadingOverlay: View {
    enum Style {
        case splash
        case compact
    }

    let style: Style
    var item: MediaItem?
    var service: LibraryService?

    @State private var artwork: UIImage?
    @State private var pulse = false

    init(style: Style, item: MediaItem? = nil, service: LibraryService? = nil) {
        self.style = style
        self.item = item
        self.service = service
    }

    private var artworkURL: URL? {
        item?.backdropURL ?? item?.imageURL
    }

    var body: some View {
        Group {
            switch style {
            case .splash: splash
            case .compact: compact
            }
        }
        .allowsHitTesting(false)
        .task(id: artworkURL) { await loadArtwork() }
    }

    private var splash: some View {
        ZStack {
            AppPalette.background
            if let artwork {
                Image(uiImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .overlay(Color.black.opacity(0.55))
            }
            LinearGradient(
                colors: [Color.black.opacity(0.35), Color.black.opacity(0.1), AppPalette.background],
                startPoint: .top, endPoint: .bottom)
            content
        }
        .ignoresSafeArea()
        .clipped()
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
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    private var content: some View {
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                Text("CUBBIESTREAM")
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .tracking(6)
                    .foregroundStyle(.white)
                Capsule()
                    .fill(AppPalette.accent)
                    .frame(width: pulse ? 68 : 26, height: 3)
                    .opacity(pulse ? 1 : 0.45)
            }
            ProgressView()
                .controlSize(.regular)
                .tint(.white.opacity(0.9))
            Text("Loading…")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white.opacity(0.7))
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    @MainActor
    private func loadArtwork() async {
        guard style == .splash, artwork == nil, let service, let artworkURL else { return }
        guard let data = await service.artworkData(at: artworkURL), let image = UIImage(data: data) else { return }
        withAnimation(.easeInOut(duration: 0.35)) { artwork = image }
    }
}
