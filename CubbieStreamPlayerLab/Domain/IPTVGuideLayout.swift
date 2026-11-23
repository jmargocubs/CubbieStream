import CoreGraphics
import Foundation

// Provenance (Kyro X Live TV guide, Build 3 Worker C)
// The timeline math, windowed cell placement, visible-span quantization, content-state resolution,
// category-picker state and memoizing cell cache in this file were adapted by hand from the
// Kyro-original Live TV guide in the read-only donor jmargocubs/Kyro @ ae62d49f
// (iosApp/iosApp/LiveTV/Guide/LiveTVGuideLayout.swift, LiveTVGuideCategoryPickerState.swift and the
// cell cache in LiveTVGuideView.swift). They were re-typed onto Kyro X's own IPTVChannel/EPGProgram
// values. No Silo-derived (AGPL) code, colors or branding is included, and nothing here owns a
// catalog, engine or playback session: IPTVService stays the only Live TV catalog and playback still
// goes through PlaybackCoordinator.startLive.

/// The guide's bounded time window and the mapping from instants to horizontal positions.
///
/// Positions come from absolute time, so a programme keeps its real width across a daylight-saving
/// change. Ticks are aligned to local half hours, including zones with 30- and 45-minute offsets.
struct IPTVGuideTimeline: Equatable, Sendable {
    struct Tick: Identifiable, Equatable, Sendable {
        let date: Date
        /// True on the local hour, for a stronger label.
        let isHour: Bool
        var id: TimeInterval { date.timeIntervalSince1970 }
    }

    static let slot: TimeInterval = 30 * 60

    let start: Date
    let end: Date
    let pointsPerMinute: CGFloat
    let timeZone: TimeZone

    init(now: Date, timeZone: TimeZone, lookBack: TimeInterval = 60 * 60,
         lookAhead: TimeInterval = 12 * 60 * 60, pointsPerMinute: CGFloat = 4) {
        let start = Self.halfHourFloor(now.addingTimeInterval(-lookBack), in: timeZone)
        let slots = (now.addingTimeInterval(lookAhead).timeIntervalSince(start) / Self.slot).rounded(.up)
        self.start = start
        end = start.addingTimeInterval(max(1, slots) * Self.slot)
        self.pointsPerMinute = pointsPerMinute
        self.timeZone = timeZone
    }

    var interval: DateInterval { DateInterval(start: start, end: end) }
    var width: CGFloat { x(for: end) }

    /// Horizontal position of `date`, clamped to the window.
    func x(for date: Date) -> CGFloat {
        let minutes = min(max(date.timeIntervalSince(start), 0), end.timeIntervalSince(start)) / 60
        return CGFloat(minutes) * pointsPerMinute
    }

    /// The instant at horizontal position `x`, the inverse of `x(for:)`.
    func date(forX x: CGFloat) -> Date {
        let minutes = Double(max(0, x) / max(pointsPerMinute, 0.0001))
        return start.addingTimeInterval(min(minutes * 60, end.timeIntervalSince(start)))
    }

    var ticks: [Tick] {
        stride(from: start.timeIntervalSince1970, to: end.timeIntervalSince1970, by: Self.slot).map { seconds in
            let date = Date(timeIntervalSince1970: seconds)
            let local = Int(seconds) + timeZone.secondsFromGMT(for: date)
            return Tick(date: date, isHour: local % 3_600 == 0)
        }
    }

    /// True once the window no longer leaves room ahead of `now`, so the guide should re-anchor.
    func needsRebuild(at now: Date) -> Bool {
        now < start || end.timeIntervalSince(now) < 3 * 60 * 60
    }

    /// The scroll offset that shows `now` with `history` of the past before it.
    func scrollOffset(showing now: Date, history: TimeInterval = 30 * 60) -> CGFloat {
        max(0, x(for: now) - CGFloat(history / 60) * pointsPerMinute)
    }

    static func halfHourFloor(_ date: Date, in timeZone: TimeZone) -> Date {
        let offset = TimeInterval(timeZone.secondsFromGMT(for: date))
        let local = date.timeIntervalSince1970 + offset
        let floored = (local / slot).rounded(.down) * slot
        return Date(timeIntervalSince1970: floored - offset)
    }
}

/// The slice of the timeline a row builds, quantized to whole hours of scroll offset so scrolling
/// changes it rarely and a row builds only the programmes near the screen.
///
/// `edge` is the span the viewport's leading edge can cross while the quantized offset is
/// unchanged; only programmes overlapping it can straddle that edge and need their title pinned.
struct IPTVGuideVisibleSpan: Equatable, Sendable {
    let render: ClosedRange<CGFloat>
    let edge: ClosedRange<CGFloat>

