import Foundation
import CoreGraphics

/// Bounded neighbor prefetch through the same verified TMDB catalog and image cache
/// used by visible artwork views.
enum ArtworkPrefetch {
    @MainActor
    static func prefetch(items: [MediaItem], around index: Int, service: LibraryService,
                         wide: Bool, targetPixelWidth: CGFloat,
                         ahead: Int = ArtworkPrefetchPlanning.defaultAhead,
                         behind: Int = ArtworkPrefetchPlanning.defaultBehind) {
        let indices = ArtworkPrefetchPlanning.neighborIndices(count: items.count, around: index,
                                                               ahead: ahead, behind: behind)
        for neighbor in indices {
            warmArtwork(for: items[neighbor], service: service,
                       wide: wide, targetPixelWidth: targetPixelWidth)
        }
    }

    /// Warms a full-detail hero after a verified library selection.
    @MainActor
    static func warmHero(for item: MediaItem, service: LibraryService) {
        warmArtwork(for: item, service: service, wide: true, targetPixelWidth: 1_860)
    }

    @MainActor
    private static func warmArtwork(for item: MediaItem, service: LibraryService,
                                    wide: Bool, targetPixelWidth: CGFloat) {
        guard item.kind == .episode || item.kind == .movie || item.kind == .series else { return }
        Task(priority: .utility) {
            guard await ArtworkPrefetchBudget.shared.acquire() else { return }
            defer { Task { await ArtworkPrefetchBudget.shared.release() } }
            if item.tmdbID == nil, item.kind != .episode,
               let url = HayReelArtworkPlan.candidates(for: item, style: wide ? .still : .poster).first,
               let key = ArtworkDecoding.requestKey(at: url, service: service, targetPixelWidth: targetPixelWidth) {
                _ = await ArtworkDecoding.image(for: key, service: service, lane: ArtworkFetchLane(visible: false))
                return
            }
            let plan: ArtworkPrefetchPlanning.ImagePlan
            let path: String?
            if item.kind == .episode {
                guard let parentID = item.seriesID,
                      let season = item.seasonNumber, season >= 0,
                      let episode = item.episodeNumber, episode > 0,
                      let seriesTMDBID = await service.seriesTMDBID(for: parentID),
                      let still = await TMDBArtworkCatalog.shared.episodeStill(
                        seriesID: seriesTMDBID, seasonNumber: season, episodeNumber: episode,
                        priority: .prefetch) else { return }
                plan = ArtworkPrefetchPlanning.episodeStillPlan(targetPixelWidth: targetPixelWidth)
                path = still
            } else {
                guard let id = item.tmdbID else { return }
                let kind: TrendingKind = item.kind == .movie ? .movie : .tv
                guard let paths = await TMDBArtworkCatalog.shared.paths(kind: kind, id: id,
                                                                         priority: .prefetch) else { return }
                plan = ArtworkPrefetchPlanning.imagePlan(wide: wide, targetPixelWidth: targetPixelWidth,
                                                          hasBackdrop: paths.backdropPath != nil)
                path = wide ? paths.backdropPath ?? paths.posterPath : paths.posterPath
            }
            guard let url = TMDBImage.url(path: path, size: plan.size),
                  TMDBImageLoader.shared.cached(url, maxPixel: CGFloat(plan.pixelWidth)) == nil else { return }
            _ = await TMDBImageLoader.shared.image(for: url, maxPixel: CGFloat(plan.pixelWidth), prefetch: true)
        }
    }
}
