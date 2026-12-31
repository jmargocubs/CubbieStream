import SwiftUI

/// Focused-channel detail dock under the Live TV guide grid.
/// Fresh tvOS chrome over shared `HayReelLiveTVPresentation.GuideFocusDetail`.
struct HayReelGuideFocusDock: View {
    let detail: HayReelLiveTVPresentation.GuideFocusDetail
    let isFavorite: Bool
    let onWatch: () -> Void
    let onFavorite: () -> Void
    let onOpenChannels: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            listingBlock
            Spacer(minLength: 12)
            actions
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HayReelTheme.surfaceElevated.opacity(0.96), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(HayReelTheme.border.opacity(0.7), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hayreel.live.guideFocusDock")
        .accessibilityLabel(detail.accessibilityLabel)
        .focusSection()
    }

    private var listingBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(HayReelLiveTVPresentation.guideFocusDockEyebrow)
                    .font(.caption.weight(.bold))
                    .tracking(0.5)
                    .foregroundStyle(HayReelTheme.accent)
                if let number = detail.channelNumber {
                    Text("#\(number)")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(HayReelTheme.live)
                }
                if isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.highlight)
                }
            }

            Text(detail.channelName)
                .font(.title3.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
                .lineLimit(1)

            if let category = detail.category {
                Text(category)
                    .font(.caption)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(1)
            }

            if let nowTitle = detail.nowTitle {
                Text(nowTitle)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .lineLimit(2)
                if let nowStatus = detail.nowStatus {
                    Text(nowStatus)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(HayReelTheme.live)
                }
                if let progress = detail.progress {
                    ProgressView(value: progress)
                        .tint(HayReelTheme.live)
                        .frame(maxWidth: 360)
                }
                if let timeRange = detail.timeRange {
                    Text(timeRange)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(HayReelTheme.textSecondary)
                }
                if let synopsis = detail.synopsis {
                    Text(synopsis)
                        .font(.callout)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(3)
                        .frame(maxWidth: 640, alignment: .leading)
                }
            } else {
                Text("No guide listing for this moment.")
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }

            if let upNext = detail.upNextCaption {
                Text(upNext)
                    .font(.caption)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(1)
            }
            if let then = detail.thenCaption {
                Text(then)
                    .font(.caption)
                    .foregroundStyle(HayReelTheme.textSecondary.opacity(0.9))
                    .lineLimit(1)
            }
        }
    }

    private var actions: some View {
        VStack(alignment: .trailing, spacing: 12) {
            Button(action: onWatch) {
                Label("Watch", systemImage: "play.fill")
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.card)

            Button(action: onFavorite) {
                Label(
                    isFavorite ? "Unfavorite" : "Favorite",
                    systemImage: isFavorite ? "star.slash" : "star"
                )
                .font(.headline)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            }
            .buttonStyle(.card)

            Button(action: onOpenChannels) {
                Label("Channels", systemImage: "square.grid.2x2")
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
        }
    }
}
