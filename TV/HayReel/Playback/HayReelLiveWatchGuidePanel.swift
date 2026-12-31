import SwiftUI

/// In-player Live TV Guide list for Apple TV (pinned player stays mounted).
/// Fresh focus UI over shared EPG helpers — tune neighbors without leaving playback.
struct HayReelLiveWatchGuidePanel: View {
    let channels: [IPTVChannel]
    let currentChannelID: String?
    let now: Date
    let currentProgram: (IPTVChannel) -> EPGProgram?
    let isFavorite: (IPTVChannel) -> Bool
    let onSelect: (IPTVChannel) -> Void
    let onFavorite: (IPTVChannel) -> Void
    let onOpenFullGuide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Guide")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Spacer()
                Button(action: onOpenFullGuide) {
                    Label("Full Guide", systemImage: "list.bullet.rectangle")
                }
                .buttonStyle(.bordered)
            }

            if channels.isEmpty {
                Text("No nearby channels in the lineup.")
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(channels) { channel in
                            row(channel)
                        }
                    }
                }
                .frame(maxHeight: 420)
            }
        }
        .padding(28)
        .frame(maxWidth: 760, alignment: .leading)
        .background(HayReelTheme.surface.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(HayReelTheme.border, lineWidth: 1)
        )
        .focusSection()
    }

    private func row(_ channel: IPTVChannel) -> some View {
        let selected = channel.id == currentChannelID
        let program = currentProgram(channel)
        return Button {
            onSelect(channel)
        } label: {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(channel.number.map { "#\($0)" } ?? "—")
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(selected ? HayReelTheme.live : HayReelTheme.accent)
                        Text(channel.name)
                            .font(.headline)
                            .foregroundStyle(HayReelTheme.textPrimary)
                            .lineLimit(1)
                        if selected {
                            Text("WATCHING")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(HayReelTheme.live)
                        }
                    }
                    Text(program?.title ?? "No listing")
                        .font(.callout)
                        .foregroundStyle(HayReelTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isFavorite(channel) {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(HayReelTheme.highlight)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(
                selected ? HayReelTheme.surfaceElevated : HayReelTheme.surface.opacity(0.65),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.card)
        .contextMenu {
            Button {
                onSelect(channel)
            } label: {
                Label("Watch", systemImage: "play.fill")
            }
            Button {
                onFavorite(channel)
            } label: {
                Label(
                    isFavorite(channel) ? "Unfavorite" : "Favorite",
                    systemImage: isFavorite(channel) ? "star.slash" : "star"
                )
            }
        }
    }
}
