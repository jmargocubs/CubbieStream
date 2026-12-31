import SwiftUI

/// Focus-friendly channel-zap settle / preview card for Apple TV live watch.
/// Fresh tvOS chrome over `HayReelLiveTVPresentation.ChannelZapPeek`.
struct HayReelChannelZapPeekCard: View {
    let peek: HayReelLiveTVPresentation.ChannelZapPeek
    var progress: Double = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(peek.direction.eyebrow)
                .font(.caption.weight(.heavy))
                .tracking(1.0)
                .foregroundStyle(HayReelTheme.accent)

            Text(peek.channelName)
                .font(.title2.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
                .lineLimit(1)

            Text(peek.subtitle)
                .font(.title3.weight(.semibold))
                .foregroundStyle(HayReelTheme.textSecondary)
                .lineLimit(2)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(HayReelTheme.textPrimary.opacity(0.2))
                    Capsule()
                        .fill(HayReelTheme.live)
                        .frame(width: max(6, geo.size.width * min(1, max(0, progress))))
                }
            }
            .frame(height: 5)
            .accessibilityHidden(true)
        }
        .padding(22)
        .frame(maxWidth: 420, alignment: .leading)
        .background(HayReelTheme.surface.opacity(0.94), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(HayReelTheme.border, lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(peek.accessibilityLabel)
        .accessibilityIdentifier("hayreel.live.zapPeek")
    }
}
