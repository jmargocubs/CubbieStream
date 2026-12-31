import SwiftUI

/// In-player Live TV Guide list for Apple TV (pinned player stays mounted).
/// Fresh focus UI over shared EPG helpers — tune neighbors without leaving playback.
struct HayReelLiveWatchGuidePanel: View {
    let channels: [IPTVChannel]
    let allChannels: [IPTVChannel]
    let categories: [IPTVCategory]
    let favoriteIDs: Set<String>
    let currentChannelID: String?
    let now: Date
    let currentProgram: (IPTVChannel) -> EPGProgram?
    let isFavorite: (IPTVChannel) -> Bool
    let onSelect: (IPTVChannel) -> Void
    let onFavorite: (IPTVChannel) -> Void
    let onOpenFullGuide: () -> Void

    @State private var categoryFilter: String?
    @State private var showsCategoryPicker = false

    private var visibleChannels: [IPTVChannel] {
        guard let categoryFilter else { return channels }
        let filtered = allChannels.filter { $0.category == categoryFilter }
        if filtered.isEmpty { return channels }
        // Keep the watching channel in the skim when it leaves the category window.
        if let currentChannelID,
           let current = allChannels.first(where: { $0.id == currentChannelID }),
           current.category != categoryFilter,
           !filtered.contains(where: { $0.id == current.id }) {
            return Array(([current] + filtered).prefix(24))
        }
        return Array(filtered.prefix(24))
    }

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Guide")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(HayReelTheme.textPrimary)
                    Spacer()
                    Button {
                        showsCategoryPicker = true
                    } label: {
                        Label(
                            HayReelLiveTVPresentation.categoriesButtonTitle(
                                selected: categoryFilter
                            ),
                            systemImage: HayReelLiveTVPresentation.categoriesButtonSystemImage(
                                hasSelection: categoryFilter != nil
                            )
                        )
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(
                        HayReelLiveTVPresentation.categoriesButtonAccessibilityLabel(
                            selected: categoryFilter
                        )
                    )
                    .accessibilityIdentifier("hayreel.live.watch.guide.categories")
                    Button(action: onOpenFullGuide) {
                        Label("Full Guide", systemImage: "list.bullet.rectangle")
                    }
                    .buttonStyle(.bordered)
                }

                if visibleChannels.isEmpty {
                    Text("No nearby channels in the lineup.")
                        .font(.title3)
                        .foregroundStyle(HayReelTheme.textSecondary)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(visibleChannels) { channel in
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

            if showsCategoryPicker {
                HayReelLiveTVCategoryPickerOverlay(
                    categories: categories,
                    channels: allChannels,
                    favoriteIDs: favoriteIDs,
                    selected: categoryFilter,
                    onSelect: { choice in
                        categoryFilter = choice
                    },
                    onClose: { showsCategoryPicker = false }
                )
                .transition(.opacity)
                .zIndex(10)
            }
        }
        .animation(.easeOut(duration: 0.18), value: showsCategoryPicker)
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
