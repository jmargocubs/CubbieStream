import SwiftUI

// Provenance (Kyro X Live TV guide, original Kyro iOS Build 111 restoration)
// The two-axis EPG grid (pinned time header, pinned channel column, windowed lazily built rows,
// leading-edge title pinning, program cell states) and the category picker / program detail layouts
// were adapted from the Kyro-original donor; GuideRow and GuideProgramCell are now direct ports
// from jmargocubs/Kyro @ 840a9406807043bf81a235b17f054ce6850efd02 (Build 111)
// (Guide/LiveTVGuideView.swift, Guide/LiveTVCategoryBrowser.swift). Colors come from KyroTheme through
// IPTVPalette; no Silo-derived (AGPL) code, colors, marks or branding is used. The grid reads
// IPTVService and reports taps; playback stays in PlaybackCoordinator.startLive.

// MARK: - Channel artwork

/// A channel logo that loads only while its row is on screen. Falls back to a tile with a TV glyph.
struct IPTVChannelArtwork: View {
    let channel: IPTVChannel

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(IPTVPalette.surface)
            if let url = channel.logoURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit().padding(4)
                    } else {
                        glyph
                    }
                }
            } else {
                glyph
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
    }

    private var glyph: some View {
        Image(systemName: "tv.fill").font(.title3).foregroundStyle(IPTVPalette.highlight)
    }
}

/// The grid's live scroll offset, written on scroll without invalidating any view.
final class IPTVGuideScrollTracker {
    var offset: CGPoint = .zero
    var listOffset: CGFloat = 0
    var timeline: IPTVGuideTimeline?
    var restoredLeadingTime: Date?

    /// The instant at the grid's leading edge, for saving the guide's time position.
    var leadingTime: Date? { restoredLeadingTime ?? timeline.map { $0.date(forX: offset.x) } }
}

private extension View {
    /// Keeps the view at the scroll view's leading edge plus `inset`, moving at most `maximum`.
    func pinnedToScrollLeading(inset: CGFloat = 0, maximum: CGFloat = .greatestFiniteMagnitude) -> some View {
        visualEffect { content, proxy in
            content.offset(x: min(max(0, inset - proxy.frame(in: .scrollView).minX), max(0, maximum)))
        }
    }
}

// MARK: - Grid

/// The EPG grid: a fixed channel column beside a horizontally scrolling time grid, one two-axis
/// scroll view with lazily built rows under a pinned time header. Only rows inside the model's
/// paging window exist, and each row builds only the programmes near the viewport.
struct IPTVGuideView: View {
    let service: IPTVService
    let model: IPTVGuideModel
    let tracker: IPTVGuideScrollTracker
    let playingChannelID: String?
    let isGuideLoading: Bool
    var initialRow = 0
    var metrics = IPTVGuideMetrics.regular
    let onTune: (IPTVChannel) -> Void
    @Environment(\.timeZone) private var timeZone
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var timeline = IPTVGuideTimeline(now: .now, timeZone: .current)
    @State private var cells = IPTVGuideCellCache()
    @State private var position = ScrollPosition(idType: String.self)
    @State private var span = IPTVGuideVisibleSpan(offsetX: 0, viewportWidth: 430, bucketWidth: 240)
    @State private var hasPlacedInitialPosition = false
    @State private var detail: IPTVGuideDetail?
    @State private var pendingTune: IPTVChannel?


    var body: some View {
        // `guideRevision` changes on every guide import, so a re-import that yields identical programme ids
        // (same count, same endpoints) still refreshes the rows.
        let revision = service.guideRevision
        VStack(spacing: 0) {
            grid(revision: revision)
        }
        .sheet(item: $detail, onDismiss: tunePending) { detail in
            IPTVProgramDetailView(detail: detail) {
                pendingTune = detail.channel
                self.detail = nil
            }
        }
        .overlay(alignment: .bottomTrailing) {
            IPTVGuideNowButton { scrollToNow() }.padding(14)
        }
        .onChange(of: timeline) { _, value in tracker.timeline = value }
        .onAppear {
            if timeline.timeZone != timeZone { timeline = IPTVGuideTimeline(now: .now, timeZone: timeZone) }
            guard !hasPlacedInitialPosition else { return }
            let previousTime = tracker.leadingTime
            tracker.restoredLeadingTime = nil
            tracker.timeline = timeline
            hasPlacedInitialPosition = true
            if let request = model.restoreRequest {
                restore(request)
            } else {
                let x = IPTVGuideRestore.offsetX(leadingTime: previousTime, timeline: timeline)
                    ?? timeline.scrollOffset(showing: .now)
                position.scrollTo(x: x, y: initialRow == 0 ? 0 : IPTVGuideRestore.offsetY(rowIndex: initialRow, metrics: metrics))
            }
        }
        .onChange(of: model.restoreRequest) { _, request in
            if let request { restore(request) }
        }
    }

