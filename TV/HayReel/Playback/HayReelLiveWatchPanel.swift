import SwiftUI

/// In-player Live TV Details / Up Next panel for Apple TV.
/// Fresh focus UI over shared `Build111LiveTVWatchDetails` (EPG progress, remaining time, upcoming).
struct HayReelLiveWatchPanel: View {
    let details: Build111LiveTVWatchDetails
    let channel: IPTVChannel
    let isFavorite: Bool
    let now: Date
    let onFavorite: () -> Void
    let onOpenGuide: () -> Void
    let onPrevious: () -> Void
    let onNext: () -> Void
    var onChannelNumber: (() -> Void)? = nil
    /// Classic last-channel swap when a partner is available.
    var lastChannelName: String? = nil
    var canSwapLastChannel: Bool = false
    var onLastChannel: (() -> Void)? = nil
    /// First Up Next listing can pin Remind Me into Alerts (channel + program id).
    var remindedUpcomingIDs: Set<String> = []
    var onToggleUpcomingReminder: ((Build111LiveTVWatchDetails.Airing) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            if let current = details.current {
                currentBlock(current)
            } else {
                Text("No guide listing for this moment.")
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            if !details.upcoming.isEmpty {
                upNextBlock
            }
            actions
        }
        .padding(28)
        .frame(maxWidth: 720, alignment: .leading)
        .background(HayReelTheme.surface.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(HayReelTheme.border, lineWidth: 1)
        )
        .focusSection()
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 6) {
                Text(details.channelName)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                if let category = details.channelCategory {
                    Text(category)
                        .font(.callout)
                        .foregroundStyle(HayReelTheme.accent)
                }
            }
            Spacer(minLength: 16)
            if let number = channel.number {
                Text("#\(number)")
                    .font(.title3.monospacedDigit().weight(.bold))
                    .foregroundStyle(HayReelTheme.live)
            }
        }
    }

    private func currentBlock(_ airing: Build111LiveTVWatchDetails.Airing) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("NOW")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.live)
                Spacer()
                Text(Build111LiveTVWatchDetails.remainingText(end: airing.end, now: now))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            Text(airing.title)
                .font(.title3.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
                .lineLimit(2)
            if let subtitle = airing.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.body)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            if let progress = details.progress {
                ProgressView(value: progress)
                    .tint(HayReelTheme.accent)
                    .frame(maxWidth: .infinity)
            }
            Text(timeRange(airing))
                .font(.caption.monospacedDigit())
                .foregroundStyle(HayReelTheme.textSecondary)
            if let summary = airing.summary, !summary.isEmpty {
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .lineLimit(4)
            }
        }
    }

    private var upNextBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Up Next")
                .font(.headline)
                .foregroundStyle(HayReelTheme.accent)
            ForEach(Array(details.upcoming.prefix(4).enumerated()), id: \.element.id) { index, airing in
                HStack(alignment: .top, spacing: 16) {
                    Text(airing.start.formatted(date: .omitted, time: .shortened))
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .frame(width: 88, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(airing.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(HayReelTheme.textPrimary)
                            .lineLimit(1)
                        Text(
                            [
                                Build111LiveTVWatchDetails.startsInText(start: airing.start, now: now),
                                Build111LiveTVWatchDetails.durationText(start: airing.start, end: airing.end)
                            ].joined(separator: " · ")
                        )
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.textSecondary)
                    }
                    Spacer(minLength: 0)
                    if index == 0, let onToggleUpcomingReminder {
                        let canRemind = airing.start.timeIntervalSince(now) > 0
                        let isReminded = remindedUpcomingIDs.contains(airing.id)
                        if canRemind || isReminded {
                            Button {
                                onToggleUpcomingReminder(airing)
                            } label: {
                                Label(
                                    isReminded
                                        ? HayReelLiveTVPresentation.programmeClearReminderButtonTitle
                                        : HayReelLiveTVPresentation.programmeRemindButtonTitle,
                                    systemImage: isReminded ? "bell.slash" : "bell"
                                )
                                .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .tint(isReminded ? HayReelTheme.accent : HayReelTheme.live)
                            .accessibilityIdentifier("hayreel.live.watch.upNext.remind")
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 16) {
            Button(action: onPrevious) {
                Label("Prev", systemImage: "chevron.up")
            }
            .buttonStyle(.bordered)
            Button(action: onNext) {
                Label("Next", systemImage: "chevron.down")
            }
            .buttonStyle(.bordered)
            if let onLastChannel {
                Button(action: onLastChannel) {
                    Label(
                        HayReelLiveTVPresentation.lastChannelButtonTitle,
                        systemImage: "arrow.left.arrow.right"
                    )
                }
                .buttonStyle(.bordered)
                .disabled(!canSwapLastChannel)
                .opacity(canSwapLastChannel ? 1 : 0.45)
                .accessibilityLabel(
                    HayReelLiveTVPresentation.lastChannelAccessibilityLabel(
                        partnerName: lastChannelName,
                        available: canSwapLastChannel
                    )
                )
                .accessibilityIdentifier("hayreel.live.watch.last")
            }
            if let onChannelNumber {
                Button(action: onChannelNumber) {
                    Label(
                        HayReelLiveTVPresentation.channelNumberPadTitle,
                        systemImage: "number"
                    )
                }
                .buttonStyle(.bordered)
                .accessibilityHint(HayReelLiveTVPresentation.inPlayerChannelNumberAccessibilityHint)
                .accessibilityIdentifier("hayreel.live.watch.channelPad")
            }
            Button(action: onFavorite) {
                Label(
                    isFavorite ? "Favorited" : "Favorite",
                    systemImage: isFavorite ? "star.fill" : "star"
                )
            }
            .buttonStyle(.bordered)
            Button(action: onOpenGuide) {
                Label("Guide", systemImage: "list.bullet.rectangle")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func timeRange(_ airing: Build111LiveTVWatchDetails.Airing) -> String {
        let start = airing.start.formatted(date: .omitted, time: .shortened)
        let end = airing.end.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }
}

enum HayReelLiveWatchChromeTab: String, CaseIterable, Identifiable {
    case player
    case details
    case game
    case guide

    var id: Self { self }

    var title: String {
        switch self {
        case .player: return "Player"
        case .details: return "Details"
        case .game: return "Game"
        case .guide: return "Guide"
        }
    }

    /// Living-room chrome tabs for the current live/sports watch context.
    static func available(showsGame: Bool) -> [Self] {
        showsGame ? allCases : [.player, .details, .guide]
    }
}
