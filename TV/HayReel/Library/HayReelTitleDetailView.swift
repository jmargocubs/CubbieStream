import SwiftUI

/// Focus-first title / collection detail for Apple TV.
/// Play and resume always route through `HayReelSession` → AetherEngine.
struct HayReelTitleDetailView: View {
    @Environment(HayReelSession.self) private var session
    let route: HayReelLibraryDetailRoute

    var body: some View {
        ZStack {
            HayReelBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    switch content {
                    case .item(let item):
                        itemHeader(item)
                        actionRow(for: item)
                        if item.kind == .series {
                            episodeShelf(for: item)
                        }
                        metadata(for: item)
                    case .collection(let collection, let members):
                        collectionHeader(collection)
                        memberShelf(members)
                    case .missing:
                        Text("This title is no longer available.")
                            .font(.title2)
                            .foregroundStyle(HayReelTheme.textSecondary)
                    }
                    closeRow
                }
                .padding(60)
            }
        }
        .onExitCommand {
            session.dismissLibraryDetail()
        }
    }

    private enum Content {
        case item(MediaItem)
        case collection(MediaCollection, members: [MediaItem])
        case missing
    }

    private var content: Content {
        switch route {
        case .item(let id):
            if let item = session.libraryItem(id: id) {
                return .item(item)
            }
            return .missing
        case .collection(let id):
            if let collection = session.collection(id: id) {
                return .collection(collection, members: session.collectionMembers(id: id))
            }
            return .missing
        }
    }

    private func itemHeader(_ item: MediaItem) -> some View {
        HStack(alignment: .top, spacing: 36) {
            posterBlock(accent: item.accent, systemImage: item.kind == .series ? "play.tv" : "film")
            VStack(alignment: .leading, spacing: 14) {
                Text(item.kind.rawValue.uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HayReelTheme.accent)
                Text(item.title)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(HayReelTheme.textPrimary)
                Text(detailLine(for: item))
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
                if let overview = item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.body)
                        .foregroundStyle(HayReelTheme.textPrimary)
                        .frame(maxWidth: 900, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
        }
        .focusSection()
    }

    private func collectionHeader(_ collection: MediaCollection) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("COLLECTION")
                .font(.caption.weight(.bold))
                .foregroundStyle(HayReelTheme.accent)
            Text(collection.title)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            if let overview = collection.overview {
                Text(overview)
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .frame(maxWidth: 900, alignment: .leading)
            }
        }
        .focusSection()
    }

    private func posterBlock(accent: String, systemImage: String) -> some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Self.color(from: accent) ?? HayReelTheme.accent,
                        HayReelTheme.surface,
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: HayReelTheme.posterWidth, height: HayReelTheme.posterHeight)
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: 48))
                    .foregroundStyle(HayReelTheme.textPrimary.opacity(0.4))
            }
    }

    private func actionRow(for item: MediaItem) -> some View {
        HStack(spacing: 20) {
            if item.kind == .movie || item.kind == .episode {
                Button {
                    session.playLibrary(item: item)
                } label: {
                    Label(
                        item.resumePositionTicks > 0 ? "Resume" : "Play",
                        systemImage: "play.fill"
                    )
                    .frame(minWidth: 180, minHeight: 64)
                }
                .buttonStyle(.borderedProminent)

                if item.resumePositionTicks > 0 {
                    Button {
                        session.playLibrary(item: item.startingOver())
                    } label: {
                        Label("Start Over", systemImage: "backward.end.fill")
                            .frame(minWidth: 180, minHeight: 64)
                    }
                    .buttonStyle(.bordered)
                }
            }

            if item.kind == .movie || item.kind == .episode {
                downloadButton(for: item)
                Button {
                    session.createWatchParty(from: item)
                } label: {
                    Label("Watch Together", systemImage: "person.3.fill")
                        .frame(minWidth: 200, minHeight: 64)
                }
                .buttonStyle(.bordered)
            }

            Button {
                session.toggleLibraryFavorite(item)
            } label: {
                Label(
                    session.isLibraryFavorite(item) ? "Unfavorite" : "Favorite",
                    systemImage: session.isLibraryFavorite(item) ? "star.slash" : "star"
                )
                .frame(minWidth: 180, minHeight: 64)
            }
            .buttonStyle(.bordered)
        }
        .focusSection()
    }

    @ViewBuilder
    private func downloadButton(for item: MediaItem) -> some View {
        if let download = session.download(forItemID: item.id) {
            switch download.status {
            case .ready:
                Button {
                    session.selectedTab = .downloads
                    session.dismissLibraryDetail()
                } label: {
                    Label("Downloaded", systemImage: "checkmark.circle.fill")
                        .frame(minWidth: 180, minHeight: 64)
                }
                .buttonStyle(.bordered)
            case .downloading, .queued:
                Button {
                    session.selectedTab = .downloads
                    session.dismissLibraryDetail()
                } label: {
                    Label("Downloading \(download.percentLabel)", systemImage: "arrow.down.circle")
                        .frame(minWidth: 220, minHeight: 64)
                }
                .buttonStyle(.bordered)
            case .paused, .failed:
                Button {
                    session.resumeDownload(id: download.id)
                } label: {
                    Label(download.status == .failed ? "Retry Download" : "Resume Download",
                          systemImage: "arrow.clockwise")
                        .frame(minWidth: 200, minHeight: 64)
                }
                .buttonStyle(.bordered)
            }
        } else {
            Button {
                session.enqueueDownload(item)
            } label: {
                Label("Download", systemImage: "arrow.down.circle")
                    .frame(minWidth: 180, minHeight: 64)
            }
            .buttonStyle(.bordered)
        }
    }

    private func episodeShelf(for series: MediaItem) -> some View {
        let episodes = session.episodes(forSeriesID: series.id)
        return HayReelLibraryShelf(
            title: "Episodes",
            subtitle: episodes.isEmpty ? "No episodes in the catalog yet." : "\(episodes.count) episodes"
        ) {
            ForEach(episodes) { episode in
                HayReelPosterCard(
                    title: episode.title,
                    subtitle: episode.subtitle,
                    badge: episode.resumePositionTicks > 0 ? "RESUME" : nil,
                    accentHex: episode.accent
                ) {
                    session.playLibrary(item: episode)
                }
            }
        }
    }

    private func memberShelf(_ members: [MediaItem]) -> some View {
        HayReelLibraryShelf(
            title: "In This Collection",
            subtitle: members.isEmpty ? "No titles linked yet." : nil
        ) {
            ForEach(members) { item in
                HayReelPosterCard(
                    title: item.title,
                    subtitle: item.year.map(String.init) ?? item.subtitle,
                    accentHex: item.accent
                ) {
                    session.openLibraryDetail(itemID: item.id)
                }
            }
        }
    }

    private func metadata(for item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HayReelSectionHeader(title: "Details")
            if !item.genres.isEmpty {
                Text(item.genres.joined(separator: " · "))
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            if let rating = item.rating {
                Text(String(format: "Rating %.1f", rating))
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
            if item.kind == .series, let unplayed = item.unplayedItemCount {
                Text("\(unplayed) unwatched")
                    .foregroundStyle(HayReelTheme.textSecondary)
            }
        }
        .focusSection()
    }

    private var closeRow: some View {
        Button {
            session.dismissLibraryDetail()
        } label: {
            Label("Close", systemImage: "xmark")
                .frame(minWidth: 160, minHeight: 64)
        }
        .buttonStyle(.bordered)
        .focusSection()
    }

    private func detailLine(for item: MediaItem) -> String {
        var parts: [String] = []
        if let year = item.year { parts.append(String(year)) }
        if let runtime = item.runtimeMinutes { parts.append("\(runtime) min") }
        if !item.subtitle.isEmpty { parts.append(item.subtitle) }
        return parts.joined(separator: " · ")
    }

    private static func color(from hex: String) -> Color? {
        guard hex.hasPrefix("#"), hex.count == 7 else { return nil }
        let raw = hex.dropFirst()
        guard let value = UInt64(raw, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        return Color(red: r, green: g, blue: b)
    }
}
