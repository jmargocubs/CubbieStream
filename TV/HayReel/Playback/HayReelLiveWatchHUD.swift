import SwiftUI

/// Compact LIVE / ON NOW chrome shown while live player controls are visible.
/// Fresh tvOS layout over `HayReelLiveTVPresentation.WatchHUD`.
struct HayReelLiveWatchHUD: View {
    let hud: HayReelLiveTVPresentation.WatchHUD

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("LIVE")
                .font(.caption.weight(.heavy))
                .tracking(1.0)
                .foregroundStyle(HayReelTheme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(HayReelTheme.live, in: Capsule())

            Text(hud.channelName)
                .font(.title2.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
                .lineLimit(1)

            VStack(alignment: .leading, spacing: 4) {
                Text("ON NOW")
                    .font(.caption.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(HayReelTheme.accent)
                Text(hud.subtitle)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(2)
            }

            if let progress = hud.progress {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(HayReelTheme.textPrimary.opacity(0.2))
                        Capsule()
                            .fill(HayReelTheme.live)
                            .frame(width: max(8, geo.size.width * progress))
                    }
                }
                .frame(height: 6)
                .accessibilityHidden(true)
            }

            if let upNext = hud.upNextCaption {
                Text(upNext)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(2)
            }

            if let then = hud.thenCaption {
                Text(then)
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary.opacity(0.9))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: 720, alignment: .leading)
        .padding(22)
        .background(HayReelTheme.surface.opacity(0.88), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hud.accessibilityLabel)
        .accessibilityIdentifier("hayreel.live.watchHUD")
    }
}
