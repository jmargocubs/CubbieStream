import SwiftUI

struct IPTVChannelArtwork: View {
    let channel: IPTVChannel

    var body: some View {
        ZStack {
            HayReelColor.surface
            if let url = channel.logoURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit().padding(2)
                    case .failure:
                        glyph
                    default:
                        Color.clear
                    }
                }
            } else {
                glyph
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: HayReelMetrics.smallCornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }

    private var glyph: some View {
        Image(systemName: "tv.fill")
            .font(.caption)
            .foregroundStyle(HayReelColor.secondaryText)
    }
}

/// Written by the grid from scroll geometry. Not observed.
final class IPTVGuideScrollTracker {
    var offset: CGPoint = .zero
    var listOffset: CGFloat = 0
    var timeline: IPTVGuideTimeline?
    var restoredLeadingTime: Date?
    var leadingTime: Date? { restoredLeadingTime ?? timeline.map { $0.date(forX: offset.x) } }
}

extension View {
    /// Holds a title on the scroll view's leading edge plus `inset`, moving at most `maximum`.
    func pinnedToScrollLeading(inset: CGFloat = 0, maximum: CGFloat = .greatestFiniteMagnitude) -> some View {
        visualEffect { content, proxy in
            let minX = proxy.frame(in: .scrollView(axis: .horizontal)).minX
            let shift: CGFloat
            if minX.isFinite {
                shift = min(max(0, maximum), max(0, inset - minX))
            } else {
                shift = 0
            }
            return content.offset(x: shift)
        }
    }
}

