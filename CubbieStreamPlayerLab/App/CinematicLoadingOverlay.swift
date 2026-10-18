import SwiftUI

/// Loading surface for the player. It is a pure overlay above the single
/// Aether surface, never a second video surface, and it is driven by
/// `PlaybackLoadingPolicy.LoadingPresentation` so it follows real readiness.
///
/// - `.splash`: plain black with one small spinner until the first frame. No
///   artwork, no wordmark. After `slowStartThreshold` it adds a quiet hint so a
///   stream that never starts is not a silent black screen.
/// - `.compact`: small rebuffer pill shown over the live video.
struct CinematicLoadingOverlay: View {
    enum Style {
        case splash
        case compact
    }

    let style: Style
    @State private var isSlow = false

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
            try? await Task.sleep(for: .seconds(PlaybackLoadingPolicy.slowStartThreshold))
            guard !Task.isCancelled else { return }
            isSlow = true
        }
    }

    private var splash: some View {
        ZStack {
            Color.black
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.regular)
                    .tint(.white.opacity(0.85))
                if isSlow {
                    Text("Still loading…")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.25), value: isSlow)
        }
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
