import Foundation

// Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors.
// Donor: jmargocubs/Kyro @ ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca
//   iosApp/iosApp/Screens/Home/Feed/HomeFeedKit.swift          (HomeStillCard.art: backdrop, else poster)
//   iosApp/iosApp/Screens/Detail/Phone/PhoneDetailHero.swift   (resolvedArtworkURL: backdrop ?? poster)
//   iosApp/iosApp/Components/Images/DefaultArtwork.swift       (placeholder mark per media type)
// Modified for Kyro X (2026-11-23): rules re-expressed over the provider-neutral `MediaItem` (no Silo
// models). Adds the Kyro X fallback chain for episode stills (own still → thumb → backdrop → parent
// series art). Foundation-only so it runs in the host test harness.

/// The shape a piece of artwork is drawn at.
enum SiloArtworkStyle: Hashable, CustomStringConvertible {
    /// 2:3 poster.
    case poster
    /// 16:9 card still (Continue Watching, Next Up, episode rails).
    case still
    /// Full-width detail hero.
    case hero

    var description: String {
        switch self { case .poster: "poster"; case .still: "still"; case .hero: "hero" }
    }
}

/// Which artwork URLs a card tries, in order. Every provider fills `MediaItem` differently
/// (Jellyfin/Silo: Primary/Backdrop/Thumb; IPTV VOD: one poster), so cards never assume a field.
enum SiloArtworkPlan {
    static func candidates(for item: MediaItem, style: SiloArtworkStyle, seriesFallback: [URL] = []) -> [URL] {
        var urls: [URL?]
        switch (style, item.kind) {
        case (.poster, .episode):
            // An episode in a poster rail shows its series' poster-like art when it has one.
            urls = [item.imageURL, item.thumbURL, item.backdropURL] + seriesFallback.map(Optional.some)
        case (.poster, _):
            urls = [item.imageURL, item.thumbURL, item.backdropURL]
        case (_, .episode):
            // Episode stills: the episode's own Primary (a 16:9 screenshot on MediaBrowser servers),
            // then any landscape art it carries, then the parent series' wide art.
            urls = [item.imageURL, item.thumbURL, item.backdropURL] + seriesFallback.map(Optional.some)
        case (.still, _), (.hero, _):
            // Landscape first; a portrait poster is the last resort and is cropped, never stretched.
            urls = [item.backdropURL, item.thumbURL, item.imageURL]
        }
        var seen = Set<URL>()
        return urls.compactMap { $0 }.filter { seen.insert($0).inserted }
    }

    /// Wide artwork of a series, offered to its episodes as their fallback still.
    static func seriesStillFallback(_ series: MediaItem?) -> [URL] {
        guard let series else { return [] }
        var seen = Set<URL>()
        return [series.backdropURL, series.thumbURL, series.imageURL].compactMap { $0 }
            .filter { seen.insert($0).inserted }
    }

    /// SF Symbol shown once every candidate failed.
    static func placeholderSymbol(for kind: MediaKind) -> String {
        switch kind {
        case .movie: "film"
        case .series, .episode: "tv"
        case .live: "dot.radiowaves.left.and.right"
        }
    }
}
