import CoreGraphics
import Foundation

/// Bounded guide window and the map from an instant to a horizontal position.
/// Width follows absolute time, so a programme keeps its length across a daylight-saving change.
/// Tick marks use the zone's offset for each date, including 30- and 45-minute zones.
struct IPTVGuideTimeline: Equatable, Sendable {
    struct Tick: Identifiable, Equatable, Sendable {
        let date: Date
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
        let span = now.addingTimeInterval(lookAhead).timeIntervalSince(start) / Self.slot
        let slots = span.rounded(.up)
        self.start = start
        end = start.addingTimeInterval(max(1, slots) * Self.slot)
        self.pointsPerMinute = pointsPerMinute
        self.timeZone = timeZone
    }

    var interval: DateInterval { DateInterval(start: start, end: end) }
    var width: CGFloat { x(for: end) }

    func x(for date: Date) -> CGFloat {
        let minutes = min(max(date.timeIntervalSince(start), 0), end.timeIntervalSince(start)) / 60
        return CGFloat(minutes) * pointsPerMinute
    }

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

    /// The window should be rebuilt when `now` falls outside it, or when fewer than three hours remain.
    func needsRebuild(at now: Date) -> Bool {
        now < start || end.timeIntervalSince(now) < 3 * 60 * 60
    }

    func scrollOffset(showing now: Date, history: TimeInterval = 30 * 60) -> CGFloat {
        max(0, x(for: now) - CGFloat(history / 60) * pointsPerMinute)
    }

    /// Local half-hour floor. Uses `secondsFromGMT(for:)` of this date rather than a fixed offset.
    static func halfHourFloor(_ date: Date, in timeZone: TimeZone) -> Date {
        let offset = TimeInterval(timeZone.secondsFromGMT(for: date))
        let local = date.timeIntervalSince1970 + offset
        let floored = (local / slot).rounded(.down) * slot
        return Date(timeIntervalSince1970: floored - offset)
    }
}

/// The horizontal slice a row should build. Quantized so a small scroll does not rebuild every cell.
struct IPTVGuideVisibleSpan: Equatable, Sendable {
    let render: ClosedRange<CGFloat>
    let edge: ClosedRange<CGFloat>

    init(offsetX: CGFloat, viewportWidth: CGFloat, bucketWidth: CGFloat) {
        let bucket = max(bucketWidth, 1)
        let index = max(0, (max(offsetX, 0) / bucket).rounded(.down))
        let origin = index * bucket
        render = max(0, origin - bucket) ... origin + 2 * bucket + max(viewportWidth, 0)
        edge = origin ... origin + bucket
    }

    func renders(_ cell: IPTVGuideCell) -> Bool {
        overlaps(render, cell)
    }

    func pinsTitle(of cell: IPTVGuideCell) -> Bool {
        overlaps(edge, cell)
    }

