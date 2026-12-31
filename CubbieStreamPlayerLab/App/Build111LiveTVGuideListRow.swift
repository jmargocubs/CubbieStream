import SwiftUI

// Direct port: Kyro Build 111 LiveTVGuideView.swift, 840a9406807043bf81a235b17f054ce6850efd02.
struct Build111LiveTVEmbeddedGuideListEntry: Equatable {
    let currentTitle: String?
    let progress: Double?
    let upcomingTitle: String?
    let upcomingStart: Date?
    let thenTitle: String?
    let thenStart: Date?
}

struct Build111LiveTVEmbeddedGuideListRow: View, Equatable {
    let channel: IPTVChannel
    let entry: Build111LiveTVEmbeddedGuideListEntry
    let isPlaying: Bool
    let isGuideLoading: Bool
    let onTune: () -> Void

    /// `onTune` is left out: it always tunes this row's channel through the same guide.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.channel == rhs.channel && lhs.entry == rhs.entry && lhs.isPlaying == rhs.isPlaying
            && lhs.isGuideLoading == rhs.isGuideLoading
    }

    var body: some View {
        Button(action: onTune) {
            HStack(alignment: .top, spacing: 10) {
                Build111LiveTVLogoMark(channel: channel, size: CGSize(width: 44, height: 36))
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    Text(channel.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isPlaying ? Build111LiveTVAccent.primaryText : IPTVPalette.textPrimary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let title = entry.currentTitle {
                        Text(title)
                            .font(.footnote)
                            .foregroundStyle(IPTVPalette.textPrimary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        progress
                    } else {
                        Text(isGuideLoading ? "Loading guide…" : "No guide information")
                            .font(.footnote)
                            .foregroundStyle(IPTVPalette.textSecondary)
                    }
                    if let upcoming = HayReelLiveTVPresentation.upNextCaption(
                        title: entry.upcomingTitle, start: entry.upcomingStart
                    ) {
                        Text(upcoming)
                            .font(.caption)
                            .foregroundStyle(IPTVPalette.textSecondary)
                            .lineLimit(1)
                    }
                    if let then = HayReelLiveTVPresentation.thenCaption(
                        title: entry.thenTitle, start: entry.thenStart
                    ) {
                        Text(then)
                            .font(.caption)
                            .foregroundStyle(IPTVPalette.textSecondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background { if isPlaying { Build111LiveTVAccent.primary.opacity(0.16) } }
            .overlay(alignment: .leading) {
                if isPlaying { Rectangle().fill(Build111LiveTVAccent.primaryText).frame(width: 3) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Divider().opacity(0.45) }
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Plays this channel")
        .accessibilityAddTraits(isPlaying ? .isSelected : [])
        .accessibilityIdentifier("liveTVWatchGuideListRow.\(channel.id)")
    }

    private var progress: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(Build111LiveTVAccent.primaryText)
                    .frame(width: max(4, proxy.size.width * (entry.progress ?? 0)))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private var accessibilityText: String {
        var parts = [isPlaying ? "\(channel.name), playing now" : channel.name]
        if let title = entry.currentTitle { parts.append(title) }
        if let upcoming = HayReelLiveTVPresentation.upNextCaption(
            title: entry.upcomingTitle, start: entry.upcomingStart
        ) {
            parts.append(upcoming)
        }
        if let then = HayReelLiveTVPresentation.thenCaption(
            title: entry.thenTitle, start: entry.thenStart
        ) {
            parts.append(then)
        }
        return parts.joined(separator: ", ")
    }
}
