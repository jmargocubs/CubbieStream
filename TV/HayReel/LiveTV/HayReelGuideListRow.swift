import SwiftUI

/// Focus-first List-mode guide row for Apple TV.
/// Fresh tvOS chrome over `HayReelLiveTVPresentation.GuideListRow`.
struct HayReelGuideListRow: View {
    let row: HayReelLiveTVPresentation.GuideListRow
    let isFavorite: Bool
    let isFocused: Bool
    let onWatch: () -> Void
    let onFocus: () -> Void
    let onToggleFavorite: () -> Void

    var body: some View {
        Button {
            onFocus()
            onWatch()
        } label: {
            HStack(alignment: .center, spacing: 20) {
                channelColumn
                listingColumn
                Spacer(minLength: 8)
                if isFavorite {
                    Image(systemName: "star.fill")
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.highlight)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, minHeight: LiveTVGuideRowAnchor.listHeight, alignment: .leading)
            .background(
                isFocused ? HayReelTheme.surfaceElevated.opacity(0.9) : HayReelTheme.surface.opacity(0.72),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(
                        isFocused ? HayReelTheme.live.opacity(0.75) : HayReelTheme.border.opacity(0.45),
                        lineWidth: isFocused ? 2 : 1
                    )
            )
        }
        .buttonStyle(.card)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityIdentifier("hayreel.live.guideListRow")
        .contextMenu {
            Button(action: onWatch) { Label("Watch", systemImage: "play.fill") }
            Button(action: onToggleFavorite) {
                Label(
                    isFavorite ? "Unfavorite" : "Favorite",
                    systemImage: isFavorite ? "star.slash" : "star"
                )
            }
        }
    }

    private var channelColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if let number = row.channelNumber {
                    Text("#\(number)")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(HayReelTheme.accent)
                }
                if let category = row.category {
                    Text(category.uppercased())
                        .font(.caption2.weight(.bold))
                        .tracking(0.5)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            Text(row.channelName)
                .font(.title3.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
                .lineLimit(1)
        }
        .frame(width: 220, alignment: .leading)
    }

    private var listingColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let nowLine = row.nowLine {
                Text(nowLine)
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .lineLimit(1)
                if let progress = row.progress {
                    ProgressView(value: progress)
                        .tint(HayReelTheme.live)
                        .frame(maxWidth: 420)
                }
            } else {
                Text("No guide listing for this moment")
                    .font(.headline)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(1)
            }
            if let upNext = row.upNextCaption {
                Text(upNext)
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(1)
            }
            if let then = row.thenCaption {
                Text(then)
                    .font(.caption)
                    .foregroundStyle(HayReelTheme.textSecondary.opacity(0.9))
                    .lineLimit(1)
            }
        }
    }
}
