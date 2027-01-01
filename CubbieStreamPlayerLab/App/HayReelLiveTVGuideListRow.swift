import SwiftUI

struct HayReelLiveTVGuideListEntry: Equatable {
    let currentTitle: String?
    let progress: Double?
    let upcomingTitle: String?
    let upcomingStart: Date?
    let thenTitle: String?
    let thenStart: Date?
}

struct HayReelLiveTVGuideListRow: View, Equatable {
    let channel: IPTVChannel
    let entry: HayReelLiveTVGuideListEntry
    let isPlaying: Bool
    let isGuideLoading: Bool
    let onTune: () -> Void

    static func == (lhs: HayReelLiveTVGuideListRow, rhs: HayReelLiveTVGuideListRow) -> Bool {
        lhs.channel == rhs.channel
            && lhs.entry == rhs.entry
            && lhs.isPlaying == rhs.isPlaying
            && lhs.isGuideLoading == rhs.isGuideLoading
    }

    var body: some View {
        Button(action: onTune) {
            HStack(alignment: .top, spacing: 10) {
                IPTVChannelArtwork(channel: channel)
                    .frame(width: 44, height: 36)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(channel.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HayReelColor.onSurface)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if isPlaying {
                            Image(systemName: "play.fill")
                                .font(.caption)
                                .foregroundStyle(HayReelColor.onSurface)
                                .accessibilityHidden(true)
                        }
                    }
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(HayReelColor.secondaryText)
                        .lineLimit(1)
                    if showsProgress, let progress = entry.progress {
                        HayReelProgressBar(value: progress)
                    }
                    if let upNext = upNextCaption {
                        Text(upNext)
                            .font(.caption2)
                            .foregroundStyle(HayReelColor.secondaryText)
                            .lineLimit(1)
                    }
                    if let thenCaption {
                        Text(thenCaption)
                            .font(.caption2)
                            .foregroundStyle(HayReelColor.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: LiveTVGuideRowAnchor.listHeight, alignment: .leading)
            .background {
                ZStack {
                    HayReelColor.background
                    if isPlaying { HayReelColor.onSurface.opacity(0.08) }
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(HayReelColor.outline).frame(height: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("liveTVWatchGuideListRow.\(channel.id)")
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Plays this channel")
        .accessibilityAddTraits(isPlaying ? [.isButton, .isSelected] : .isButton)
    }

    private var trimmedTitle: String? {
        let title = entry.currentTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? nil : title
    }

    private var statusText: String {
        trimmedTitle ?? (isGuideLoading ? "Loading guide…" : "No guide information")
    }

    private var showsProgress: Bool {
        trimmedTitle != nil && entry.progress?.isFinite == true
    }

    private var upNextCaption: String? {
        HayReelLiveTVPresentation.upNextCaption(title: entry.upcomingTitle, start: entry.upcomingStart)
    }

    private var thenCaption: String? {
        HayReelLiveTVPresentation.thenCaption(title: entry.thenTitle, start: entry.thenStart)
    }

    private var accessibilityLabel: String {
        var parts = [channel.name, statusText]
        if let upNextCaption { parts.append(upNextCaption) }
        if let thenCaption { parts.append(thenCaption) }
        return parts.joined(separator: ", ")
    }
}
