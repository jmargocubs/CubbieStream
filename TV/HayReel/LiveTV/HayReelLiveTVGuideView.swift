import SwiftUI

/// Focus-first Live TV guide for Apple TV. Reimplements guide browsing behavior
/// (categories, timeline grid, favorites, channel tune/zap) against shared
/// `IPTVChannel` / `EPGProgram` / `IPTVGuide*` domain types — no Silo or fork UI.
struct HayReelLiveTVGuideView: View {
    @Environment(HayReelSession.self) private var session
    @State private var focusedChannelID: String?
    @State private var now = Date.now
    @State private var timeline: IPTVGuideTimeline = IPTVGuideTimeline(
        now: .now,
        timeZone: .current,
        pointsPerMinute: HayReelTheme.guidePointsPerMinute
    )

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            categoryStrip
            guideBody
            zapBar
        }
        .background(HayReelBackdrop())
        .navigationTitle("Live TV")
        .onReceive(clock) { date in
            now = date
            timeline = IPTVGuideTimeline(
                now: date,
                timeZone: .current,
                pointsPerMinute: HayReelTheme.guidePointsPerMinute
            )
        }
        .onAppear {
            if focusedChannelID == nil {
                focusedChannelID = session.visibleChannels.first?.id
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Guide")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Text(session.usingPreviewCatalog
                     ? "Preview channels — focus a row to tune (AetherEngine). Up/Down zaps while playing."
                     : "\(session.visibleChannels.count) channels")
                    .font(.callout)
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            Spacer()
            Text(now.formatted(date: .omitted, time: .shortened))
                .font(.title2.monospacedDigit())
                .foregroundStyle(HayReelTheme.accent)
        }
        .padding(.horizontal, 60)
        .padding(.top, 28)
        .padding(.bottom, 16)
    }

    private var categoryStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 16) {
                categoryChip(
                    title: "All",
                    selected: session.guideCategory == nil && !session.guideFavoritesOnly
                ) {
                    session.setGuideFavoritesOnly(false)
                    session.setGuideCategory(nil)
                }
                categoryChip(
                    title: "Favorites",
                    selected: session.guideFavoritesOnly
                ) {
                    session.setGuideFavoritesOnly(!session.guideFavoritesOnly)
                }
                ForEach(session.categories) { category in
                    categoryChip(
                        title: category.name,
                        selected: session.guideCategory == category.name
                    ) {
                        session.setGuideCategory(
                            session.guideCategory == category.name ? nil : category.name
                        )
                    }
                }
            }
            .padding(.horizontal, 60)
            .padding(.vertical, 8)
        }
        .focusSection()
    }

    private func categoryChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
        }
        .buttonStyle(.card)
        .tint(selected ? HayReelTheme.accent : HayReelTheme.textSecondary)
    }

    private var guideBody: some View {
        GeometryReader { geo in
            if session.visibleChannels.isEmpty {
                emptyGuide
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView([.vertical, .horizontal]) {
                    HStack(alignment: .top, spacing: 0) {
                        channelColumn
                        programGrid(viewportWidth: max(0, geo.size.width - HayReelTheme.guideChannelWidth))
                    }
                }
                .focusSection()
            }
        }
    }

    private var emptyGuide: some View {
        VStack(spacing: 16) {
            Image(systemName: session.guideFavoritesOnly ? "star" : "tv")
                .font(.largeTitle)
                .foregroundStyle(HayReelTheme.accent)
            Text(session.guideFavoritesOnly
                 ? "No favorite channels yet. Star a channel from the guide or zap bar."
                 : "No channels in this category.")
                .font(.title3)
                .foregroundStyle(HayReelTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(60)
        .focusSection()
    }

    private var channelColumn: some View {
        VStack(spacing: 0) {
            Color.clear.frame(width: HayReelTheme.guideChannelWidth, height: 44)
            ForEach(Array(session.visibleChannels.enumerated()), id: \.element.id) { _, channel in
                channelLabel(channel)
            }
        }
    }

    private func channelLabel(_ channel: IPTVChannel) -> some View {
        let focused = focusedChannelID == channel.id
        return Button {
            session.tune(to: channel)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(channel.number ?? "—")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(HayReelTheme.accent)
                    Text(channel.name)
                        .font(.headline)
                        .foregroundStyle(HayReelTheme.textPrimary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if session.isFavorite(channel) {
                    Image(systemName: "star.fill")
                        .foregroundStyle(HayReelTheme.highlight)
                        .font(.caption)
                }
            }
            .padding(.horizontal, 16)
            .frame(width: HayReelTheme.guideChannelWidth, height: HayReelTheme.guideRowHeight, alignment: .leading)
            .background(
                focused ? HayReelTheme.surfaceElevated : HayReelTheme.surface.opacity(0.85),
                in: Rectangle()
            )
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(HayReelTheme.border)
                    .frame(width: 1)
            }
        }
        .buttonStyle(.plain)
        .focusedValue(\.hayReelFocusedChannelID, channel.id)
        .preference(key: HayReelFocusedChannelKey.self, value: focused ? channel.id : nil)
        .scaleEffect(focused ? 1.02 : 1)
    }

    private func programGrid(viewportWidth: CGFloat) -> some View {
        let width = max(timeline.width, viewportWidth)
        return VStack(spacing: 0) {
            timelineHeader(width: width)
            ForEach(session.visibleChannels) { channel in
                HayReelGuideRow(
                    channel: channel,
                    programs: session.programs(for: channel),
                    timeline: timeline,
                    now: now,
                    isFocused: focusedChannelID == channel.id,
                    onTune: { session.tune(to: channel) },
                    onFocus: { focusedChannelID = channel.id },
                    onToggleFavorite: { session.toggleFavorite(channel) }
                )
            }
        }
        .frame(width: width, alignment: .leading)
        .onPreferenceChange(HayReelFocusedChannelKey.self) { value in
            if let value { focusedChannelID = value }
        }
    }

    private func timelineHeader(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Rectangle()
                .fill(HayReelTheme.surface.opacity(0.9))
                .frame(width: width, height: 44)
            ForEach(timeline.ticks) { tick in
                Text(tick.date.formatted(date: .omitted, time: .shortened))
                    .font(.caption.weight(tick.isHour ? .bold : .regular))
                    .foregroundStyle(tick.isHour ? HayReelTheme.textPrimary : HayReelTheme.textSecondary)
                    .offset(x: timeline.x(for: tick.date) + 6)
            }
            nowNeedle(height: 44)
        }
        .frame(width: width, height: 44, alignment: .leading)
        .clipped()
    }

    private func nowNeedle(height: CGFloat) -> some View {
        Rectangle()
            .fill(HayReelTheme.live)
            .frame(width: 2, height: height)
            .offset(x: timeline.x(for: now))
    }

    private var zapBar: some View {
        let focused = session.channels.first { $0.id == focusedChannelID }
            ?? session.visibleChannels.first { $0.id == focusedChannelID }
        return HayReelChannelZapBar(
            channel: focused,
            program: focused.flatMap { session.currentProgram(for: $0, at: now) },
            isFavorite: focused.map(session.isFavorite) ?? false,
            onPrevious: { session.zap(offset: -1) },
            onTune: {
                if let channel = focused {
                    session.tune(to: channel)
                }
            },
            onNext: { session.zap(offset: 1) },
            onFavorite: {
                if let channel = focused {
                    session.toggleFavorite(channel)
                }
            }
        )
        .padding(.horizontal, 60)
        .padding(.vertical, 18)
        .background(HayReelTheme.surface.opacity(0.95))
        .focusSection()
    }
}

private struct HayReelFocusedChannelKey: PreferenceKey {
    static var defaultValue: String?
    static func reduce(value: inout String?, nextValue: () -> String?) {
        if let next = nextValue() { value = next }
    }
}

private struct HayReelFocusedChannelIDKey: FocusedValueKey {
    typealias Value = String
}

extension FocusedValues {
    var hayReelFocusedChannelID: String? {
        get { self[HayReelFocusedChannelIDKey.self] }
        set { self[HayReelFocusedChannelIDKey.self] = newValue }
    }
}
