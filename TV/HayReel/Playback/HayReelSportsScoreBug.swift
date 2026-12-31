import SwiftUI

/// Compact in-player Sports score bug for Apple TV.
/// Fresh overlay over `SportsHubPresentation.ScoreBug` — stays readable while chrome hides.
/// When `onOpenGame` is set, focus/select opens the in-player Game tab.
struct HayReelSportsScoreBug: View {
    let bug: SportsHubPresentation.ScoreBug
    var compact: Bool = false
    var onOpenGame: (() -> Void)? = nil

    var body: some View {
        Group {
            if let onOpenGame {
                Button(action: onOpenGame) {
                    bugChrome
                }
                .buttonStyle(.plain)
                .accessibilityHint(SportsHubPresentation.scoreBugOpenGameHint)
            } else {
                bugChrome
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            onOpenGame == nil
                ? bug.accessibilityLabel
                : SportsHubPresentation.scoreBugInteractiveAccessibilityLabel(for: bug)
        )
        .accessibilityAddTraits(onOpenGame == nil ? [] : .isButton)
        .accessibilityIdentifier("hayreel.sports.scoreBug")
    }

    private var bugChrome: some View {
        VStack(alignment: .trailing, spacing: compact ? 6 : 8) {
            HStack(spacing: 8) {
                Text(bug.leagueLabel)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.accent)
                Text(SportsHubPresentation.scoreBugEyebrow)
                    .font(.caption.weight(.heavy))
                    .tracking(0.8)
                    .foregroundStyle(HayReelTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        bug.isLive ? HayReelTheme.live : HayReelTheme.surfaceElevated,
                        in: Capsule()
                    )
            }

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                teamColumn(name: bug.awayShort, score: bug.awayScore)
                Text("–")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(HayReelTheme.textSecondary)
                teamColumn(name: bug.homeShort, score: bug.homeScore)
            }

            Text(bug.statusLine)
                .font(.caption.weight(.semibold))
                .foregroundStyle(bug.isLive ? HayReelTheme.live : HayReelTheme.textSecondary)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
        }
        .padding(compact ? 14 : 18)
        .background(
            HayReelTheme.surface.opacity(compact ? 0.78 : 0.88),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    bug.isLive ? HayReelTheme.live.opacity(0.45) : HayReelTheme.border,
                    lineWidth: 1
                )
        )
    }

    private func teamColumn(name: String, score: String?) -> some View {
        VStack(alignment: .center, spacing: 2) {
            Text(name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(HayReelTheme.textSecondary)
                .lineLimit(1)
            Text(score?.isEmpty == false ? (score ?? "—") : "—")
                .font(.title2.monospacedDigit().weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
        }
        .frame(minWidth: compact ? 56 : 72)
    }
}
