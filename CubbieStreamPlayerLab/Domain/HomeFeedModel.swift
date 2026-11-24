import CoreGraphics
import Foundation

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Provenance: written for Kyro X, adapting the screen structure (resume-first rows, 16:9 stills for
// Continue Watching / Next Up, 2:3 poster shelves, header/gutter/spacing metrics) of the Silo
// Apple client's Home feed. The numeric layout metrics and the "time left" / "S01E02 · Title"
// caption rules below are derived from, and so are treated as adaptations of, these AGPL-3.0-or-later files
// in jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca:
//   iosApp/iosApp/Screens/Home/Feed/HomeFeedKit.swift  (HomeFeedMetrics, HomeFeed, HomeFeedMeta)
//   iosApp/iosApp/Screens/Home/SectionRow.swift         (episode/resume row shape selection)
// No Silo networking, model, database or player code is used; everything here operates on Kyro X's
// provider-neutral `MediaItem` / `DiscoveryRow`. See docs/silo-agpl-compliance.md.

/// Layout constants for the resume-first Home feed.
enum HomeFeedMetrics {
    /// True 2:3 poster ratio (height / width).
    static let posterAspect: CGFloat = 3.0 / 2.0
    static let posterWidth: CGFloat = 126
    /// 16:9 still used by Continue Watching and Next Up: one card plus a peek of the next.
    static let stillWidth: CGFloat = 240
    /// Runway under the last row so captions clear the floating tab bar.
    static let bottomRunway: CGFloat = 96
    static let posterRadius: CGFloat = 10
    static let stillRadius: CGFloat = 12
    static let gutter: CGFloat = 16
    static let cardSpacing: CGFloat = 10
    static let sectionSpacing: CGFloat = 30
    /// Header baseline to the top of the artwork.
    static let headerGap: CGFloat = 12

    static func stillHeight(width: CGFloat = stillWidth) -> CGFloat { (width * 9.0 / 16.0).rounded() }
    static func posterHeight(width: CGFloat = posterWidth) -> CGFloat { (width * posterAspect).rounded() }
}

enum HomeFeedCardStyle: Equatable {
    /// 16:9 stills with a progress rail: where you are inside a runtime.
    case still
    /// 2:3 posters.
    case poster
}

/// One Home shelf, ready to draw.
struct HomeFeedSection: Identifiable {
    let kind: DiscoveryKind?
    let title: String
    let icon: String?
    let style: HomeFeedCardStyle
    let items: [MediaItem]
    var hasMore: Bool
    var shelfID: String? = nil
    var id: String { kind?.id ?? shelfID ?? title }
}

/// Orders and shapes Home's shelves. Continue Watching leads, Next Up follows it, then the
/// library shelves in the configured order. Nothing here starts a request or reads a provider.
enum HomeFeedPlanner {
    static func sections(rows: [DiscoveryRow], nextUp: [MediaItem],
                         supplementalRows: [DiscoveryKind: [MediaItem]] = [:],
                         catalogMovies: [MediaItem] = [], catalogSeries: [MediaItem] = [],
                         configuration: HomeRowConfiguration = .standard) -> [HomeFeedSection] {
        let combined = configuration.visibleRows.map { id in
            var row = rows.first { $0.kind == id.source }
                ?? DiscoveryRow(kind: id.source, items: [], hasMore: false, nextStartIndex: 0)
            row.items += supplementalRows[id.source] ?? []
            return row
        }
        let planned = HomeRowPlanner.rows(from: combined, configuration: configuration)
        var result: [HomeFeedSection] = planned.map { row in
            let resume = row.kind == .continueWatching
            return HomeFeedSection(
                kind: row.kind, title: row.kind.rawValue, icon: resume ? "play.circle.fill" : nil,
                style: resume ? .still : .poster, items: row.items, hasMore: row.hasMore)
        }
        if !nextUp.isEmpty {
            let upNext = HomeFeedSection(kind: .nextUp, title: "Next Up", icon: nil, style: .still,
                                         items: dedupedEpisodes(nextUp), hasMore: false)
            // Next Up sits straight after Continue Watching, or first when there is none.
            let index = result.first?.kind == .continueWatching ? 1 : 0
            result.insert(upNext, at: index)
        }
        for (title, items) in [("Movies", catalogMovies), ("TV Shows", catalogSeries)] where !items.isEmpty {
            result.append(HomeFeedSection(kind: nil, title: title, icon: nil, style: .poster,
                                          items: items, hasMore: false))
        }
        return result
    }

    /// Keep native cards and their detail/play actions. A canonical card already represented
    /// by a native card must not be rendered again, even if it has more provider availabilities.
    static func additions(_ catalog: [UnifiedLibraryItem], excluding native: [MediaItem],
                          providerID: UnifiedProviderID?) -> [UnifiedLibraryItem] {
        guard let providerID else { return catalog }
        let nativeIDs = Set(native.map(\.id))
        let nativeRecords = native.compactMap { UnifiedProviderMapping.item($0, providerID: providerID) }
        let matches = Set(UnifiedLibraryIdentity.reconcile(nativeRecords + catalog)
            .filter { $0.availability.contains { $0.providerID == providerID && nativeIDs.contains($0.providerItemID) } }
            .flatMap(\.availability))
        return catalog.filter { !$0.availability.contains(where: { availability in
            (availability.providerID == providerID && nativeIDs.contains(availability.providerItemID))
                || matches.contains(availability)
        }) }
    }

    /// One Next Up card per series, in the provider's order, and never one already resuming above.
    private static func dedupedEpisodes(_ items: [MediaItem]) -> [MediaItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.seriesID ?? $0.id).inserted }
    }
}