private extension View {
    /// Leading edge at `x` in a top-leading stack. Layout, not `offset`, so title pinning sees it.
    func guideLeadingEdge(at x: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        frame(width: width, height: height, alignment: .topLeading)
            .alignmentGuide(.leading) { _ in -x }
    }
}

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
    @State private var timeline = IPTVGuideTimeline(now: .now, timeZone: .current)
    @State private var now = Date.now
    @State private var position = ScrollPosition()
    @State private var span = IPTVGuideVisibleSpan(offsetX: 0, viewportWidth: 0, bucketWidth: 240)
    @State private var cellCache = IPTVGuideCellCache()
    @State private var didPlaceInitialScroll = false
    @State private var suppressZeroX = false
    @State private var selectedDetail: IPTVGuideDetail?
    @State private var pendingWatch = IPTVGuidePendingWatch()

    var body: some View {
        grid
            .background(HayReelColor.background)
            .background {
                TimelineView(.everyMinute) { context in
                    Color.clear
                        .onChange(of: context.date, initial: true) { _, date in
                            now = date
                            guard didPlaceInitialScroll, timeline.needsRebuild(at: date) else { return }
                            timeline = IPTVGuideTimeline(now: date, timeZone: timeZone)
                            let y = tracker.offset.y
                            applyScroll(x: timeline.scrollOffset(showing: date), y: y)
                        }
                }
            }
            .onAppear(perform: placeInitialScrollIfNeeded)
            .onChange(of: model.restoreRequest) { _, request in
                guard let request else { return }
                Task { @MainActor in
                    // The pager widens before this request; yield so those rows exist.
                    await Task.yield()
                    guard model.restoreRequest == request else { return }
                    scroll(to: request)
                    model.consumeRestore(request)
                }
            }
            .sheet(item: $selectedDetail, onDismiss: tuneIfRequested) { detail in
                IPTVProgramDetailView(detail: detail) {
                    pendingWatch.channel = detail.channel
                    selectedDetail = nil
                }
            }
    }

    private var grid: some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(model.visibleRows) { channel in
                        let cells = cellCache.cells(
                            for: channel,
                            revision: service.guideRevision,
                            timeline: timeline,
                            cacheable: !isGuideLoading
                        ) {
                            service.programs(for: channel)
                        }
                        IPTVGuideRow(
                            channel: channel,
                            cells: cells,
                            timeline: timeline,
                            span: span,
                            now: now,
                            isFavorite: model.favoriteIDs.contains(channel.id),
                            isPlaying: playingChannelID == channel.id,
                            isGuideLoading: isGuideLoading,
                            metrics: metrics,
                            onTune: onTune,
                            onOpenDetail: { selectedDetail = $0 },
                            onToggleFavorite: { model.toggleFavorite($0, service: service) }
                        )
                        .equatable()
                        .onAppear { model.rowAppeared(channel) }
                    }
                } header: {
                    IPTVGuideTimeHeader(timeline: timeline, metrics: metrics, now: now)
                }
            }
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGPoint.self) { $0.contentOffset } action: { _, offset in
            noteGridOffset(offset)
        }
        .onScrollGeometryChange(for: IPTVGuideVisibleSpan.self) { geometry in
            IPTVGuideVisibleSpan(
                offsetX: geometry.contentOffset.x,
                viewportWidth: geometry.containerSize.width,
                bucketWidth: timeline.pointsPerMinute * 60)
        } action: { _, newSpan in
            span = newSpan
        }
        .overlay(alignment: .bottomTrailing) {
            IPTVGuideNowButton { model.requestJumpToNow(channelID: playingChannelID) }
                .padding(16)
        }
        .overlay {
            if model.isSearching {
                ProgressView("Searching channels…")
                    .tint(HayReelColor.onSurface)
                    .foregroundStyle(HayReelColor.onSurface)
                    .padding(16)
                    .background(
                        HayReelColor.surface,
                        in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius, style: .continuous))
            }
        }
    }

    private func placeInitialScrollIfNeeded() {
        guard !didPlaceInitialScroll else {
            tracker.timeline = timeline
            return
        }
        didPlaceInitialScroll = true
        let previousLeading = tracker.leadingTime
        if timeline.timeZone != timeZone {
            timeline = IPTVGuideTimeline(now: .now, timeZone: timeZone)
        }
        tracker.timeline = timeline
        if let request = model.restoreRequest {
            scroll(to: request)
            model.consumeRestore(request)
            return
        }
        let x = IPTVGuideRestore.offsetX(leadingTime: previousLeading, timeline: timeline)
            ?? timeline.scrollOffset(showing: now)
        let y: CGFloat = initialRow == 0 ? 0 : IPTVGuideRestore.offsetY(rowIndex: initialRow, metrics: metrics)
        applyScroll(x: x, y: y)
    }

    private func scroll(to request: IPTVGuideRestoreRequest) {
        let x = IPTVGuideRestore.offsetX(leadingTime: request.leadingTime, timeline: timeline)
            ?? timeline.scrollOffset(showing: now)
        if let index = request.rowIndex {
            applyScroll(x: x, y: IPTVGuideRestore.offsetY(rowIndex: index, metrics: metrics))
        } else {
            applyScroll(x: x, y: nil)
        }
    }

    private func applyScroll(x: CGFloat, y: CGFloat?) {
        tracker.restoredLeadingTime = nil
        tracker.timeline = timeline
        if let y {
            position.scrollTo(x: x, y: y)
            tracker.offset = CGPoint(x: x, y: y)
        } else {
            position.scrollTo(x: x)
            tracker.offset.x = x
        }
        suppressZeroX = x > 1
    }

    private func noteGridOffset(_ offset: CGPoint) {
        guard didPlaceInitialScroll else { return }
        if suppressZeroX, offset.x < 1 { return }
        suppressZeroX = false
        tracker.offset = offset
    }

    private func tuneIfRequested() {
        guard let channel = pendingWatch.channel else { return }
        pendingWatch.channel = nil
        onTune(channel)
    }
}

private final class IPTVGuidePendingWatch {
    var channel: IPTVChannel?
}

struct IPTVGuideNowButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Now")
                .font(.caption.weight(.bold))
                .foregroundStyle(HayReelColor.onSurface)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(HayReelColor.surfaceVariant, in: Capsule())
                .overlay(Capsule().stroke(HayReelColor.outline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("Now")
        .accessibilityLabel("Now")
    }
}

private struct IPTVGuideTimeHeader: View {
    let timeline: IPTVGuideTimeline
    let metrics: IPTVGuideMetrics
    let now: Date

