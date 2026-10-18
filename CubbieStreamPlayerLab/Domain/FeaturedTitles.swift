import CoreGraphics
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

    /// The carousel's primary button. Titles that cannot be played directly
    /// (a series with no resolvable episode, or a live channel) collapse to a
    /// single Details action so the card never shows two identical buttons.
    static func primaryAction(for item: MediaItem, hasNextUp: Bool) -> FeaturedPrimaryAction {
        switch item.kind {
        case .movie, .episode:
            return .play(title: isResumable(item) ? "Resume" : "Play")
        case .series:
            guard hasNextUp else { return .details }
            return .play(title: isResumable(item) ? "Resume" : "Play Episode")
        case .live:
            return .details
        }
    }

    /// Label for the primary action, accounting for series that need an episode.
    static func actionTitle(for item: MediaItem, hasNextUp: Bool) -> String {
        switch primaryAction(for: item, hasNextUp: hasNextUp) {
        case .play(let title): return title
        case .details: return "Details"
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

/// Primary carousel affordance: either a play/resume button with its label, or a
/// single Details action for titles that cannot be played directly.
enum FeaturedPrimaryAction: Equatable {
    case play(title: String)
    case details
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

/// Pure tile-shape artwork rules: widescreen surfaces prefer real wide art and
/// fall back to wide art that has not been downsampled, while portrait cards
/// always use the poster-first fallback chain. The caller decides which wide
/// URLs exist (`backdropURL`, `thumbURL`); there is no image-type guessing and
/// a video frame is never used as artwork.
enum ArtworkPriority {
    /// URL chain for a widescreen (~16:9) surface: backdrop, then thumb,
    /// then the primary image. An episode's Primary is its own wide still, and
    /// a poster is cropped by `scaledToFill`, so either beats a dark card.
    /// Empty only when the item has no image of any kind.
    static func wideURLs(_ item: MediaItem) -> [URL] {
        var seen = Set<URL>()
        return [item.backdropURL, item.thumbURL, item.imageURL].compactMap { $0 }
            .filter { seen.insert($0).inserted }
    }

    /// The one source allowed to fill a full-screen widescreen surface such as
    /// the playback loader: a backdrop, a thumb, or an episode's own still.
    /// A movie or series poster is never used, so it cannot be stretched.
    static func fullscreenBackdropURL(_ item: MediaItem) -> URL? {
        item.backdropURL ?? item.thumbURL ?? (item.kind == .episode ? item.imageURL : nil)
    }

    /// URL chain for a portrait (poster) surface: primary poster first, then
    /// available wide art, then the poster-sized parent image.
    static func portraitURLs(_ item: MediaItem) -> [URL] {
        [item.imageURL, item.thumbURL, item.backdropURL].compactMap { $0 }
    }

    /// Non-nil only when at least one URL exists for the tile shape.
    static func preferred(wide: Bool, for item: MediaItem) -> URL? {
        (wide ? wideURLs(item) : portraitURLs(item)).first
    }

    /// Decode width shared by every portrait poster surface (grids, hero fallback).
    static let posterPixelWidth: CGFloat = 480

    /// Decode width for one source URL. A poster used as the fallback on a wide
    /// card is cropped to a strip, so it reuses the portrait poster key instead
    /// of decoding a second, larger bitmap. An episode's Primary is a genuine
    /// wide still and keeps the wide width.
    static func sourcePixelWidth(for url: URL, in item: MediaItem, wide: Bool, target: CGFloat) -> CGFloat {
        guard wide, item.kind != .episode, url == item.imageURL,
              url != item.backdropURL, url != item.thumbURL else { return target }
        return min(target, posterPixelWidth)
    }

    /// The pixel width to request for the given point size at screen scale.
    /// Bounds decode memory and avoids wasting server bandwidth on wallpaper.
    static func pixelWidth(for pointWidth: CGFloat, screenScale: CGFloat) -> CGFloat {
        (pointWidth * max(1, screenScale)).rounded()
    }
}