    private func grid(revision: Int) -> some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(model.visibleRows) { channel in
                            IPTVGuideRow(
                                channel: channel,
                                cells: cells.cells(for: channel, revision: revision, timeline: timeline,
                                                   cacheable: !isGuideLoading) {
                                    service.programs(for: channel)
                                },
                                timeline: timeline,
                                span: span,
                                now: now,
                                isFavorite: model.favoriteIDs.contains(channel.id),
                                isPlaying: playingChannelID == channel.id,
                                isGuideLoading: isGuideLoading,
                                metrics: metrics,
                                onTuneChannel: { onTune(channel) },
                                onToggleFavorite: { model.toggleFavorite(channel, service: service) },
                                onSelect: { select($0, on: channel, at: now) }
                            )
                            .equatable()
                            .onAppear { model.rowAppeared(channel) }
                        }
                    } header: {
                        IPTVGuideTimeHeader(timeline: timeline, now: now, metrics: metrics)
                    }
                }
            }
            .scrollPosition($position)
            .scrollIndicators(.hidden)
            // Only whole-hour crossings change `span`, so scrolling itself does not update view state.
            .onScrollGeometryChange(for: IPTVGuideVisibleSpan.self) { [bucketWidth = timeline.pointsPerMinute * 60] geometry in
                IPTVGuideVisibleSpan(offsetX: geometry.contentOffset.x, viewportWidth: geometry.containerSize.width,
                                     bucketWidth: bucketWidth)
            } action: { _, newValue in
                span = newValue
            }
            .onScrollGeometryChange(for: CGPoint.self) { $0.contentOffset } action: { [tracker] _, offset in
                tracker.offset = offset
            }
            .onChange(of: now) {
                if timeline.needsRebuild(at: now) {
                    timeline = IPTVGuideTimeline(now: now, timeZone: timeZone)
                    position.scrollTo(x: timeline.scrollOffset(showing: now))
                }
            }
            .overlay {
                if model.isSearching {
                    ProgressView("Searching channels…")
                        .foregroundStyle(IPTVPalette.textSecondary)
                        .padding(16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }

    private func scrollToNow() {
        // Prefer the model restore path so the pager widens for a playing channel row.
        model.requestJumpToNow(channelID: playingChannelID)
    }

    private func restore(_ request: IPTVGuideRestoreRequest) {
        Task { @MainActor in
            // Let the rows the pager just widened lay out before jumping to a point.
            await Task.yield()
            let x = IPTVGuideRestore.offsetX(leadingTime: request.leadingTime, timeline: timeline)
                ?? timeline.scrollOffset(showing: .now)
            let y = request.rowIndex.map { IPTVGuideRestore.offsetY(rowIndex: $0, metrics: metrics) } ?? 0
            position.scrollTo(x: x, y: y)
            model.consumeRestore(request)
        }
    }

    private func select(_ program: EPGProgram, on channel: IPTVChannel, at now: Date) {
        switch IPTVGuideAction(program, at: now) {
        case .tune: onTune(channel)
        case .showDetails: detail = IPTVGuideDetail(channel: channel, program: program)
        }
    }

    private func tunePending() {
        guard let channel = pendingTune else { return }
        pendingTune = nil
        onTune(channel)
    }
}

/// The "Now" control needs the grid's scroll position, which the grid owns.
struct IPTVGuideNowButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label("Now", systemImage: "clock.arrow.circlepath")
                .font(.caption.weight(.semibold))
                .foregroundStyle(IPTVPalette.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(IPTVPalette.textSecondary.opacity(0.28), lineWidth: 1))
        }
        .accessibilityHint("Scrolls the guide to the current time")
    }
}