/// Caption and progress rules for Home cards.
enum HomeFeedMeta {
    private static let ticksPerSecond = 10_000_000.0

    /// 0...1, or nil when there is no resume position or no known runtime.
    static func progress(for item: MediaItem) -> Double? {
        guard item.resumePositionTicks > 0, let minutes = item.runtimeMinutes, minutes > 0 else { return nil }
        let fraction = Double(item.resumePositionTicks) / (Double(minutes) * 60 * ticksPerSecond)
        return min(max(fraction, 0), 1)
    }

    /// "1h 5m left", "23m left", or nil.
    static func remaining(for item: MediaItem) -> String? {
        guard let minutes = item.runtimeMinutes, item.resumePositionTicks > 0 else { return nil }
        let watched = Int(Double(item.resumePositionTicks) / ticksPerSecond / 60)
        let left = minutes - watched
        guard left > 0 else { return nil }
        return runtime(minutes: left) + " left"
    }

    static func runtime(minutes: Int) -> String {
        minutes >= 60 ? (minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m") : "\(minutes)m"
    }

    /// Caption under a resume still: time left, else percentage watched, so every resume card
    /// in a row keeps the same height.
    static func resumeCaption(for item: MediaItem) -> String? {
        if let left = remaining(for: item) { return left }
        guard let fraction = progress(for: item) else { return nil }
        return "\(Int((fraction * 100).rounded()))% watched"
    }

    /// Episodes caption with the series name; the bare episode title is often "TBA".
    static func cardTitle(for item: MediaItem) -> String {
        item.kind == .episode ? (item.seriesName ?? item.title) : item.title
    }

    /// "S01E02 · Pilot" for episodes, else the item's own subtitle.
    static func cardSecondLine(for item: MediaItem) -> String {
        guard item.kind == .episode else { return item.subtitle }
        var code = ""
        if let season = item.seasonNumber { code += String(format: "S%02d", season) }
        if let episode = item.episodeNumber { code += String(format: "E%02d", episode) }
        let parts = [code, item.title].filter { !$0.isEmpty }
        return parts.joined(separator: " · ")
    }

    /// Silo's second caption line: "S01E02 · Pilot" for episodes, otherwise the year (Silo shows
    /// the year alone under posters). Falls back to the provider subtitle when there is no year.
    static func siloSecondLine(for item: MediaItem) -> String? {
        if item.kind == .episode {
            let line = cardSecondLine(for: item)
            return line.isEmpty ? nil : line
        }
        if let year = item.year, year > 0 { return String(year) }
        let subtitle = item.subtitle.trimmingCharacters(in: .whitespaces)
        return subtitle.isEmpty ? nil : subtitle
    }

    /// The wide artwork a still card should ask for first: backdrop, then landscape thumb, then poster.
    static func stillArtworkURL(for item: MediaItem) -> URL? { item.backdropURL ?? item.thumbURL ?? item.imageURL }
}
