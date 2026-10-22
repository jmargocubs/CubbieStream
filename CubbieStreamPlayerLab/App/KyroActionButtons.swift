import OSLog
import SwiftUI

/// The one primary action look for movie, TV, and featured titles: a compact off-white pill with
/// dark text. It is deliberately neutral, so it reads the same over artwork in every theme.
struct KyroPrimaryPill: View {
    let title: String
    var systemImage: String = "play.fill"

    @ScaledMetric(relativeTo: .callout) private var minHeight: CGFloat = 44

    static let fill = Color(white: 0.95)
    static let ink = Color(white: 0.07)

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.callout.weight(.bold))
                .accessibilityHidden(true)
            Text(title)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(Self.ink)
        .padding(.horizontal, 24)
        .frame(minWidth: 132, minHeight: minHeight)
        .background(Self.fill, in: Capsule())
        .contentShape(Capsule())
    }
}

/// A small translucent circular control beside the primary pill (for example, Details).
struct KyroCircleIcon: View {
    let systemImage: String

    @ScaledMetric(relativeTo: .callout) private var size: CGFloat = 44

    var body: some View {
        Image(systemName: systemImage)
            .font(.callout.weight(.semibold))
            .foregroundStyle(KyroTheme.textPrimary)
            .frame(width: size, height: size)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
            .contentShape(Circle())
    }
}

/// A gentle press response shared by the compact controls.
struct KyroPressStyle: ButtonStyle {
    var onPressChange: ((Bool) -> Void)? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in onPressChange?(pressed) }
    }
}

/// Keeps the end of a scrolling page clear of the floating controls at the bottom of the window:
/// a little breathing room above the tab bar, plus the mini player's height while it is showing.
private struct KyroBottomClearance: ViewModifier {
    let base: CGFloat
    @Environment(PlaybackCoordinator.self) private var playback

    func body(content: Content) -> some View {
        let mini = playback.mountsVideo(.mini) ? MiniPlayerLayout.height + MiniPlayerLayout.margin : 0
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            clearance(height: base + mini)
        }
    }

    @ViewBuilder private func clearance(height: CGFloat) -> some View {
#if DEBUG
        // Diagnostics for the tab-bar overlap question: the system's bottom inset (tab bar and
        // home indicator) sits below this spacer. Fixture UI tests compare its frame with the
        // tab bar's; the log records the inset on device.
        Color.clear.frame(height: height)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { systemInset in
                KyroBottomClearanceLog.logger.debug("detail_bottom_inset system=\(systemInset, privacy: .public) kyro=\(height, privacy: .public)")
            }
            .accessibilityElement()
            .accessibilityLabel("Bottom clearance")
            .accessibilityIdentifier("kyro.bottomClearance")
            .accessibilityHidden(!KyroFixtureMode.isEnabled)
#else
        Color.clear.frame(height: height).accessibilityHidden(true)
#endif
    }
}

#if DEBUG
private enum KyroBottomClearanceLog {
    static let logger = Logger(subsystem: "com.cubbiestream.app", category: "DetailLayout")
}
#endif

extension View {
    func kyroBottomClearance(base: CGFloat = 28) -> some View {
        modifier(KyroBottomClearance(base: base))
    }
}