private struct IPTVGuideTimeHeader: View {
    let timeline: IPTVGuideTimeline
    let now: Date
    let metrics: IPTVGuideMetrics

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(timeline.ticks) { tick in
                    let x = timeline.x(for: tick.date)
                    Rectangle()
                        .fill(IPTVPalette.textSecondary.opacity(tick.isHour ? 0.35 : 0.18))
                        .frame(width: 1, height: tick.isHour ? 12 : 7)
                        .offset(x: x, y: metrics.headerHeight - (tick.isHour ? 12 : 7))
                    Text(tick.date, format: .dateTime.hour().minute())
                        .font(.caption.weight(tick.isHour ? .semibold : .regular))
                        .monospacedDigit()
                        .foregroundStyle(tick.isHour ? IPTVPalette.textPrimary : IPTVPalette.textSecondary)
                        .fixedSize()
                        .offset(x: x + 5, y: (metrics.headerHeight - 18) / 2)
                }
                Capsule().fill(IPTVPalette.highlight)
                    .frame(width: 8, height: 8)
                    .offset(x: timeline.x(for: now) - 4, y: metrics.headerHeight - 8)
                    .accessibilityHidden(true)
            }
            .frame(width: timeline.width, height: metrics.headerHeight, alignment: .topLeading)
            .padding(.leading, metrics.channelColumnWidth)

            Text(now, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                .font(.caption.weight(.semibold))
                .foregroundStyle(IPTVPalette.highlight)
                .frame(width: metrics.channelColumnWidth, height: metrics.headerHeight)
                .background(IPTVPalette.background)
                .pinnedToScrollLeading()
                .zIndex(1)
        }
        .background(IPTVPalette.background)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline")
    }
}

private struct IPTVGuideRow: View, Equatable {
    let channel: IPTVChannel
    let cells: [IPTVGuideCell]
    let timeline: IPTVGuideTimeline
    let span: IPTVGuideVisibleSpan
    let now: Date
    let isFavorite: Bool
    /// The watch screen's guide marks the channel its player is showing.
    let isPlaying: Bool
    let isGuideLoading: Bool
    let metrics: IPTVGuideMetrics
    let onTuneChannel: () -> Void
    let onToggleFavorite: () -> Void
    let onSelect: (EPGProgram) -> Void

