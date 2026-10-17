import Foundation

/// Deterministic selection, routing, and lifecycle rules for the Home featured
/// carousel. Kept free of SwiftUI and networking so the behaviour can be tested
/// directly with `swiftc`.
enum FeaturedTitleSelector {
    static let maxCount = 8

    /// Round-robin merge across ordered sources so the carousel mixes recently
    /// added titles with favorites and other discovery lists. Titles are
    /// deduplicated by id and capped at `max`. Live entries are never featured.
    static func select(sources: [[MediaItem]], max: Int = maxCount) -> [MediaItem] {
        guard max > 0 else { return [] }
        var seen = Set<String>()
        var result: [MediaItem] = []
        let longest = sources.map(\.count).max() ?? 0
        var index = 0
        while index < longest && result.count < max {
            for source in sources where index < source.count {
                let item = source[index]
                guard item.kind != .live else { continue }
                guard seen.insert(item.id).inserted else { continue }
                result.append(item)
                if result.count == max { break }
            }
            index += 1
        }
        return result
    }

    static func isResumable(_ item: MediaItem) -> Bool {
        item.resumePositionTicks > 0
    }

    /// Label for the primary action, accounting for series that need an episode.
    static func actionTitle(for item: MediaItem, hasNextUp: Bool) -> String {
        switch item.kind {
        case .movie, .episode:
            return isResumable(item) ? "Resume" : "Play"
        case .series:
            guard hasNextUp else { return "Details" }
            return isResumable(item) ? "Resume" : "Play Episode"
        case .live:
            return "Details"
        }
    }

    /// Concise metadata line with graceful fallbacks for missing fields.
    static func metadataLine(for item: MediaItem) -> String {
        var parts: [String] = []
        switch item.kind {
        case .movie: parts.append("Movie")
        case .series: parts.append("Series")
        case .episode: parts.append("Episode")
        case .live: parts.append("Live")
        }
        if let year = item.year { parts.append(String(year)) }
        if item.kind == .movie, let minutes = item.runtimeMinutes, minutes > 0 {
            parts.append("\(minutes) min")
        }
        if let genre = item.genres.first { parts.append(genre) }
        return parts.joined(separator: " · ")
    }
}

enum FeaturedPlaybackPlan: Equatable {
    case play(itemID: String)
    case openDetails
}

enum FeaturedPlaybackRouter {
    /// Decides what a Play/Resume tap should do. Movies and episodes play
    /// directly; a series plays its resolved next-up episode when available and
    /// otherwise opens the detail screen where the episode is chosen.
    static func plan(for item: MediaItem, nextUpID: String?) -> FeaturedPlaybackPlan {
        switch item.kind {
        case .movie, .episode:
            return .play(itemID: item.id)
        case .series:
            guard let nextUpID else { return .openDetails }
            return .play(itemID: nextUpID)
        case .live:
            return .openDetails
        }
    }
}

enum FeaturedAutoAdvance {
    /// Auto-advance runs only with more than one title, when Reduce Motion is
    /// off, and while the carousel is visible, untouched, and the app is active.
    static func isEnabled(itemCount: Int, reduceMotion: Bool, isVisible: Bool,
                          isInteracting: Bool, isAppActive: Bool) -> Bool {
        itemCount > 1 && !reduceMotion && isVisible && !isInteracting && isAppActive
    }

    static func nextIndex(current: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return (current + 1) % count
    }
}
