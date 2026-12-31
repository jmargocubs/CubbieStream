import CoreGraphics
import Foundation

// Provenance (Kyro X Live TV guide, Build 3 Worker C)
// Category/favorites/search row derivation, the paging window and the browsing-context restoration
// rules were adapted by hand from the Kyro-original Live TV donor jmargocubs/Kyro @ ae62d49f
// (LiveTVPagedChannelModel.swift, LiveTVBrowsingContext.swift, Guide/LiveTVGuideView.swift). They are
// pure values over IPTVChannel/EPGProgram: IPTVService stays the only catalog and guide owner.

/// The selected provider's channels grouped for browsing. Built once per catalog revision off the
/// main actor so a 40,000-channel provider never regroups inside a SwiftUI body.
struct IPTVGuideCatalog: Sendable {
    let providerID: UUID?
    let channels: [IPTVChannel]
    /// Sorted with the same rules the Live TV home used (`localizedStandardCompare`).
    let categories: [IPTVCategory]
    private let indicesByCategory: [String: [Int]]
    private let indexByID: [String: Int]

    static let empty = IPTVGuideCatalog(channels: [], providerID: nil)

    /// - Parameter providerID: when set, only that provider's channels are kept.
    init(channels all: [IPTVChannel], providerID: UUID?) {
        let source = providerID.map { id in all.filter { $0.providerID == id } } ?? all
        var indices: [String: [Int]] = [:]
        var byID: [String: Int] = [:]
        byID.reserveCapacity(source.count)
        for (offset, channel) in source.enumerated() {
            indices[channel.category, default: []].append(offset)
            if byID[channel.id] == nil { byID[channel.id] = offset }
        }
        self.providerID = providerID
        channels = source
        indicesByCategory = indices
        indexByID = byID
        categories = indices
            .map { IPTVCategory(id: $0.key, name: $0.key, channelCount: $0.value.count) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var categoryNames: [String] { categories.map(\.name) }

    func contains(category: String) -> Bool { indicesByCategory[category] != nil }

    func preview(category: String, limit: Int) -> [IPTVChannel] {
        (indicesByCategory[category] ?? []).prefix(max(0, limit)).map { channels[$0] }
    }

    func channels(for ids: [String]) -> [IPTVChannel] {
        ids.compactMap { indexByID[$0].map { channels[$0] } }
    }

    func favorites(for ids: Set<String>) -> [IPTVChannel] {
        ids.compactMap { indexByID[$0] }.sorted().map { channels[$0] }
    }

    /// The grid rows for a category / favorites filter, in catalog order.
    func rows(category: String?, favoritesOnly: Bool, favoriteIDs: Set<String>) -> [IPTVChannel] {
        var rows: [IPTVChannel]
        if let category {
            rows = (indicesByCategory[category] ?? []).map { channels[$0] }
        } else {
            rows = channels
        }
        if favoritesOnly && category == nil { return favorites(for: favoriteIDs) }
        if favoritesOnly { rows = rows.filter { favoriteIDs.contains($0.id) } }
        return rows
    }

    /// Search results narrowed by the same filters; search order is preserved.
    static func narrow(_ results: [IPTVChannelSearchResult], category: String?, favoritesOnly: Bool,
                       favoriteIDs: Set<String>) -> [IPTVChannel] {
        results.compactMap { result in
            if let category, result.channel.category != category { return nil }
            if favoritesOnly, !favoriteIDs.contains(result.channel.id) { return nil }
            return result.channel
        }
    }
}

/// Which rows the lazy grid has been asked to build. The whole filtered list is kept, but only a
/// growing prefix is handed to the `ForEach`, so opening an "All channels" guide of 40,000 rows
/// builds tens of rows rather than the catalog.
struct IPTVGuidePager: Equatable {
    static let pageSize = 60
    /// Rows from the end of the window at which the next page is requested.
    static let prefetch = 16

    private(set) var limit = IPTVGuidePager.pageSize

    mutating func reset() { limit = Self.pageSize }

    func visibleCount(total: Int) -> Int { min(max(0, total), limit) }

    /// Grows the window when `index` is near its end. Returns true when it grew.
    @discardableResult
    mutating func rowAppeared(index: Int, total: Int) -> Bool {
        guard limit < total, index >= limit - Self.prefetch else { return false }
        limit += Self.pageSize
        return true
    }

    /// Makes sure `index` (plus a prefetch margin) is inside the window, for position restoration.
    mutating func ensure(index: Int) {
        guard index >= 0 else { return }
        let needed = index + Self.prefetch + 1
        guard needed > limit else { return }
        limit = ((needed + Self.pageSize - 1) / Self.pageSize) * Self.pageSize
    }
}

/// Where the guide was when the viewer opened a channel, so coming back (or reopening Live TV
/// after switching providers) lands on the same filter, time and channel.
struct IPTVGuideBrowsingContext: Codable, Equatable, Sendable {
    var category: String?
    var favoritesOnly = false
    var searchQuery = ""
    /// The time at the grid's leading edge. Stored as an instant, not an x offset, because the
    /// timeline window moves between sessions.
    var leadingTime: Date?
    /// The last channel opened from the guide; anchors the vertical position.
    var channelID: String?

    /// Drops a category the provider no longer has, so a refreshed catalog never restores an empty guide.
    func reconciled(with catalog: IPTVGuideCatalog) -> IPTVGuideBrowsingContext {
        var copy = self
        if let category, !catalog.contains(category: category) { copy.category = nil }
        return copy
    }
}

/// Per-provider context persisted in UserDefaults. Holds no URLs, credentials or channel names.
struct IPTVGuideBrowsingStore {
    static let defaultsKey = "iptv.guideContext.v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func context(for providerID: UUID) -> IPTVGuideBrowsingContext? {
        all()[providerID.uuidString]
    }

    func save(_ context: IPTVGuideBrowsingContext, for providerID: UUID) {
        var stored = all()
        stored[providerID.uuidString] = context
        write(stored)
    }

    func remove(providerID: UUID) {
        var stored = all()
        guard stored.removeValue(forKey: providerID.uuidString) != nil else { return }
        write(stored)
    }

    private func all() -> [String: IPTVGuideBrowsingContext] {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let stored = try? JSONDecoder().decode([String: IPTVGuideBrowsingContext].self, from: data)
        else { return [:] }
        return stored
    }

    private func write(_ stored: [String: IPTVGuideBrowsingContext]) {
        if let data = try? JSONEncoder().encode(stored) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

enum IPTVGuideRestore {
    /// A point offset for a row, never `scrollTo(id:)`: id scrolling evaluates every row before the
    /// target in a lazy stack (Kyro donor measured 40,020 row closures for row 20,000).
    static func offsetY(rowIndex: Int, metrics: IPTVGuideMetrics, rowsAbove: Int = 2) -> CGFloat {
        guard rowIndex > 0 else { return 0 }
        return CGFloat(max(0, rowIndex - rowsAbove)) * metrics.rowHeight
    }

    /// The x offset that shows `leadingTime` again, or nil when that time is outside today's window
    /// (the guide then opens on "now" instead of a stale position).
    static func offsetX(leadingTime: Date?, timeline: IPTVGuideTimeline) -> CGFloat? {
        guard let leadingTime, leadingTime > timeline.start, leadingTime < timeline.end else { return nil }
        return timeline.x(for: leadingTime)
    }
}

/// A programme the viewer opened from the guide.
struct IPTVGuideDetail: Identifiable, Equatable {
    let channel: IPTVChannel
    let program: EPGProgram
    var id: String { "\(channel.id)|\(program.id)" }
}

enum IPTVGuideProgramText {
    static func status(_ state: IPTVGuideProgramState, program: EPGProgram, now: Date) -> String {
        switch state {
        case .past: return "Ended"
        case .current:
            return "On now · \(remaining(program, at: now))"
        case .upcoming:
            let minutes = Int((program.startDate.timeIntervalSince(now) / 60).rounded(.up))
            if minutes < 60 { return "Starts in \(max(1, minutes)) min" }
            return "Starts \(program.startDate.formatted(.relative(presentation: .named)))"
        }
    }

    /// Fraction of a programme already aired, clamped to 0...1.
    static func progress(_ program: EPGProgram, at now: Date) -> Double {
        let length = program.endDate.timeIntervalSince(program.startDate)
        guard length > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(program.startDate) / length))
    }

    /// Time remaining on a current programme ("12 min left").
    static func remaining(_ program: EPGProgram, at now: Date) -> String {
        HayReelLiveTVPresentation.remainingText(for: program, at: now)
    }
}