    private func overlaps(_ span: ClosedRange<CGFloat>, _ cell: IPTVGuideCell) -> Bool {
        cell.x <= span.upperBound && cell.x + cell.width >= span.lowerBound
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

/// A tap tunes only the programme that is on now. Past and upcoming open details.
enum IPTVGuideAction: Equatable, Sendable {
    case tune
    case showDetails

    init(_ program: EPGProgram, at now: Date) {
        self = IPTVGuideProgramState(program, at: now) == .current ? .tune : .showDetails
    }
}

struct IPTVGuideCell: Identifiable, Equatable, Sendable {
    let program: EPGProgram
    let x: CGFloat
    let width: CGFloat
    let startsBeforeWindow: Bool
    var id: String { program.id }

    static let minimumWidth: CGFloat = 3

    /// Sorts by start, drops empty or out-of-window programmes, and pushes a later overlap to the previous visible end.
    static func cells(for programs: [EPGProgram], in timeline: IPTVGuideTimeline) -> [IPTVGuideCell] {
        var placed: [IPTVGuideCell] = []
        var occupiedUntil = timeline.start
        for program in programs.sorted(by: { $0.startDate < $1.startDate }) {
            guard program.endDate > program.startDate,
                  program.endDate > timeline.start,
                  program.startDate < timeline.end else { continue }
            let clippedStart = max(program.startDate, occupiedUntil)
            guard program.endDate > clippedStart else { continue }
            let x = timeline.x(for: clippedStart)
            let width = max(minimumWidth, timeline.x(for: program.endDate) - x)
            placed.append(IPTVGuideCell(program: program, x: x, width: width,
                                         startsBeforeWindow: program.startDate < timeline.start))
            occupiedUntil = max(occupiedUntil, program.endDate)
        }
        return placed
    }
}

enum IPTVGuideContentState: Equatable, Sendable {
    case setup
    case loading
    case failed(String)
    case noChannels
    case noMatches
    case ready

    /// Channels that are already on screen stay `.ready` during a failed or in-flight refresh.
    static func resolve(hasProviders: Bool, isLoading: Bool, errorMessage: String?, channelCount: Int,
                        visibleCount: Int) -> Self {
        guard hasProviders else { return .setup }
        guard channelCount > 0 else {
            if isLoading { return .loading }
            if let errorMessage { return .failed(errorMessage) }
            return .noChannels
        }
        return visibleCount == 0 ? .noMatches : .ready
    }
}

struct IPTVGuideMetrics: Equatable, Sendable {
    let channelColumnWidth: CGFloat
    let rowHeight: CGFloat
    let headerHeight: CGFloat
    let logoSize: CGSize

    static let regular = Self(channelColumnWidth: 116, rowHeight: 64, headerHeight: 36,
                              logoSize: CGSize(width: 36, height: 30))
    static let compact = Self(channelColumnWidth: 100, rowHeight: 54, headerHeight: 28,
                              logoSize: CGSize(width: 30, height: 24))
}

/// Scroll target for the category picker. All Categories is not the same as a category with that name.
enum IPTVGuideCategoryPickerID: Hashable, Sendable {
    case allCategories
    case category(String)
}

/// Last picker row the viewer landed on, remembered separately for each provider.
struct IPTVGuideCategoryPickerState {
    private var lastVisibleByProvider: [UUID: IPTVGuideCategoryPickerID] = [:]

    func target(providerID: UUID, selectedCategory: String?, categories: [String]) -> IPTVGuideCategoryPickerID {
        let valid = Set(categories.map(IPTVGuideCategoryPickerID.category))
        if let remembered = lastVisibleByProvider[providerID],
           remembered == .allCategories || valid.contains(remembered) {
            return remembered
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

enum IPTVGuideCategoryPickerModel {
    static func filteredCategories(_ categories: [String], query: String) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return categories }
        return categories.filter { $0.localizedCaseInsensitiveContains(trimmed) }
    }

    /// Favorite count, then catalogue size, then the original category order.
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
            .sorted { lhs, rhs in
                let left = (favoriteCounts[lhs.element.name, default: 0], lhs.element.channelCount)
                let right = (favoriteCounts[rhs.element.name, default: 0], rhs.element.channelCount)
                return left == right ? lhs.offset < rhs.offset : left > right
            }
            .prefix(limit)
            .map(\.element.name)
    }

    struct Projection: Equatable {
        let frequent: [String]
        let remaining: [String]
    }

    static func projection(categories: [String], query: String, frequent: [String]) -> Projection {
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let shownFrequent = searching ? [] : frequent
        let hidden = Set(shownFrequent)
        let filtered = filteredCategories(categories, query: query)
        let remaining = hidden.isEmpty ? filtered : filtered.filter { !hidden.contains($0) }
        return Projection(frequent: shownFrequent, remaining: remaining)
    }
}

/// Cells for the current guide revision and timeline. An uncacheable read is rebuilt and not stored.
@MainActor
final class IPTVGuideCellCache {
    static let capacity = 96

    private struct Key: Equatable {
        let revision: Int
        let timeline: IPTVGuideTimeline
    }

    private var key: Key?
    private var storage: [String: [IPTVGuideCell]] = [:]
    /// Most recently used channel first.
    private var recency: [String] = []

    private(set) var hitCount = 0
    private(set) var missCount = 0
    private(set) var evictionCount = 0

    var entryCount: Int { storage.count }

    func cells(for channel: IPTVChannel, revision: Int, timeline: IPTVGuideTimeline,
               cacheable: Bool = true, programs: () -> [EPGProgram]) -> [IPTVGuideCell] {
        let next = Key(revision: revision, timeline: timeline)
        if next != key {
            key = next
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
        if storage.count > Self.capacity, let oldest = recency.popLast() {
            storage.removeValue(forKey: oldest)
            evictionCount += 1
        }
        return built
    }

    private func touch(_ channelID: String) {
        if let index = recency.firstIndex(of: channelID) { recency.remove(at: index) }
        recency.insert(channelID, at: 0)
    }
}
