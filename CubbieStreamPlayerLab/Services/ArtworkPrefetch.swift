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
            guard let key = ArtworkDecoding.requestKey(at: url, service: service,
                                                       targetPixelWidth: targetPixelWidth) else { continue }
            if ArtworkDecoding.cachedImage(for: key) != nil { continue }
            Task(priority: .utility) {
                guard await ArtworkPrefetchBudget.shared.acquire() else { return }
                defer { Task { await ArtworkPrefetchBudget.shared.release() } }
                _ = await ArtworkDecoding.image(for: key, service: service)
            }
        }
    }
}

#if DEBUG || ARTWORK_DIAGNOSTICS
/// Lock-protected mirror of the prefetch actor's active count so a paint log
/// can read it synchronously on the main thread.
final class PrefetchActivityProbe: @unchecked Sendable {
    static let shared = PrefetchActivityProbe()
    private let lock = NSLock()
    private var active = 0

    func set(_ value: Int) {
        lock.lock()
        active = value
        lock.unlock()
    }

    func get() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return active
    }
}
#endif

/// Caps concurrent prefetch downloads so visible cells keep gate headroom.
actor ArtworkPrefetchBudget {
    static let shared = ArtworkPrefetchBudget()
    private let limit: Int
    private var active = 0

    init(limit: Int = 2) { self.limit = max(1, limit) }

    func acquire() -> Bool {
        guard active < limit else { return false }
        active += 1
#if DEBUG || ARTWORK_DIAGNOSTICS
        PrefetchActivityProbe.shared.set(active)
#endif
        return true
    }

    func release() {
        active = max(0, active - 1)
#if DEBUG || ARTWORK_DIAGNOSTICS
        PrefetchActivityProbe.shared.set(active)
#endif
    }
}
