import SwiftUI

/// Programme details under the Live TV watch player. The shell owns playback.
struct HayReelLiveTVWatchDetailsView: View {
    @Bindable var service: IPTVService
    let channel: IPTVChannel
    let canPictureInPicture: Bool
    let isPictureInPicturePossible: Bool
    let onFullScreen: () -> Void
    let onPictureInPicture: () -> Void

    @State private var favoriteRevision = 0
    @State private var summaryExpanded = false
    @ScaledMetric(relativeTo: .subheadline) private var timeColumnWidth: CGFloat = 88
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let guideRevision = service.guideRevision
        TimelineView(.everyMinute) { context in
            let schedule = schedule(at: context.date, guideRevision: guideRevision)
            ScrollView {
                VStack(alignment: .leading, spacing: HayReelMetrics.spacing) {
                    channelHeader(schedule)
                    nowCard(schedule, now: context.date)
                    actions
                    upNext(schedule.upcoming, now: context.date)
                }
                .padding(HayReelMetrics.padding)
            }
            .id(channel.id)
        }
        .background(HayReelColor.background.ignoresSafeArea())
        .accessibilityIdentifier("liveTVWatchDetails")
        .onChange(of: channel.id) { _, _ in
            summaryExpanded = false
        }
    }

    private var channelIsFavorite: Bool {
        _ = favoriteRevision
        return service.isFavorite(channel)
    }

    private func channelHeader(_ schedule: HayReelLiveTVWatchSchedule) -> some View {
        HStack(alignment: .center, spacing: 12) {
            IPTVChannelArtwork(channel: channel)
                .frame(width: 48, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(schedule.channelName)
                    .font(.hayHeadline)
                    .foregroundStyle(HayReelColor.onSurface)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                if let category = schedule.channelCategory {
                    Text(category)
                        .font(.hayCaption)
                        .foregroundStyle(HayReelColor.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button {
                service.toggleFavorite(channel)
                favoriteRevision &+= 1
            } label: {
                Image(systemName: channelIsFavorite ? "star.fill" : "star")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(channelIsFavorite ? HayReelColor.warning : HayReelColor.secondaryText)
                    .frame(width: HayReelMetrics.topBarIconHitSize, height: HayReelMetrics.topBarIconHitSize)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(channelIsFavorite ? "Remove from Favorites" : "Add to Favorites")
        }
        .padding(HayReelMetrics.padding)
        .watchSurfaceCard()
    }

    private func nowCard(_ schedule: HayReelLiveTVWatchSchedule, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let current = schedule.current {
                Text(current.title)
                    .font(.hayTitle)
                    .foregroundStyle(HayReelColor.onSurface)
                    .fixedSize(horizontal: false, vertical: true)
                Text(timeRange(start: current.start, end: current.end))
                    .font(.hayCaption)
                    .foregroundStyle(HayReelColor.secondaryText)
                if let summary = summaryText(current.summary) {
                    summarySection(summary)
                }
                progress(schedule.progress ?? 0, end: current.end, now: now)
            } else {
                Text("The guide has no listing for this moment.")
                    .font(.hayBody)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(HayReelMetrics.padding)
        .watchSurfaceCard()
    }

    private func summarySection(_ summary: String) -> some View {
        Button {
            withAnimation(HayReelMetrics.Motion.allowed(reduceMotion, HayReelMetrics.Motion.reveal)) {
                summaryExpanded.toggle()
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(summary)
                    .font(.hayBody)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .multilineTextAlignment(.leading)
                    .lineLimit(summaryExpanded ? nil : 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(summaryExpanded ? "Show less" : "Read more")
                    .font(.hayCaption.weight(.semibold))
                    .foregroundStyle(HayReelColor.onSurface)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(summaryExpanded ? "Collapses the description" : "Shows the full description")
    }

    private func progress(_ value: Double, end: Date, now: Date) -> some View {
        let remaining = HayReelLiveTVPresentation.remainingText(end: end, at: now)
        let fraction = value.isFinite ? min(max(value, 0), 1) : 0
        let percent = Int((fraction * 100).rounded())
        return VStack(alignment: .leading, spacing: 6) {
            HayReelProgressBar(value: fraction)
            Text(remaining)
                .font(.hayCaption)
                .foregroundStyle(HayReelColor.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue("\(percent) percent, \(remaining)")
    }

    private var actions: some View {
        HStack(spacing: HayReelMetrics.smallPadding) {
            actionButton("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right", action: onFullScreen)
            if canPictureInPicture {
                actionButton("Picture in Picture", systemImage: "pip.enter", action: onPictureInPicture)
                    .disabled(!isPictureInPicturePossible)
            }
        }
    }

    private func actionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .buttonStyle(HayReelSecondaryButtonStyle())
        .accessibilityIdentifier(title)
    }

    @ViewBuilder
    private func upNext(_ upcoming: [HayReelLiveTVWatchSchedule.Airing], now: Date) -> some View {
        if !upcoming.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Up Next")
                    .font(.hayHeadline)
                    .foregroundStyle(HayReelColor.onSurface)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(upcoming.enumerated()), id: \.offset) { index, airing in
                    if index > 0 {
                        Rectangle().fill(HayReelColor.outline).frame(height: 1)
                    }
                    upcomingRow(airing, index: index, now: now)
                }
            }
            .padding(HayReelMetrics.padding)
            .watchSurfaceCard()
        }
    }

    private func upcomingRow(_ airing: HayReelLiveTVWatchSchedule.Airing, index: Int, now: Date) -> some View {
        let duration = HayReelLiveTVWatchSchedule.durationText(start: airing.start, end: airing.end)
        let detail = index == 0
            ? "\(HayReelLiveTVWatchSchedule.startsInText(start: airing.start, now: now)) · \(duration)"
            : duration
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(airing.start.formatted(date: .omitted, time: .shortened))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(HayReelColor.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: timeColumnWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(airing.title)
                    .font(.hayBody)
                    .foregroundStyle(HayReelColor.onSurface)
                    .lineLimit(2)
                Text(detail)
                    .font(.hayCaption)
                    .foregroundStyle(HayReelColor.secondaryText)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func schedule(at now: Date, guideRevision: Int) -> HayReelLiveTVWatchSchedule {
        _ = guideRevision
        return HayReelLiveTVWatchSchedule.make(
            channel: channel,
            programs: service.programs(for: channel),
            now: now)
    }

    private func timeRange(start: Date, end: Date) -> String {
        let startText = start.formatted(date: .omitted, time: .shortened)
        let endText = end.formatted(date: .omitted, time: .shortened)
        return "\(startText) – \(endText)"
    }

    private func summaryText(_ summary: String?) -> String? {
        let trimmed = summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

private extension View {
    func watchSurfaceCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(
                HayReelColor.surface,
                in: RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: HayReelMetrics.cardCornerRadius, style: .continuous)
                    .stroke(HayReelColor.outline, lineWidth: 1))
    }
}