    init(offsetX: CGFloat, viewportWidth: CGFloat, bucketWidth: CGFloat) {
        let width = max(bucketWidth, 1)
        let bucket = max(0, (max(offsetX, 0) / width).rounded(.down))
        let lower = bucket * width
        render = max(0, lower - width) ... lower + 2 * width + max(viewportWidth, 0)
        edge = lower ... lower + width
    }

    func renders(_ cell: IPTVGuideCell) -> Bool {
        cell.x <= render.upperBound && cell.x + cell.width >= render.lowerBound
    }

    func pinsTitle(of cell: IPTVGuideCell) -> Bool {
        cell.x <= edge.upperBound && cell.x + cell.width >= edge.lowerBound
    }
}

enum IPTVGuideProgramState: Equatable, Sendable {
    case past
    case current
    case upcoming

    init(_ program: EPGProgram, at now: Date) {
        if program.endDate <= now { self = .past }
        else if program.startDate <= now { self = .current }
        else { self = .upcoming }
    }
}

/// What a tap on a programme does. Only the airing programme tunes; anything else shows details.
enum IPTVGuideAction: Equatable, Sendable {
    case tune
    case showDetails

    init(_ program: EPGProgram, at now: Date) {
        self = IPTVGuideProgramState(program, at: now) == .current ? .tune : .showDetails
    }
}

/// One programme placed on the timeline, clipped to the window.
struct IPTVGuideCell: Identifiable, Equatable, Sendable {
    let program: EPGProgram
    let x: CGFloat
    let width: CGFloat
    /// True when the programme began before the window, so its leading edge is cut off.
    let startsBeforeWindow: Bool
    var id: String { program.id }

    static let minimumWidth: CGFloat = 3

    /// Drops programmes outside the window and the overlaps that a sloppy XMLTV feed produces, so a
    /// row never stacks two cells on top of each other. Input is expected in any order.
    static func cells(for programs: [EPGProgram], in timeline: IPTVGuideTimeline) -> [IPTVGuideCell] {
        var result: [IPTVGuideCell] = []
        var lastEnd = timeline.start
        for program in programs.sorted(by: { $0.startDate < $1.startDate }) {
            guard program.endDate > timeline.start, program.startDate < timeline.end,
                  program.endDate > program.startDate else { continue }
            // Clip a programme that starts before the previous one ended.
            let visibleStart = max(program.startDate, lastEnd)
            guard program.endDate > visibleStart else { continue }
            let x = timeline.x(for: visibleStart)
            let width = max(minimumWidth, timeline.x(for: program.endDate) - x)
            result.append(IPTVGuideCell(program: program, x: x, width: width,
                                        startsBeforeWindow: program.startDate < timeline.start))
            lastEnd = max(lastEnd, program.endDate)
        }
        return result
    }
}

/// Which screen the guide shows instead of, or above, its grid.
enum IPTVGuideContentState: Equatable, Sendable {
    case setup
    case loading
    case failed(String)
    case noChannels
    case noMatches
    case ready

    static func resolve(hasProviders: Bool, isLoading: Bool, errorMessage: String?, channelCount: Int,
                        visibleCount: Int) -> Self {
        guard hasProviders else { return .setup }
        guard channelCount > 0 else {
            if isLoading { return .loading }
            if let errorMessage { return .failed(errorMessage) }
            return .noChannels
        }
        // A failed refresh keeps the last channels visible; the banner reports it.
        return visibleCount == 0 ? .noMatches : .ready
    }

    /// The one-line notice above a ready grid, if any.
    static func banner(errorMessage: String?, catalogNotice: String?, guideMessage: String?,
                       hasGuide: Bool, isGuideLoading: Bool) -> String? {
        if let errorMessage { return errorMessage }
        if let catalogNotice { return catalogNotice }
        if isGuideLoading { return nil }
        if let guideMessage { return guideMessage }
        return hasGuide ? nil : "Program guide unavailable"
    }
}

/// Guide geometry.
struct IPTVGuideMetrics: Equatable, Sendable {
    let channelColumnWidth: CGFloat
    let rowHeight: CGFloat
    let headerHeight: CGFloat
    let logoSize: CGSize

    static let regular = Self(channelColumnWidth: 116, rowHeight: 64, headerHeight: 36,
                              logoSize: CGSize(width: 36, height: 30))
}

// MARK: - Category picker

/// Stable scroll targets for the category picker. The all-categories row is distinct from any
/// provider category with the same display text.
enum IPTVGuideCategoryPickerID: Hashable, Sendable {
    case allCategories
    case category(String)
}

