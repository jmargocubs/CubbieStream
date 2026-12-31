import SwiftUI

/// Focused programme detail dock under the Live TV guide grid.
/// Shown when a non-current (or inspected) guide cell is selected — fresh tvOS chrome.
struct HayReelGuideProgramDock: View {
    let detail: HayReelLiveTVPresentation.GuideProgramDetail
    let isFavorite: Bool
    let canRemind: Bool
    let isReminded: Bool
    let onPrimary: () -> Void
    let onFavorite: () -> Void
    let onRemind: () -> Void
    let onClear: () -> Void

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
                .stroke(HayReelTheme.accent.opacity(0.55), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hayreel.live.guideProgramDock")
        .accessibilityLabel(detail.accessibilityLabel)
        .focusSection()
    }

    private var listingBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(detail.eyebrow)
                    .font(.caption.weight(.bold))
                    .tracking(0.5)
                    .foregroundStyle(detail.tunesOnSelect ? HayReelTheme.live : HayReelTheme.accent)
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
                if isReminded {
                    Image(systemName: "bell.fill")
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.accent)
                        .accessibilityLabel("Reminder set")
                }
            }

            Text(detail.programTitle)
                .font(.title3.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
                .lineLimit(2)

            Text(detail.channelName)
                .font(.headline)
                .foregroundStyle(HayReelTheme.textSecondary)
                .lineLimit(1)

            if let category = detail.category {
                Text(category)
                    .font(.caption)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(1)
            }

            Text(detail.statusLine)
                .font(.callout.weight(.semibold))
                .foregroundStyle(detail.tunesOnSelect ? HayReelTheme.live : HayReelTheme.accent)

            Text(detail.timeRange)
                .font(.caption.monospacedDigit())
                .foregroundStyle(HayReelTheme.textSecondary)

            if let synopsis = detail.synopsis {
                Text(synopsis)
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(3)
                    .frame(maxWidth: 640, alignment: .leading)
            }
        }
    }

    private var actions: some View {
        VStack(alignment: .trailing, spacing: 12) {
            Button(action: onPrimary) {
                Label(detail.primaryActionTitle, systemImage: "play.fill")
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.card)
            .accessibilityIdentifier("hayreel.live.guideProgramDock.watch")

            if canRemind {
                Button(action: onRemind) {
                    Label(
                        isReminded
                            ? HayReelLiveTVPresentation.programmeClearReminderButtonTitle
                            : HayReelLiveTVPresentation.programmeRemindButtonTitle,
                        systemImage: isReminded ? "bell.slash" : "bell"
                    )
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.card)
                .tint(isReminded ? HayReelTheme.accent : HayReelTheme.live)
                .accessibilityIdentifier("hayreel.live.guideProgramDock.remind")
                .accessibilityLabel(
                    isReminded
                        ? HayReelLiveTVPresentation.programmeClearReminderButtonTitle
                        : HayReelLiveTVPresentation.programmeRemindButtonTitle
                )
            }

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

            Button(action: onClear) {
                Label("Back to Now", systemImage: "location.fill")
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("hayreel.live.guideProgramDock.clear")
        }
    }
}
