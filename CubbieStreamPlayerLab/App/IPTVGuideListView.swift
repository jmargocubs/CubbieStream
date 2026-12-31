import SwiftUI

// Adapted from Kyro-original LiveTVGuideListSupport.swift (jmargocubs/Kyro
// @ 840a9406807043bf81a235b17f054ce6850efd02, original iOS Build 111):
// one minute/revision-scoped, 96-row LRU and point-based
// positioning instead of resolving offscreen row IDs.
private final class IPTVGuideListEntryCache {
    private var revision: Int?
    private var minute: Int?
    private var entries: [String: Entry] = [:]
    private var recency: [String] = []

    struct Entry {
        var current: EPGProgram?
        var next: EPGProgram?
        var then: EPGProgram?
    }

    func entry(channel: IPTVChannel, revision: Int, now: Date, load: () -> [EPGProgram]) -> Entry {
        let minute = Int(now.timeIntervalSinceReferenceDate / 60)
        if self.revision != revision || self.minute != minute {
            self.revision = revision
            self.minute = minute
            entries.removeAll(keepingCapacity: true)
            recency.removeAll(keepingCapacity: true)
        }
        let result: Entry
        if let cached = entries[channel.id] {
            result = cached
            recency.removeAll { $0 == channel.id }
        } else {
            let cue = HayReelLiveTVPresentation.guideNowCue(programs: load(), at: now)
            result = Entry(current: cue.current, next: cue.upNext, then: cue.then)
            entries[channel.id] = result
        }
        recency.append(channel.id)
        if recency.count > 96 { entries.removeValue(forKey: recency.removeFirst()) }
        return result
    }
}
struct IPTVGuideListView: View {
    let service: IPTVService
    let model: IPTVGuideModel
    let tracker: IPTVGuideScrollTracker
    @Binding var position: ScrollPosition
    let playingChannelID: String?
    let onTune: (IPTVChannel) -> Void
    @State private var entries = IPTVGuideListEntryCache()
    @State private var detail: IPTVGuideDetail?
    @State private var pendingTune: IPTVChannel?

    var body: some View {
        let revision = service.guideRevision
        TimelineView(.everyMinute) { context in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.visibleRows) { channel in
                        let entry = entries.entry(channel: channel, revision: revision, now: context.date) {
                            service.programs(for: channel, from: context.date)
                        }
                        row(channel, entry: entry, now: context.date)
                            .onAppear { model.rowAppeared(channel) }
                    }
                }
            }
            .scrollPosition($position)
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
                tracker.listOffset = offset
            }
        }
        .accessibilityIdentifier("iptv.guide.list")
        .onChange(of: model.restoreRequest, initial: true) { _, request in
            guard let request else { return }
            tracker.restoredLeadingTime = request.leadingTime
            if let index = request.rowIndex {
                position.scrollTo(y: CGFloat(index) * LiveTVGuideRowAnchor.listHeight)
            }
            model.consumeRestore(request)
        }
        .sheet(item: $detail, onDismiss: {
            if let pendingTune { onTune(pendingTune); self.pendingTune = nil }
        }) { detail in
            IPTVProgramDetailView(detail: detail) {
                pendingTune = detail.channel
                self.detail = nil
            }
        }
    }

    private func row(_ channel: IPTVChannel, entry: IPTVGuideListEntryCache.Entry, now: Date) -> some View {
        Build111LiveTVEmbeddedGuideListRow(
            channel: channel,
            entry: Build111LiveTVEmbeddedGuideListEntry(
                currentTitle: entry.current?.title,
                progress: entry.current.map { IPTVGuideProgramText.progress($0, at: now) },
                upcomingTitle: entry.next?.title,
                upcomingStart: entry.next?.startDate,
                thenTitle: entry.then?.title,
                thenStart: entry.then?.startDate),
            isPlaying: playingChannelID == channel.id, isGuideLoading: service.isLoading,
            onTune: { onTune(channel) })
            .equatable()
            .frame(minHeight: LiveTVGuideRowAnchor.listHeight)
            .contextMenu {
                Button(model.favoriteIDs.contains(channel.id) ? "Remove from Favorites" : "Add to Favorites",
                       systemImage: "star") { model.toggleFavorite(channel, service: service) }
            }
    }
}
