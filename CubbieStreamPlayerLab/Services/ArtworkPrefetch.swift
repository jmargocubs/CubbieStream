import Foundation

/// Bounded neighbor prefetch for Lazy stacks. Visible cells still load through
/// ArtworkView; this only warms nearby URLs so recreation can hit decoded cache.
enum ArtworkPrefetch {
    @MainActor
    static func prefetch(items: [MediaItem], around index: Int, service: LibraryService,
                         wide: Bool, targetPixelWidth: CGFloat,
                         ahead: Int = ArtworkPrefetchPlanning.defaultAhead,
                         behind: Int = ArtworkPrefetchPlanning.defaultBehind) {
        let indices = ArtworkPrefetchPlanning.neighborIndices(
            count: items.count, around: index, ahead: ahead, behind: behind)
        guard !indices.isEmpty else { return }
        for neighborIndex in indices {
            let item = items[neighborIndex]
            let sources = wide ? ArtworkPriority.wideURLs(item) : ArtworkPriority.portraitURLs(item)
            let url = sources.first ?? item.imageURL
            let width = url.map {
                ArtworkPriority.sourcePixelWidth(for: $0, in: item, wide: wide, target: targetPixelWidth)
            } ?? targetPixelWidth
            guard let key = ArtworkDecoding.requestKey(at: url, service: service,
                                                       targetPixelWidth: width) else { continue }
            if ArtworkDecoding.cachedImage(for: key) != nil { continue }
            Task(priority: .utility) {
                guard await ArtworkPrefetchBudget.shared.acquire() else { return }
                defer { Task { await ArtworkPrefetchBudget.shared.release() } }
                _ = await ArtworkDecoding.image(for: key, service: service,
                                               lane: ArtworkFetchLane(visible: false))
            }
        }
    }

    /// Starts the details hero's backdrop download as soon as a poster is opened, so the
    /// blurred poster placeholder is replaced sooner. One bounded, low-priority request,
    /// skipped when the backdrop is already decoded.
    @MainActor
    static func warmHero(for item: MediaItem, service: LibraryService) {
        guard let key = ArtworkDecoding.requestKey(at: item.backdropURL, service: service,
                                                   targetPixelWidth: 1200),
              ArtworkDecoding.cachedImage(for: key) == nil else { return }
        Task(priority: .utility) {
            guard await ArtworkPrefetchBudget.shared.acquire() else { return }
            defer { Task { await ArtworkPrefetchBudget.shared.release() } }
            _ = await ArtworkDecoding.image(for: key, service: service,
                                           lane: ArtworkFetchLane(visible: false))
        }
    }
}
