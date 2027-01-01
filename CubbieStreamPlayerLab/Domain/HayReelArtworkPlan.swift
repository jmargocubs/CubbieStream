import Foundation

// HayReel artwork selection: provider-neutral URL priority for posters, stills, and heroes.
// Providers fill MediaItem fields differently; cards never assume a single field is present.

/// Shape an artwork surface is drawn at.
enum HayReelArtworkStyle: Hashable, CustomStringConvertible {
    case poster
    case still
    case hero

    var description: String {
        switch self {
        case .poster: "poster"
        case .still: "still"
        case .hero: "hero"
        }
    }
}

/// Ordered artwork URL candidates for a card or hero.
enum HayReelArtworkPlan {
    static func candidates(for item: MediaItem, style: HayReelArtworkStyle, seriesFallback: [URL] = []) -> [URL] {
        let urls: [URL?]
        switch (style, item.kind) {
        case (.poster, .episode):
            urls = [item.imageURL, item.thumbURL, item.backdropURL] + seriesFallback.map(Optional.some)
        case (.poster, _):
            urls = [item.imageURL, item.thumbURL, item.backdropURL]
        case (_, .episode):
            urls = [item.imageURL, item.thumbURL, item.backdropURL] + seriesFallback.map(Optional.some)
        case (.still, _), (.hero, _):
            urls = [item.backdropURL, item.thumbURL, item.imageURL]
        }
        var seen = Set<URL>()
        return urls.compactMap { $0 }.filter { seen.insert($0).inserted }
    }

    /// Playback splash backdrop: landscape art first, the poster only when there is nothing wider.
    static func backdropCandidates(for item: MediaItem) -> [URL] {
        var seen = Set<URL>()
        return [item.backdropURL, item.thumbURL, item.imageURL].compactMap { $0 }.filter { seen.insert($0).inserted }
    }

    /// Wide series art offered to episode stills when the episode has none.
    static func seriesStillFallback(_ series: MediaItem?) -> [URL] {
        guard let series else { return [] }
        var seen = Set<URL>()
        return [series.backdropURL, series.thumbURL, series.imageURL]
            .compactMap { $0 }
            .filter { seen.insert($0).inserted }
    }

    static func placeholderSymbol(for kind: MediaKind) -> String {
        switch kind {
        case .movie: "film"
        case .series, .episode: "tv"
        case .live: "dot.radiowaves.left.and.right"
        }
    }
}

