import SwiftUI

/// List-only cue cache. Not `IPTVGuideCellCache`. At most 96 entries, keyed by channel id.
/// Dropped when the guide revision or the current minute changes. The least recently used entry
/// is the oldest one evicted past 96.
private final class GuideListCueCache {
    static let capacity = 96

    private struct Key: Equatable {
        let revision: Int
        let minute: Int
    }

    private var key: Key?
    private var storage: [String: HayReelLiveTVGuideListEntry] = [:]
    /// Most recently used first.
    private var recency: [String] = []

    func entry(for channel: IPTVChannel, revision: Int, now: Date,
               programs: () -> [EPGProgram]) -> HayReelLiveTVGuideListEntry {
        let key = Key(revision: revision, minute: Int(now.timeIntervalSince1970) / 60)
        if key != self.key {
            self.key = key
            storage.removeAll(keepingCapacity: true)
            recency.removeAll(keepingCapacity: true)
        }
        if let cached = storage[channel.id] {
            touch(channel.id)
            return cached
        }
        let cue = HayReelLiveTVPresentation.guideNowCue(programs: programs(), at: now)
        let made = HayReelLiveTVGuideListEntry(
            currentTitle: cue.nowTitle.isEmpty ? nil : cue.nowTitle,
            progress: cue.current == nil ? nil : cue.progress(at: now),
            upcomingTitle: cue.upNext?.title,
            upcomingStart: cue.upNext?.startDate,
            thenTitle: cue.then?.title,
            thenStart: cue.then?.startDate)
        storage[channel.id] = made
        touch(channel.id)
        if storage.count > Self.capacity, let oldest = recency.popLast() {
            storage.removeValue(forKey: oldest)
        }
        return made
    }

    private func touch(_ channelID: String) {
        if let index = recency.firstIndex(of: channelID) { recency.remove(at: index) }
        recency.insert(channelID, at: 0)
    }
}

struct IPTVGuideListView: View {
    let service: IPTVService
    let model: IPTVGuideModel
    let tracker: IPTVGuideScrollTracker
    @Binding var position: ScrollPosition
    let playingChannelID: String?
    let onTune: (IPTVChannel) -> Void

    @State private var cache = GuideListCueCache()
    @State private var now = Date.now
    @State private var detail: IPTVGuideDetail?
    @State private var pendingWatch = IPTVGuideListPendingWatch()

    var body: some View {
        list
            .background(HayReelColor.background)
            .background {
                TimelineView(.everyMinute) { context in
                    Color.clear.onChange(of: context.date, initial: true) { _, date in
                        now = date
                    }
                }
            }
            .onChange(of: model.restoreRequest, initial: true) { _, request in
                guard let request else { return }
                Task { @MainActor in
                    await Task.yield()
                    guard model.restoreRequest == request else { return }
                    tracker.restoredLeadingTime = request.leadingTime
                    if let index = request.rowIndex {
                        position.scrollTo(y: CGFloat(index) * LiveTVGuideRowAnchor.listHeight)
                    }
                    model.consumeRestore(request)
                }
            }
            .sheet(item: $detail, onDismiss: tuneIfRequested) { item in
                IPTVProgramDetailView(detail: item) {
                    pendingWatch.channel = item.channel
                    detail = nil
                }
            }
    }

    private var list: some View {
        let revision = service.guideRevision
        let loading = isGuideLoading
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(model.visibleRows) { channel in
                    let entry = cache.entry(for: channel, revision: revision, now: now) {
                        service.programs(for: channel, from: now)
                    }
                    let isFavorite = model.favoriteIDs.contains(channel.id)
                    HayReelLiveTVGuideListRow(
                        channel: channel,
                        entry: entry,
                        isPlaying: playingChannelID == channel.id,
                        isGuideLoading: loading,
                        onTune: { onTune(channel) }
                    )
                    .equatable()
                    .frame(minHeight: LiveTVGuideRowAnchor.listHeight)
                    .contextMenu {
                        Button {
                            model.toggleFavorite(channel, service: service)
                        } label: {
                            Label(isFavorite ? "Remove Favorite" : "Add Favorite",
                                  systemImage: isFavorite ? "star.slash" : "star")
                        }
                    }
                    .onAppear { model.rowAppeared(channel) }
                }
            }
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
            tracker.listOffset = offset
        }
        .accessibilityIdentifier("iptv.guide.list")
    }

    private var isGuideLoading: Bool {
        if let progress = service.importProgress, progress.providerID == service.selectedProviderID, progress.guide == .loading {
            return true
        }
        return service.guideStatus(for: service.selectedProviderID)?.state == .importing
    }

    private func tuneIfRequested() {
        guard let channel = pendingWatch.channel else { return }
        pendingWatch.channel = nil
        onTune(channel)
    }
}

private final class IPTVGuideListPendingWatch {
    var channel: IPTVChannel?
}