    var body: some View {
        let width = metrics.channelColumnWidth + timeline.width
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: width, height: metrics.headerHeight)
            ForEach(timeline.ticks) { tick in
                tickMark(tick)
                    .guideLeadingEdge(
                        at: metrics.channelColumnWidth + timeline.x(for: tick.date),
                        width: 96,
                        height: metrics.headerHeight)
            }
            Rectangle()
                .fill(HayReelColor.onSurface)
                .allowsHitTesting(false)
                .guideLeadingEdge(
                    at: metrics.channelColumnWidth + timeline.x(for: now),
                    width: 2,
                    height: metrics.headerHeight)
        }
        .frame(width: width, height: metrics.headerHeight, alignment: .topLeading)
        .clipped()
        .background(HayReelColor.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(HayReelColor.outline).frame(height: 1)
        }
        .overlay(alignment: .leading) {
            HayReelColor.background
                .frame(width: metrics.channelColumnWidth, height: metrics.headerHeight)
                .overlay(alignment: .bottom) { Rectangle().fill(HayReelColor.outline).frame(height: 1) }
                .pinnedToScrollLeading()
        }
        .accessibilityHidden(true)
    }

    private func tickMark(_ tick: IPTVGuideTimeline.Tick) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Rectangle()
                .fill(HayReelColor.onSurface.opacity(tick.isHour ? 0.55 : 0.22))
                .frame(width: 1, height: tick.isHour ? 8 : 4)
            Text(tick.date.formatted(timeFormat))
                .font(.caption2.weight(tick.isHour ? .bold : .regular))
                .foregroundStyle(tick.isHour ? HayReelColor.onSurface : HayReelColor.secondaryText)
                .lineLimit(1)
        }
    }

    private var timeFormat: Date.FormatStyle {
        Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeline.timeZone)
    }
}

private struct IPTVGuideRow: View, Equatable {
    let channel: IPTVChannel
    let cells: [IPTVGuideCell]
    let timeline: IPTVGuideTimeline
    let span: IPTVGuideVisibleSpan
    let now: Date
    let isFavorite: Bool
    let isPlaying: Bool
    let isGuideLoading: Bool
    let metrics: IPTVGuideMetrics
    let onTune: (IPTVChannel) -> Void
    let onOpenDetail: (IPTVGuideDetail) -> Void
    let onToggleFavorite: (IPTVChannel) -> Void

    static func == (lhs: IPTVGuideRow, rhs: IPTVGuideRow) -> Bool {
        lhs.channel == rhs.channel
            && lhs.cells == rhs.cells
            && lhs.timeline == rhs.timeline
            && lhs.span == rhs.span
            && lhs.now == rhs.now
            && lhs.isFavorite == rhs.isFavorite
            && lhs.isPlaying == rhs.isPlaying
            && lhs.isGuideLoading == rhs.isGuideLoading
            && lhs.metrics == rhs.metrics
    }

