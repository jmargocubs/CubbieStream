import SwiftUI

// Direct presentation port: Kyro Build 111 LiveTVWatchView.swift, commit
// 840a9406807043bf81a235b17f054ce6850efd02. Uses X guide/service and player callbacks.
struct Build111LiveTVWatchDetailsView: View {
    @Bindable var service: IPTVService
    let channel: IPTVChannel
    /// Qualities the engine detected in the playing stream; empty until it reports them.
    let canPictureInPicture: Bool
    let isPictureInPicturePossible: Bool
    let onFullScreen: () -> Void
    let onPictureInPicture: () -> Void
    @State private var isSummaryExpanded = false
    @State private var favoriteRevision = 0

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let details = Build111LiveTVWatchDetails.make(
                channel: channel,
                programs: service.programs(for: channel),
                now: now)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header(details)
                    nowAiring(details, now: now)
                    actions
                    if !details.upcoming.isEmpty { upNext(details.upcoming, now: now) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
        }
        .onChange(of: channel.id) { isSummaryExpanded = false }
        .accessibilityIdentifier("liveTVWatchDetails")
    }

    private func header(_ details: Build111LiveTVWatchDetails) -> some View {
        let _ = favoriteRevision
        let isFavorite = service.isFavorite(channel)
        return HStack(spacing: 12) {
            Build111LiveTVLogoMark(channel: channel, size: CGSize(width: 48, height: 38))
            VStack(alignment: .leading, spacing: 3) {
                Text(details.channelName)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(IPTVPalette.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("LIVE")
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Build111LiveTVAccent.live, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    if let category = details.channelCategory {
                        Text(category)
                            .font(.caption)
                            .foregroundStyle(IPTVPalette.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button {
                service.toggleFavorite(channel)
                favoriteRevision &+= 1
            } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isFavorite ? Build111LiveTVAccent.ember : IPTVPalette.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(Build111LiveTVSurface.row, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFavorite ? "Remove \(channel.name) from Favorites" : "Add \(channel.name) to Favorites")
            .accessibilityIdentifier("liveTVWatchFavorite")
        }
    }

    @ViewBuilder
    private func nowAiring(_ details: Build111LiveTVWatchDetails, now: Date) -> some View {
        if let current = details.current {
            VStack(alignment: .leading, spacing: 10) {
                Text("ON NOW")
                    .font(.caption2.weight(.bold))
                    .tracking(0.6)
                    .foregroundStyle(Build111LiveTVAccent.primaryText)
                VStack(alignment: .leading, spacing: 3) {
                    Text(current.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(IPTVPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle = current.subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(IPTVPalette.textSecondary)
                    }
                }
                progress(current, value: details.progress ?? 0, now: now)
                let tags = [current.episode, current.category].compactMap { $0 }
                if !tags.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(tags, id: \.self) { tag in
                            Text(tag)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(IPTVPalette.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(IPTVPalette.surface, in: Capsule())
                        }
                    }
                }
                if let summary = current.summary {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(IPTVPalette.textPrimary.opacity(0.9))
                        .lineLimit(isSummaryExpanded ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                        .onTapGesture { withAnimation(.snappy(duration: 0.2)) { isSummaryExpanded.toggle() } }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint(isSummaryExpanded ? "Shows less" : "Shows the full description")
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Build111LiveTVSurface.row, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityIdentifier("liveTVWatchNowAiring")
        } else {
            Label(service.isLoading
                  ? "Loading guide…" : "No guide information for this channel",
                  systemImage: "calendar.badge.exclamationmark")
                .font(.subheadline)
                .foregroundStyle(IPTVPalette.textSecondary)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Build111LiveTVSurface.row, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    /// A slim bar between the programme's start and end, with the time left beside it.
    private func progress(_ current: Build111LiveTVWatchDetails.Airing, value: Double, now: Date) -> some View {
        VStack(spacing: 5) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(Build111LiveTVAccent.primaryText)
                        .frame(width: max(4, proxy.size.width * value))
                }
            }
            .frame(height: 4)
            HStack {
                Text(current.start, format: .dateTime.hour().minute())
                Spacer(minLength: 8)
                Text(Build111LiveTVWatchDetails.remainingText(end: current.end, now: now))
                    .foregroundStyle(IPTVPalette.textPrimary)
                Spacer(minLength: 8)
                Text(current.end, format: .dateTime.hour().minute())
            }
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(IPTVPalette.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Programme progress")
        .accessibilityValue("\(Int((value * 100).rounded())) percent, \(Build111LiveTVWatchDetails.remainingText(end: current.end, now: now))")
    }

    /// Full Screen and Picture in Picture as small capsules: reachable when the player's own
    /// controls are hidden, without a row of large tiles. Favorite sits in the header.
    private var actions: some View {
        HStack(spacing: 8) {
            Build111LiveTVInlinePillButton(title: "Full Screen", symbol: "arrow.up.left.and.arrow.down.right",
                                   identifier: "liveTVWatchDetailsFullScreen", action: onFullScreen)
            if canPictureInPicture {
                Build111LiveTVInlinePillButton(title: "Picture in Picture", symbol: "pip.enter",
                                       identifier: "liveTVWatchDetailsPictureInPicture", action: onPictureInPicture)
                    .disabled(!isPictureInPicturePossible)
            }
            Spacer(minLength: 0)
        }
    }

    private func upNext(_ airings: [Build111LiveTVWatchDetails.Airing], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("UP NEXT")
                .font(.caption2.weight(.bold))
                .tracking(0.6)
                .foregroundStyle(IPTVPalette.textSecondary)
                .padding(.leading, 2)
            VStack(spacing: 0) {
                ForEach(Array(airings.enumerated()), id: \.element.id) { index, airing in
                    upNextRow(airing, isNext: index == 0, now: now)
                    if index < airings.count - 1 { Divider().padding(.leading, 24 + CGFloat(Build111LiveTVWatchDetails.upNextTimeColumnWidth)) }
                }
            }
            .background(Build111LiveTVSurface.row, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .accessibilityIdentifier("liveTVWatchUpNext")
    }

    private func upNextRow(_ airing: Build111LiveTVWatchDetails.Airing, isNext: Bool, now: Date) -> some View {
        HStack(alignment: .top, spacing: 12) {
            // One line at its natural width: "11:00 PM" must not break before the AM/PM.
            Text(airing.start, format: .dateTime.hour().minute())
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(isNext ? Build111LiveTVAccent.primaryText : IPTVPalette.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: CGFloat(Build111LiveTVWatchDetails.upNextTimeColumnWidth), alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(airing.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(IPTVPalette.textPrimary)
                    .lineLimit(1)
                if let subtitle = airing.subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(IPTVPalette.textSecondary)
                        .lineLimit(1)
                }
                Text(isNext
                     ? "\(Build111LiveTVWatchDetails.startsInText(start: airing.start, now: now)) · \(Build111LiveTVWatchDetails.durationText(start: airing.start, end: airing.end))"
                     : Build111LiveTVWatchDetails.durationText(start: airing.start, end: airing.end))
                    .font(.caption)
                    .foregroundStyle(IPTVPalette.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}