    /// The closures are left out: they always act on this row's channel through the same guide.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.channel == rhs.channel && lhs.cells == rhs.cells && lhs.timeline == rhs.timeline
            && lhs.span == rhs.span && lhs.now == rhs.now && lhs.isFavorite == rhs.isFavorite
            && lhs.isPlaying == rhs.isPlaying && lhs.isGuideLoading == rhs.isGuideLoading
            && lhs.metrics == rhs.metrics
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if cells.isEmpty {
                    Text(isGuideLoading ? "Loading guide…" : "No guide information")
                        .font(.footnote)
                        .foregroundStyle(IPTVPalette.textSecondary)
                        .padding(.horizontal, 12)
                        .frame(height: metrics.rowHeight)
                        .pinnedToScrollLeading(inset: metrics.channelColumnWidth)
                } else {
                    let cue = nowCue
                    ForEach(cells.filter(span.renders)) { cell in
                        let state = IPTVGuideProgramState(cell.program, at: now)
                        IPTVGuideProgramCell(
                            cell: cell,
                            now: now,
                            pinsTitle: span.pinsTitle(of: cell),
                            metrics: metrics,
                            thenCaption: state == .current ? cue.thenCaption : nil,
                            scheduleBadge: HayReelLiveTVPresentation.scheduleBadge(
                                for: cell.program, cue: cue)
                        ) {
                            onSelect(cell.program)
                        }
                        .frame(width: cell.width, height: metrics.rowHeight)
                        .offset(x: cell.x)
                    }
                }
                Rectangle()
                    .fill(Build111LiveTVAccent.primaryText)
                    .frame(width: 2, height: metrics.rowHeight)
                    .offset(x: timeline.x(for: now) - 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .frame(width: timeline.width, height: metrics.rowHeight, alignment: .topLeading)
            .padding(.leading, metrics.channelColumnWidth)

            channelCell
                .pinnedToScrollLeading()
                .zIndex(1)
        }
        // The playing channel's whole row carries a faint accent wash, so it reads as current at a
        // glance even when its channel cell is scrolled past the programme the eye is on.
        .background { if isPlaying { Build111LiveTVAccent.primary.opacity(0.12) } }
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }

    /// Current + following programmes visible on this guide row.
    private var nowCue: HayReelLiveTVPresentation.GuideNowCue {
        let programs = cells.map(\.program)
        return HayReelLiveTVPresentation.guideNowCue(programs: programs, at: now)
    }

    private var channelCell: some View {
        let cue = nowCue
        let nowTitle = cue.nowTitle
        let remaining = cue.remaining(at: now)
        let progress = cue.progress(at: now)
        let upNext = cue.upNextCaption
        let then = cue.thenCaption
        return Button(action: onTuneChannel) {
            HStack(spacing: 8) {
                Build111LiveTVLogoMark(channel: channel, size: metrics.logoSize)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(channel.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isPlaying ? Build111LiveTVAccent.primaryText : IPTVPalette.textPrimary)
                            .lineLimit(1)
                        if isPlaying {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.caption2)
                                .foregroundStyle(Build111LiveTVAccent.primaryText)
                        }
                        if isFavorite {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(Build111LiveTVAccent.ember)
                        }
                    }
                    .accessibilityHidden(true)
                    if !nowTitle.isEmpty {
                        Text(HayReelLiveTVPresentation.nowCaption(title: nowTitle, remaining: remaining))
                            .font(.caption2.weight(isPlaying ? .semibold : .regular))
                            .foregroundStyle(isPlaying ? IPTVPalette.textPrimary : IPTVPalette.textSecondary)
                            .lineLimit(1)
                        if let progress {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(IPTVPalette.textSecondary.opacity(0.25))
                                    Capsule()
                                        .fill(isPlaying
                                              ? Build111LiveTVAccent.primaryText
                                              : Build111LiveTVAccent.primary.opacity(0.85))
                                        .frame(width: max(3, geo.size.width * progress))
                                }
                            }
                            .frame(height: 3)
                            .padding(.top, 1)
                            .accessibilityHidden(true)
                        }
                        if let upNext {
                            Text(upNext)
                                .font(.caption2)
                                .foregroundStyle(IPTVPalette.textSecondary)
                                .lineLimit(1)
                        }
                        if let then {
                            Text(then)
                                .font(.caption2)
                                .foregroundStyle(IPTVPalette.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(width: metrics.channelColumnWidth, height: metrics.rowHeight)
            .background {
                // The cell is opaque (programmes scroll under it), so the playing tint sits on top.
                ZStack {
                    Build111LiveTVSurface.row
                    if isPlaying { Build111LiveTVAccent.primary.opacity(0.22) }
                }
            }
            .overlay(alignment: .leading) {
                if isPlaying {
                    Rectangle().fill(Build111LiveTVAccent.primaryText).frame(width: 3)
                }
            }
            .overlay(alignment: .trailing) { Divider() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(action: onTuneChannel) {
                Label(isPlaying ? "Playing Now" : "Watch", systemImage: isPlaying ? "speaker.wave.2.fill" : "play.fill")
            }
            Button(action: onToggleFavorite) {
                Label(isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: isFavorite ? "star.slash" : "star")
            }
        }
        .accessibilityLabel(channelAccessibilityLabel(
            nowTitle: nowTitle, remaining: remaining, upNext: upNext, then: then))
        .accessibilityHint(isFavorite ? "Favorite channel" : "")
        .accessibilityAddTraits(isPlaying ? .isSelected : [])
    }

    private func channelAccessibilityLabel(
        nowTitle: String,
        remaining: String?,
        upNext: String?,
        then: String?
    ) -> String {
        var parts = [isPlaying ? "\(channel.name), playing now" : "Watch \(channel.name)"]
        if !nowTitle.isEmpty {
            parts.append("now \(HayReelLiveTVPresentation.nowCaption(title: nowTitle, remaining: remaining))")
        }
        if let upNext { parts.append(upNext) }
        if let then { parts.append(then) }
        if isFavorite { parts.append("favorite") }
        return parts.joined(separator: ", ")
    }
}

