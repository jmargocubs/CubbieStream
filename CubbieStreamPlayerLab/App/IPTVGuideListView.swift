import SwiftUI

// Adapted from Kyro-original LiveTVGuideListSupport.swift (jmargocubs/Kyro
// @ ae62d49f): one minute/revision-scoped, 96-row LRU and point-based
// positioning instead of resolving offscreen row IDs.
private final class IPTVGuideListEntryCache {
    private var revision: Int?
    private var minute: Int?
    private var entries: [String: Entry] = [:]
    private var recency: [String] = []

    struct Entry {
        var current: EPGProgram?
        var next: EPGProgram?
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
            let programs = load()
            result = Entry(current: programs.first { $0.isCurrent(at: now) },
                           next: programs.first { $0.startDate > now })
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
    let nativeDock: Bool
    let onScrollRange: (TabDockScrollRange) -> Void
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
                .tabDockScrollContent(enabled: nativeDock)
            }
            .reportsTabDockScrollRange(nativeDock ? onScrollRange : nil)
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
        let favorite = model.favoriteIDs.contains(channel.id)
        let playing = playingChannelID == channel.id
        return HStack(spacing: 10) {
            Button { onTune(channel) } label: {
                IPTVChannelArtwork(channel: channel).frame(width: 54, height: 44)
                    .overlay(alignment: .bottomTrailing) {
                        if playing {
                            Image(systemName: "speaker.wave.2.fill").font(.caption2)
                                .padding(3).background(IPTVPalette.surface, in: Circle())
                        }
                    }
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Watch \(channel.name)")
            VStack(alignment: .leading, spacing: 3) {
                Button { onTune(channel) } label: {
                    Text(channel.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        .foregroundStyle(playing ? IPTVPalette.highlight : IPTVPalette.textPrimary)
                }.buttonStyle(.plain)
                if let current = entry.current {
                    programButton(current, channel: channel, prefix: "Now")
                    SiloProgressBar(value: IPTVGuideProgramText.progress(current, at: now)).frame(maxWidth: 145)
                } else {
                    Text("No program airing in guide").font(.caption).foregroundStyle(IPTVPalette.textSecondary)
                        .lineLimit(1)
                }
                if let next = entry.next { programButton(next, channel: channel, prefix: "Next") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { model.toggleFavorite(channel, service: service) } label: {
                Image(systemName: favorite ? "star.fill" : "star")
                    .foregroundStyle(favorite ? IPTVPalette.highlight : IPTVPalette.textSecondary)
                    .frame(width: 44, height: 44)
            }.buttonStyle(.plain)
                .accessibilityLabel(favorite ? "Remove \(channel.name) from Favorites" : "Add \(channel.name) to Favorites")
        }
        .padding(.horizontal, 16)
        .frame(height: LiveTVGuideRowAnchor.listHeight)
        .background(playing ? IPTVPalette.accent.opacity(0.12) : .clear)
        .overlay(alignment: .bottom) { Divider().padding(.leading, 80) }
    }

    private func programButton(_ program: EPGProgram, channel: IPTVChannel, prefix: String) -> some View {
        let start = program.startDate.formatted(date: .omitted, time: .shortened)
        let end = program.endDate.formatted(date: .omitted, time: .shortened)
        return Button {
            detail = IPTVGuideDetail(channel: channel, program: program)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(prefix) · \(program.title)").font(.caption.weight(.medium)).lineLimit(1)
                Text("\(start)–\(end)").font(.caption2).lineLimit(1)
            }
            .foregroundStyle(IPTVPalette.textSecondary)
        }.buttonStyle(.plain)
    }
}

// Layout adapted from Kyro-original LiveTVHomeContent.swift's
// LiveTVContinueCard: logo stage, bottom gradient, live time and elapsed bar.
struct LiveTVContinueCard: View {
    let channel: IPTVChannel
    let program: EPGProgram?
    let now: Date

    var body: some View {
        ZStack(alignment: .bottom) {
            IPTVPalette.surface
            IPTVChannelArtwork(channel: channel)
                .frame(width: 96, height: 56)
                .frame(maxHeight: .infinity, alignment: .top).padding(.top, 18)
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(program?.title ?? channel.name).font(.headline).lineLimit(1)
                        Text(program.map {
                            "\(channel.name) · \($0.startDate.formatted(date: .omitted, time: .shortened))–\($0.endDate.formatted(date: .omitted, time: .shortened))"
                        } ?? "Live · \(channel.category)")
                            .font(.footnote).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.fill").font(.caption.weight(.bold)).foregroundStyle(.black)
                        .frame(width: 32, height: 32).background(.white, in: Circle())
                }
                if let program { SiloProgressBar(value: IPTVGuideProgramText.progress(program, at: now)) }
            }
            .padding(14)
        }
        .foregroundStyle(.white)
        .frame(width: 252, height: 142)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.08)))
        .accessibilityElement(children: .combine)
    }
}