    var body: some View {
        let width = metrics.channelColumnWidth + timeline.width
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: width, height: metrics.rowHeight)
            if visibleCells.isEmpty {
                emptyPrograms
            } else {
                ForEach(visibleCells) { cell in
                    IPTVGuideProgramCell(
                        cell: cell,
                        channel: channel,
                        timeline: timeline,
                        span: span,
                        now: now,
                        cue: cue,
                        metrics: metrics,
                        onTap: { open(cell) }
                    )
                    .guideLeadingEdge(
                        at: metrics.channelColumnWidth + cell.x,
                        width: cell.width,
                        height: metrics.rowHeight)
                }
            }
            Rectangle()
                .fill(HayReelColor.onSurface)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .guideLeadingEdge(
                    at: metrics.channelColumnWidth + timeline.x(for: now),
                    width: 2,
                    height: metrics.rowHeight)
        }
        .frame(width: width, height: metrics.rowHeight, alignment: .topLeading)
        .clipped()
        .background { rowWash }
        .overlay(alignment: .bottom) {
            Rectangle().fill(HayReelColor.outline).frame(width: width, height: 1).allowsHitTesting(false)
        }
        .overlay(alignment: .leading) {
            channelColumn
                .accessibilitySortPriority(1)
        }
    }

    private var visibleCells: [IPTVGuideCell] { cells.filter { span.renders($0) } }

    private var rowWash: some View {
        ZStack {
            HayReelColor.background
            if isPlaying { HayReelColor.onSurface.opacity(0.08) }
        }
    }

    private var cue: HayReelLiveTVPresentation.GuideNowCue {
        HayReelLiveTVPresentation.guideNowCue(programs: cells.map(\.program), at: now)
    }

    private var emptyPrograms: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: metrics.channelColumnWidth, height: metrics.rowHeight)
            Text(isGuideLoading ? "Loading guide…" : "No guide information")
                .font(.caption)
                .foregroundStyle(HayReelColor.secondaryText)
                .lineLimit(1)
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .pinnedToScrollLeading(inset: metrics.channelColumnWidth)
        }
        .frame(width: metrics.channelColumnWidth + timeline.width, height: metrics.rowHeight, alignment: .leading)
    }

    private var channelColumn: some View {
        Button {
            onTune(channel)
        } label: {
            HStack(alignment: .center, spacing: 4) {
                IPTVChannelArtwork(channel: channel)
                    .frame(width: metrics.logoSize.width, height: metrics.logoSize.height)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        Text(channel.name)
                            .lineLimit(1)
                        if isPlaying {
                            Image(systemName: "speaker.wave.2.fill")
                                .accessibilityHidden(true)
                        }
                        if isFavorite {
                            Image(systemName: "star.fill")
                                .foregroundStyle(HayReelColor.warning)
                                .accessibilityHidden(true)
                        }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(HayReelColor.onSurface)
                    if !nowCaption.isEmpty {
                        Text(nowCaption)
                            .font(.system(size: 9))
                            .foregroundStyle(HayReelColor.secondaryText)
                            .lineLimit(1)
                    }
                    if let progress = cue.progress(at: now) {
                        HayReelProgressBar(value: progress)
                    }
                    if let upNext = cue.upNextCaption {
                        Text(upNext)
                            .font(.system(size: 8))
                            .foregroundStyle(HayReelColor.secondaryText)
                            .lineLimit(1)
                    }
                    if let thenCaption = cue.thenCaption {
                        Text(thenCaption)
                            .font(.system(size: 8))
                            .foregroundStyle(HayReelColor.secondaryText)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, isPlaying ? 7 : 4)
            .padding(.trailing, 4)
            .frame(width: metrics.channelColumnWidth, height: metrics.rowHeight, alignment: .leading)
            .background { rowWash }
            .overlay(alignment: .leading) {
                if isPlaying {
                    Rectangle().fill(HayReelColor.onSurface).frame(width: 3)
                }
            }
            .clipped()
        }
        .buttonStyle(.plain)
        .pinnedToScrollLeading()
        .contextMenu {
            Button {
                onTune(channel)
            } label: {
                Label(isPlaying ? "Playing Now" : "Watch", systemImage: isPlaying ? "speaker.wave.2.fill" : "play")
            }
            Button {
                onToggleFavorite(channel)
            } label: {
                Label(isFavorite ? "Remove Favorite" : "Add Favorite", systemImage: isFavorite ? "star.slash" : "star")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(channelAccessibilityLabel)
        .accessibilityHint("Plays this channel")
        .accessibilityAddTraits(.isButton)
    }

    private var nowCaption: String {
        HayReelLiveTVPresentation.nowCaption(title: cue.nowTitle, remaining: cue.remaining(at: now))
    }

    private var channelAccessibilityLabel: String {
        var parts = [isPlaying ? "playing now" : "Watch \(channel.name)"]
        if isPlaying { parts.append(channel.name) }
        if !nowCaption.isEmpty { parts.append(nowCaption) }
        if let upNext = cue.upNextCaption { parts.append(upNext) }
        if let thenCaption = cue.thenCaption { parts.append(thenCaption) }
        if isFavorite { parts.append("favorite") }
        return parts.joined(separator: ", ")
    }

    private func open(_ cell: IPTVGuideCell) {
        switch IPTVGuideAction(cell.program, at: now) {
        case .tune:
            onTune(channel)
        case .showDetails:
            onOpenDetail(IPTVGuideDetail(channel: channel, program: cell.program))
        }
    }
}

private struct IPTVGuideProgramCell: View {
    let cell: IPTVGuideCell
    let channel: IPTVChannel
    let timeline: IPTVGuideTimeline
    let span: IPTVGuideVisibleSpan
    let now: Date
    let cue: HayReelLiveTVPresentation.GuideNowCue
    let metrics: IPTVGuideMetrics
    let onTap: () -> Void

    private static let titleMinimumWidth: CGFloat = 28
    private static let thenCaptionMinimumWidth: CGFloat = 96

    private var state: IPTVGuideProgramState { IPTVGuideProgramState(cell.program, at: now) }
    private var showsTitle: Bool { cell.width >= Self.titleMinimumWidth }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 2) {
                if showsTitle {
                    titleView
                    if state == .current, cell.width >= Self.thenCaptionMinimumWidth, let caption = cue.thenCaption {
                        Text(caption)
                            .font(.system(size: 9))
                            .foregroundStyle(HayReelColor.secondaryText)
                            .lineLimit(1)
                    }
                    if state == .upcoming, cell.width >= 52,
                       let badge = HayReelLiveTVPresentation.scheduleBadge(for: cell.program, cue: cue) {
                        Text(badge)
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(HayReelColor.onSurface)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(HayReelColor.surfaceVariant, in: Capsule())
                    }
                }
                Spacer(minLength: 0)
                if state == .current {
                    HayReelProgressBar(value: IPTVGuideProgramText.progress(cell.program, at: now))
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(fill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay {
                if state == .current {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(HayReelColor.onSurface.opacity(0.28), lineWidth: 1)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .padding(.horizontal, 1)
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(state == .current ? "Plays this channel" : "Shows program details")
        .accessibilityAddTraits(.isButton)
    }

    private var fill: Color {
        state == .current ? HayReelColor.surfaceVariant : HayReelColor.surface
    }

    @ViewBuilder private var titleView: some View {
        let title = Text(cell.program.title)
            .font(.caption.weight(state == .current ? .semibold : .regular))
            .foregroundStyle(state == .past ? HayReelColor.secondaryText : HayReelColor.onSurface)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        if span.pinsTitle(of: cell) {
            title.pinnedToScrollLeading(inset: metrics.channelColumnWidth, maximum: max(0, cell.width - 96))
        } else {
            title
        }
    }

    private var accessibilityLabel: String {
        let start = cell.program.startDate.formatted(date: .omitted, time: .shortened)
        let end = cell.program.endDate.formatted(date: .omitted, time: .shortened)
        var parts = [cell.program.title, "\(start) to \(end)", stateText]
        if state == .current, let caption = cue.thenCaption { parts.append(caption) }
        return parts.joined(separator: ", ")
    }

    private var stateText: String {
        switch state {
        case .past: "Ended"
        case .current: "On now"
        case .upcoming:
            HayReelLiveTVPresentation.scheduleBadge(for: cell.program, cue: cue) ?? "Upcoming"
        }
    }
}

struct IPTVProgramDetailView: View {
    let detail: IPTVGuideDetail
    let onWatch: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { context in
                detailBody(now: context.date)
            }
            .background(HayReelColor.background)
            .navigationTitle("Program")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(HayReelColor.background)
        .preferredColorScheme(.dark)
    }

    private func detailBody(now: Date) -> some View {
        let state = IPTVGuideProgramState(detail.program, at: now)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    IPTVChannelArtwork(channel: detail.channel)
                        .frame(width: 44, height: 36)
                    Text(detail.channel.name)
                        .font(.hayHeadline)
                        .foregroundStyle(HayReelColor.onSurface)
                        .lineLimit(2)
                }
                Text(detail.program.title)
                    .font(.hayTitle)
                    .foregroundStyle(HayReelColor.onSurface)
                Text(detail.program.startDate.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .font(.hayCaption)
                    .foregroundStyle(HayReelColor.secondaryText)
                Text(timeRange)
                    .font(.hayCaption)
                    .foregroundStyle(HayReelColor.secondaryText)
                Text(IPTVGuideProgramText.status(state, program: detail.program, now: now))
                    .font(.haySubheadline)
                    .foregroundStyle(HayReelColor.onSurface)
                if state == .current {
                    HayReelProgressBar(value: IPTVGuideProgramText.progress(detail.program, at: now))
                }
                Text(synopsis)
                    .font(.hayBody)
                    .foregroundStyle(HayReelColor.onSurface)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(HayReelMetrics.padding)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(watchTitle(state: state), action: onWatch)
                .buttonStyle(HayReelPrimaryButtonStyle())
                .padding(.horizontal, HayReelMetrics.padding)
                .padding(.vertical, 12)
                .background(HayReelColor.background)
        }
    }

    private var timeRange: String {
        let start = detail.program.startDate.formatted(date: .omitted, time: .shortened)
        let end = detail.program.endDate.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }

    private var synopsis: String {
        let text = detail.program.synopsis?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "No description is available for this programme." : text
    }

    private func watchTitle(state: IPTVGuideProgramState) -> String {
        state == .current ? "Watch Now" : "Watch \(detail.channel.name) Now"
    }
}

struct IPTVGuideCategoryPicker: View {
    let categories: [IPTVCategory]
    let frequent: [String]
    let selected: String?
    let initialPosition: IPTVGuideCategoryPickerID
    let select: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let projection = IPTVGuideCategoryPickerModel.projection(
            categories: categories.map(\.name), query: query, frequent: frequent)
        NavigationStack {
            VStack(spacing: 0) {
                TextField("Search categories", text: $query)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(
                        HayReelColor.surfaceVariant,
                        in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius, style: .continuous))
                    .padding(.horizontal, HayReelMetrics.padding)
                    .padding(.vertical, 8)
                ScrollViewReader { proxy in
                    List {
                        if trimmed.isEmpty {
                            categoryButton("All Categories", count: nil, choice: nil, id: .allCategories)
                        }
                        if !projection.frequent.isEmpty {
                            Section {
                                ForEach(projection.frequent, id: \.self) { name in
                                    categoryButton(name, count: counts[name], choice: name, id: .category(name))
                                }
                            } header: {
                                Text("Frequent")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(HayReelColor.secondaryText)
                            }
                        }
                        if !projection.remaining.isEmpty {
                            Section {
                                ForEach(projection.remaining, id: \.self) { name in
                                    categoryButton(name, count: counts[name], choice: name, id: .category(name))
                                }
                            }
                        }
                        if !trimmed.isEmpty && projection.frequent.isEmpty && projection.remaining.isEmpty {
                            Text("No categories match “\(trimmed)”")
                                .font(.subheadline)
                                .foregroundStyle(HayReelColor.secondaryText)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .listRowBackground(Color.clear)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(HayReelColor.background)
                    .onAppear {
                        guard initialPosition != .allCategories else { return }
                        Task { @MainActor in
                            await Task.yield()
                            proxy.scrollTo(initialPosition, anchor: .center)
                        }
                    }
                }
            }
            .background(HayReelColor.background)
            .navigationTitle("Categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(HayReelColor.background)
        .preferredColorScheme(.dark)
    }

    private var counts: [String: Int] {
        Dictionary(categories.map { ($0.name, $0.channelCount) }, uniquingKeysWith: { first, _ in first })
    }

    private func categoryButton(_ title: String, count: Int?, choice: String?, id: IPTVGuideCategoryPickerID) -> some View {
        let isSelected = choice == nil ? selected == nil : selected == choice
        return Button {
            select(choice)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Text(title)
                    .foregroundStyle(HayReelColor.onSurface)
                Spacer(minLength: 8)
                if let count {
                    Text("\(count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(HayReelColor.secondaryText)
                }
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(HayReelColor.onSurface)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(id)
        .listRowBackground(HayReelColor.surface)
        .accessibilityLabel(count.map { "\(title), \($0) channels" } ?? title)
        .accessibilityAddTraits(isSelected ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }
}