private struct IPTVGuideProgramCell: View {
    let cell: IPTVGuideCell
    let now: Date
    /// Only a programme that can straddle the viewport's leading edge needs its title to slide;
    /// every other cell skips the per-frame scroll-geometry effect.
    let pinsTitle: Bool
    let metrics: IPTVGuideMetrics
    /// "Then · …" cue on the On Now cell when a later programme is known.
    let thenCaption: String?
    /// UP NEXT / THEN badge for upcoming cells.
    let scheduleBadge: String?
    let action: () -> Void

    private var state: IPTVGuideProgramState { IPTVGuideProgramState(cell.program, at: now) }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(background)
                if state == .current {
                    progress
                }
                if cell.width >= 28 {
                    titleBlock
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                if state == .current {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(Build111LiveTVAccent.primaryText.opacity(0.7), lineWidth: 1)
                } else if scheduleBadge != nil {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Build111LiveTVAccent.primary.opacity(0.45), lineWidth: 1)
                }
            }
            .padding(2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint(state == .current ? "Plays this channel" : "Shows program details")
    }

    @ViewBuilder
    private var titleBlock: some View {
        if pinsTitle {
            titleText.pinnedToScrollLeading(inset: metrics.channelColumnWidth, maximum: cell.width - 96)
        } else {
            titleText
        }
    }

    private var titleText: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let scheduleBadge {
                Text(scheduleBadge)
                    .font(.caption2.weight(.heavy))
                    .tracking(0.6)
                    .foregroundStyle(Build111LiveTVAccent.primaryText)
                    .lineLimit(1)
            }
            Text(cell.program.title)
                .font(.subheadline.weight(state == .current || scheduleBadge != nil ? .semibold : .regular))
                .foregroundStyle(state == .past ? IPTVPalette.textSecondary : IPTVPalette.textPrimary)
            Text("\(cell.program.startDate, format: .dateTime.hour().minute()) – \(cell.program.endDate, format: .dateTime.hour().minute())")
            if let thenCaption, cell.width >= 96 {
                Text(thenCaption)
                    .lineLimit(1)
            }
        }
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(IPTVPalette.textSecondary)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var background: Color {
        switch state {
        case .past: Build111LiveTVSurface.pastProgram
        case .current: Build111LiveTVAccent.primary.opacity(0.34)
        case .upcoming:
            scheduleBadge != nil
                ? Build111LiveTVAccent.primary.opacity(0.16)
                : Build111LiveTVSurface.upcomingProgram
        }
    }

    private var progress: some View {
        GeometryReader { proxy in
            let total = cell.program.endDate.timeIntervalSince(cell.program.startDate)
            let elapsed = now.timeIntervalSince(cell.program.startDate)
            Capsule()
                .fill(Build111LiveTVAccent.primaryText)
                .frame(width: proxy.size.width * CGFloat(min(max(elapsed / max(total, 1), 0), 1)), height: 3)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 3)
        .allowsHitTesting(false)
    }

    private var accessibilityText: String {
        let status = switch state {
        case .past: "Ended"
        case .current: "On now"
        case .upcoming: scheduleBadge ?? "Upcoming"
        }
        let start = cell.program.startDate.formatted(date: .omitted, time: .shortened)
        let end = cell.program.endDate.formatted(date: .omitted, time: .shortened)
        var parts = ["\(cell.program.title), \(start) to \(end), \(status)"]
        if let thenCaption { parts.append(thenCaption) }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Program detail

/// Details for a programme. Watching is an explicit choice, never automatic.
struct IPTVProgramDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let detail: IPTVGuideDetail
    let onWatch: () -> Void

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { context in
                let state = IPTVGuideProgramState(detail.program, at: context.date)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 10) {
                            IPTVChannelArtwork(channel: detail.channel).frame(width: 44, height: 36)
                            Text(detail.channel.name).font(.subheadline.weight(.semibold))
                                .foregroundStyle(IPTVPalette.textSecondary)
                        }
                        Text(detail.program.title).font(.title2.weight(.bold))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(detail.program.startDate, format: .dateTime.weekday(.wide).day().month(.wide))
                            Text("\(detail.program.startDate, format: .dateTime.hour().minute()) – \(detail.program.endDate, format: .dateTime.hour().minute())")
                            Text(IPTVGuideProgramText.status(state, program: detail.program, now: context.date))
                                .foregroundStyle(IPTVPalette.highlight)
                        }
                        .font(.subheadline).foregroundStyle(IPTVPalette.textSecondary)
                        if state == .current {
                            ProgressView(value: IPTVGuideProgramText.progress(detail.program, at: context.date))
                                .tint(IPTVPalette.highlight)
                        }
                        if let synopsis = detail.program.synopsis {
                            Text(synopsis).font(.body)
                        } else {
                            Text("No description is available for this programme.")
                                .font(.subheadline).foregroundStyle(IPTVPalette.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                }
                .safeAreaInset(edge: .bottom) {
                    Button(action: onWatch) {
                        Label(state == .current ? "Watch Now" : "Watch \(detail.channel.name) Now", systemImage: "play.fill")
                            .font(.headline).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(IPTVPalette.accent)
                    .foregroundStyle(IPTVPalette.textPrimary)
                    .padding(.horizontal, 20).padding(.bottom, 8)
                }
            }
            .background(IPTVPalette.background)
            .navigationTitle("Program")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Category picker

/// A searchable category list with the viewer's most used categories first. It owns no filter
/// state: it reports a choice (`nil` is "All Categories") and the guide applies it.
struct IPTVGuideCategoryPicker: View {
    let categories: [IPTVCategory]
    let frequent: [String]
    let selected: String?
    let initialPosition: IPTVGuideCategoryPickerID
    let select: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var counts: [String: Int] { Dictionary(categories.map { ($0.name, $0.channelCount) }, uniquingKeysWith: { first, _ in first }) }

    var body: some View {
        let projection = IPTVGuideCategoryPickerModel.projection(
            categories: categories.map(\.name), query: query, frequent: frequent)
        let counts = counts
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if query.isEmpty {
                            row("All Categories", count: nil, isSelected: selected == nil) { choose(nil) }
                                .id(IPTVGuideCategoryPickerID.allCategories)
                        }
                        if !projection.frequent.isEmpty {
                            sectionTitle("Frequently used")
                            ForEach(projection.frequent, id: \.self) { name in
                                row(name, count: counts[name], isSelected: selected == name) { choose(name) }
                                    .id(IPTVGuideCategoryPickerID.category(name))
                            }
                            sectionTitle("All categories")
                        }
                        ForEach(projection.remaining, id: \.self) { name in
                            row(name, count: counts[name], isSelected: selected == name) { choose(name) }
                                .id(IPTVGuideCategoryPickerID.category(name))
                        }
                        if projection.frequent.isEmpty && projection.remaining.isEmpty {
                            Text("No categories match “\(query)”.")
                                .font(.subheadline).foregroundStyle(IPTVPalette.textSecondary)
                                .frame(maxWidth: .infinity).padding(.top, 30)
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                }
                .onAppear {
                    guard initialPosition != .allCategories else { return }
                    proxy.scrollTo(initialPosition, anchor: .center)
                }
            }
            .background(IPTVPalette.background)
            .safeAreaInset(edge: .top) { searchField }
            .navigationTitle("Categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(IPTVPalette.highlight)
            TextField("Search categories", text: $query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(12).background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(IPTVPalette.background)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased()).font(.caption.bold()).tracking(1.3).foregroundStyle(IPTVPalette.highlight)
            .padding(.top, 10)
    }

    private func row(_ title: String, count: Int?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.stack.fill").foregroundStyle(IPTVPalette.highlight)
                    .frame(width: 34, height: 34)
                    .background(IPTVPalette.highlight.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                Text(title).font(.headline).foregroundStyle(IPTVPalette.textPrimary).lineLimit(1)
                Spacer()
                if let count {
                    Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(IPTVPalette.textSecondary)
                }
                if isSelected { Image(systemName: "checkmark").foregroundStyle(IPTVPalette.highlight) }
            }
            .padding(12).background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func choose(_ name: String?) {
        select(name)
        dismiss()
    }
}
