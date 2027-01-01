import SwiftUI

// HayReel guide-list presentation. Keep the existing row contract so the guide still owns
// paging, channel identity, EPG selection, and tuning.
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

    // Tuning is routed by the parent guide using the channel ID, not by a closure comparison.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.channel == rhs.channel && lhs.entry == rhs.entry && lhs.isPlaying == rhs.isPlaying
            && lhs.isGuideLoading == rhs.isGuideLoading
    }

    var body: some View {
        Button(action: onTune) {
            HStack(alignment: .top, spacing: 12) {
                IPTVChannelArtwork(channel: channel)
                    .frame(width: 44, height: 36)
                VStack(alignment: .leading, spacing: 5) {
                    Text(channel.name).font(.subheadline.bold()).lineLimit(2)
                    schedule
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isPlaying {
                    Image(systemName: "play.circle.fill")
                        .foregroundStyle(IPTVPalette.highlight)
                        .accessibilityHidden(true)
                }
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(IPTVPalette.textPrimary)
            .padding(12)
            .frame(minHeight: 44)
            .background(isPlaying ? IPTVPalette.accent.opacity(0.15) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Divider().allowsHitTesting(false) }
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Plays this channel")
        .accessibilityAddTraits(isPlaying ? .isSelected : [])
        .accessibilityIdentifier("liveTVWatchGuideListRow.\(channel.id)")
    }

    @ViewBuilder private var schedule: some View {
        Text(programStatus)
            .font(.footnote)
            .foregroundStyle(entry.currentTitle == nil ? IPTVPalette.textSecondary : IPTVPalette.textPrimary)
            .lineLimit(2)
        if entry.currentTitle != nil, let elapsed = entry.progress, elapsed.isFinite {
            ProgressView(value: min(1, max(0, elapsed)))
                .progressViewStyle(.linear)
                .tint(IPTVPalette.highlight)
                .accessibilityHidden(true)
        }
        ForEach(Array(following.enumerated()), id: \.offset) { _, caption in
            Text(caption).font(.caption).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
        }
    }

    private var programStatus: String {
        entry.currentTitle ?? (isGuideLoading ? "Loading guide…" : "No guide information")
    }

    private var following: [String] {
        [
            HayReelLiveTVPresentation.upNextCaption(title: entry.upcomingTitle, start: entry.upcomingStart),
            HayReelLiveTVPresentation.thenCaption(title: entry.thenTitle, start: entry.thenStart)
        ].compactMap { $0 }
    }

    private var accessibilityText: String {
        ([isPlaying ? "\(channel.name), playing now" : channel.name, programStatus] + following)
            .joined(separator: ", ")
    }
}