/// Keeps the last visible picker row independently for each provider. View state only.
struct IPTVGuideCategoryPickerState {
    private var lastVisibleByProvider: [UUID: IPTVGuideCategoryPickerID] = [:]

    func target(providerID: UUID, selectedCategory: String?, categories: [String]) -> IPTVGuideCategoryPickerID {
        let valid = Set(categories.map(IPTVGuideCategoryPickerID.category))
        if let lastVisible = lastVisibleByProvider[providerID],
           lastVisible == .allCategories || valid.contains(lastVisible) {
            return lastVisible
        }
        if let selectedCategory {
            let selected = IPTVGuideCategoryPickerID.category(selectedCategory)
            if valid.contains(selected) { return selected }
        }
        return .allCategories
    }

    mutating func remember(_ id: IPTVGuideCategoryPickerID?, providerID: UUID, categories: [String]) {
        guard let id else { return }
        let valid = Set(categories.map(IPTVGuideCategoryPickerID.category))
        guard id == .allCategories || valid.contains(id) else { return }
        lastVisibleByProvider[providerID] = id
    }
}

/// Pure presentation data for the category picker: searchable plus frequently used groups.
enum IPTVGuideCategoryPickerModel {
    static func filteredCategories(_ categories: [String], query: String) -> [String] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return categories }
        return categories.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    /// Ranks categories by how many favorites they hold, then by size, then by catalog order.
    static func frequentCategories(categories: [IPTVCategory], channels: [IPTVChannel],
                                   favoriteIDs: Set<String>, limit: Int = 4) -> [String] {
        guard limit > 0 else { return [] }
        var favoriteCounts: [String: Int] = [:]
        if !favoriteIDs.isEmpty {
            for channel in channels where favoriteIDs.contains(channel.id) {
                favoriteCounts[channel.category, default: 0] += 1
            }
        }
        return categories.enumerated()
            .sorted {
                let lhs = (favoriteCounts[$0.element.name, default: 0], $0.element.channelCount)
                let rhs = (favoriteCounts[$1.element.name, default: 0], $1.element.channelCount)
                return lhs == rhs ? $0.offset < $1.offset : lhs > rhs
            }
            .prefix(limit)
            .map(\.element.name)
    }

    struct Projection: Equatable {
        let frequent: [String]
        let remaining: [String]
    }

    static func projection(categories: [String], query: String, frequent: [String]) -> Projection {
        let isSearching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let shownFrequent = isSearching ? [] : frequent
        let excluded = Set(shownFrequent)
        let filtered = filteredCategories(categories, query: query)
        return Projection(frequent: shownFrequent,
                          remaining: excluded.isEmpty ? filtered : filtered.filter { !excluded.contains($0) })
    }
}

// MARK: - Memoized rows

/// Programme cells per channel for the current guide revision and window, built once per row.
/// Not observed: it only memoizes values derived from observed service state.
@MainActor
final class IPTVGuideCellCache {
    /// Roughly seven iPhone viewports of 64-point rows; enough to backtrack without retaining every
    /// row visited in a 40,000-channel catalog.
    static let capacity = 96

    private struct Key: Equatable {
        let revision: Int
        let timeline: IPTVGuideTimeline
    }

    private var key: Key?
    private var storage: [String: [IPTVGuideCell]] = [:]
    /// Most recently used first. Small on purpose: an array is cheaper than a linked list here.
    private var recency: [String] = []

    private(set) var hitCount = 0
    private(set) var missCount = 0
    private(set) var evictionCount = 0

    var entryCount: Int { storage.count }

    /// `cacheable` is false while the channel's listings could still arrive; such cells are rebuilt
    /// on every read and never stored, so a row built before its guide loaded does not stay empty.
    func cells(for channel: IPTVChannel, revision: Int, timeline: IPTVGuideTimeline,
               cacheable: Bool = true, programs: () -> [EPGProgram]) -> [IPTVGuideCell] {
        let key = Key(revision: revision, timeline: timeline)
        if key != self.key {
            self.key = key
            storage.removeAll(keepingCapacity: true)
            recency.removeAll(keepingCapacity: true)
        }
        if cacheable, let cached = storage[channel.id] {
            hitCount += 1
            touch(channel.id)
            return cached
        }
        missCount += 1
        let built = IPTVGuideCell.cells(for: programs(), in: timeline)
        guard cacheable else { return built }
        storage[channel.id] = built
        touch(channel.id)
        if storage.count > Self.capacity, let evicted = recency.popLast() {
            storage.removeValue(forKey: evicted)
            evictionCount += 1
        }
        return built
    }

    private func touch(_ channelID: String) {
        if let index = recency.firstIndex(of: channelID) { recency.remove(at: index) }
        recency.insert(channelID, at: 0)
    }
}
