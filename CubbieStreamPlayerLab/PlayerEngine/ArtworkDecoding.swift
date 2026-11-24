import CoreGraphics
import Foundation
import ImageIO
import UIKit
import os

/// Size-bounded derivatives for artwork surfaces. Download sharing belongs to
/// LibraryService; this layer also shares the off-main decode among callers.
@MainActor
enum ArtworkDecoding {
    nonisolated static let decodedCostLimit = 64 * 1024 * 1024
    private static var currentCostLimit = decodedCostLimit
    /// NSCache discards every object when iOS backgrounds the app, even under
    /// its cost limit. This store evicts only for the cost limit and for an
    /// explicit memory warning.
    private static let cache = DecodedArtworkCache(limit: decodedCostLimit)
    private static let decodeGate = ArtworkDownloadGate(limit: 3)
    private static var memoryWarningObserver: NSObjectProtocol?
    private static var backgroundObserver: NSObjectProtocol?
    private static var playbackActive = false
    private static var pressured = false
    private static var hits = 0, compatibleHits = 0, misses = 0, decodes = 0, evictions = 0

    private static func recordAggregate() {
        let requests = hits + compatibleHits + misses
        guard requests > 0, requests % 40 == 0 else { return }
        ArtworkDiagnostics.record(.artwork, "decoded-totals hits=\(hits) compatible=\(compatibleHits) misses=\(misses) decodes=\(decodes) evictions=\(evictions) budgetMiB=\(currentCostLimit / (1024 * 1024))")
    }

    static func setPlaybackActive(_ active: Bool) {
        playbackActive = active
        updateBudget()
    }

    private static func updateBudget() {
        let available = os_proc_available_memory()
        let mib = 1024 * 1024
        let budget = !pressured && !playbackActive && UIApplication.shared.applicationState == .active
            ? (available >= 1024 * mib && ProcessInfo.processInfo.physicalMemory >= 6 * 1024 * 1024 * 1024 ? 192 :
                available >= 768 * mib && ProcessInfo.processInfo.physicalMemory >= 4 * 1024 * 1024 * 1024 ? 128 : 64) : 64
        let limit = budget * mib
        guard limit != currentCostLimit else { return }
        currentCostLimit = limit
        cache.resize(limit: limit)
        ArtworkDiagnostics.record(.artwork, "decoded-budget mib=\(budget) availableMiB=\(available / mib) playback=\(playbackActive) pressure=\(pressured)")
    }

    static func retainVisible(_ key: ArtworkRequestKey) { cache.retainVisible(key) }
    static func releaseVisible(_ key: ArtworkRequestKey) { cache.releaseVisible(key) }

    private static func installMemoryWarningHandler() {
        guard memoryWarningObserver == nil else { return }
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main) { _ in Task { @MainActor in updateBudget() } }
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in purgeForMemoryWarning() }
        }
    }
    private struct DecodeWork {
        let id: UUID
        let task: Task<UIImage?, Never>
        let lane: ArtworkFetchLane
        var waiters: Set<UUID>
        var cancelGeneration: UUID?
    }
    private struct DecodeKey: Hashable {
        let artwork: ArtworkRequestKey
        let cacheOnly: Bool
    }
    private static var inFlight: [DecodeKey: DecodeWork] = [:]
    /// Keep shared decode work briefly after the last visible cell recycles so
    /// a neighboring card can join instead of restarting the same download.
    private static let recycleGraceNanoseconds: UInt64 = 350_000_000

    static func requestKey(at url: URL?, service: LibraryService?, targetPixelWidth: CGFloat) -> ArtworkRequestKey? {
        guard let url, let service, service.isAuthenticated, targetPixelWidth >= 32 else { return nil }
        return service.artworkKey(at: url, pixelWidth: pixelWidth(targetPixelWidth))
    }

    static func pixelWidth(_ width: CGFloat) -> Int {
        guard width.isFinite else { return 480 }
        return [128, 192, 256, 384, 512, 768, 1024, 1280, 1600].first { CGFloat($0) >= width } ?? 1600
    }

    // Separate from the authenticated transport: no cookies, server auth headers,
    // or Foundation URLCache. The source store is the only persistent cache.
    private static let publicSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    static func publicImage(for key: ArtworkRequestKey, lane: ArtworkFetchLane = ArtworkFetchLane(visible: true),
                            longestEdge: Bool = false, using session: URLSession? = nil) async -> UIImage? {
        guard ["http", "https"].contains(key.url.scheme?.lowercased() ?? "") else { return nil }
        return await image(for: key, lane: lane, longestEdge: longestEdge) { url in
            var request = URLRequest(url: url)
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            guard let (bytes, response) = try? await (session ?? publicSession).data(for: request),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            // Xtream CDNs do not always supply an image MIME type. ImageIO
            // validates these sources; keep TMDB's existing stricter check.
            if key.scope == "tmdb", http.mimeType?.hasPrefix("image/") != true { return nil }
            return bytes
        }
    }

    /// Synchronous lookup lets a newly recreated SwiftUI cell render a decoded
    /// image on its first frame, without a placeholder while an async task starts.
    static func cachedImage(for key: ArtworkRequestKey?) -> UIImage? {
        installMemoryWarningHandler()
        guard let key else { return nil }
        return cache.image(for: key)
    }

    // Build 111 PosterImageCache.cachedVariant: immediately paint the smallest
    // sufficient decode (or the best smaller one while the new decode runs).
    static func cachedVariant(for key: ArtworkRequestKey) -> (image: UIImage, sufficient: Bool, key: ArtworkRequestKey)? {
        installMemoryWarningHandler()
        return cache.variant(for: key)
    }

    // Build 111's third-octave decode ladder, expressed in width for this
    // pipeline (our ImageIO thumbnail decoder accounts for source aspect).
    private static let cardWidths = (0...12).map { Int((128 * pow(2.0, Double($0) / 3)).rounded()) }
    static func cardPixelWidth(_ width: CGFloat) -> Int {
        pixelWidth(width)
    }

#if DEBUG || ARTWORK_DIAGNOSTICS
    /// Whether a bitmap is stored. Unlike `cachedImage`, this does not update
    /// recency, so a diagnostic read cannot keep an off-screen image alive.
    static func hasDecodedImage(for key: ArtworkRequestKey) -> Bool {
        cache.contains(key)
    }

    static func isDecoding(_ key: ArtworkRequestKey) -> Bool {
        inFlight[DecodeKey(artwork: key, cacheOnly: false)] != nil || inFlight[DecodeKey(artwork: key, cacheOnly: true)] != nil
    }
#endif

    /// Release decoded artwork immediately when the authenticated library scope changes.
    static func clearCache() {
#if DEBUG || ARTWORK_DIAGNOSTICS
        ArtworkCacheMonitor.beginClear()
#endif
        cache.removeAll()
#if DEBUG || ARTWORK_DIAGNOSTICS
        ArtworkCacheMonitor.endClear()
#endif
        for work in inFlight.values { work.task.cancel() }
        inFlight.removeAll()
    }

    /// Drops decoded bitmaps after iOS reports memory pressure. In-flight
    /// downloads are left running so a visible card can store its result again.
    static func purgeForMemoryWarning() {
        installMemoryWarningHandler()
        pressured = true
        updateBudget()
#if DEBUG || ARTWORK_DIAGNOSTICS
        ArtworkCacheMonitor.noteMemoryWarning()
#endif
        cache.removeAll()
        ArtworkSourceStore.shared.purgeMemory()
    }

    static func image(at url: URL?, service: LibraryService?, targetPixelWidth: CGFloat) async -> UIImage? {
        guard let service,
              let key = requestKey(at: url, service: service, targetPixelWidth: targetPixelWidth) else { return nil }
        return await image(for: key, service: service)
    }

    static func image(for key: ArtworkRequestKey, service: LibraryService,
                      lane: ArtworkFetchLane = ArtworkFetchLane(visible: true)) async -> UIImage? {
        let session = service.artworkScope
        guard service.isAuthenticated, service.artworkAccountScope == key.scope else { return nil }
        let result = await image(for: key, lane: lane) { url in
            await service.fetchArtwork(at: url, scope: key.scope)
        }
        return service.artworkScope == session ? result : nil
    }

    static func image(for key: ArtworkRequestKey, lane: ArtworkFetchLane = ArtworkFetchLane(visible: true),
                      longestEdge: Bool = false,
                      fetch: @escaping @MainActor (URL) async -> Data?) async -> UIImage? {
        installMemoryWarningHandler()
        guard !Task.isCancelled else { return nil }
        updateBudget()
        if let cached = cache.image(for: key) {
            hits += 1; recordAggregate()
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.record("decoded-hit asset=\(ArtworkDiagnostics.asset(key.url)) width=\(key.pixelWidth)")
#endif
            return cached
        }
        if let variant = cache.variant(for: key), variant.1 {
            compatibleHits += 1; recordAggregate()
            ArtworkDiagnostics.record(.artwork, "decoded-compatible-hit width=\(key.pixelWidth)")
            return variant.0
        }
        misses += 1; recordAggregate()
        let waiterID = UUID()
        let decodeKey = DecodeKey(artwork: key, cacheOnly: ArtworkRequestKey.cachedSiloAsset(key.url) != nil)
        let work: DecodeWork
        if var existing = inFlight[decodeKey] {
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.record("decode-joined asset=\(ArtworkDiagnostics.asset(key.url)) width=\(key.pixelWidth)")
#endif
            if lane.isVisible { existing.lane.promoteToVisible() }
            existing.waiters.insert(waiterID)
            existing.cancelGeneration = nil
            inFlight[decodeKey] = existing
            work = existing
        } else {
            let sharedLane = lane
            let id = UUID()
            // The shared task remains alive while at least one cell needs it.
            // User-initiated priority keeps a download that a visible cell joins
            // from being scheduled behind unrelated utility work. The download
            // gate, not this priority, caps how many run at once.
            let task = Task(priority: lane.isVisible ? .userInitiated : .utility) { @MainActor in
                defer {
                    if inFlight[decodeKey]?.id == id { inFlight[decodeKey] = nil }
                }
                guard let data = await ArtworkSourceStore.shared.data(for: key, lane: sharedLane, fetch: fetch),
                      await decodeGate.acquire(lane: sharedLane) else {
                    return nil as UIImage?
                }
#if DEBUG || ARTWORK_DIAGNOSTICS
                let decodeStartedAt = ProcessInfo.processInfo.systemUptime
#endif
                let decoded = await Task.detached(priority: sharedLane.isVisible ? .userInitiated : .utility) {
                    decode(data: data, targetPixelWidth: key.pixelWidth, longestEdge: longestEdge)
                }.value
                decodes += 1
                await decodeGate.release()
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("decode asset=\(ArtworkDiagnostics.asset(key.url)) width=\(key.pixelWidth) bytes=\(data.count) ms=\(ArtworkDiagnostics.milliseconds(since: decodeStartedAt)) success=\(decoded != nil)")
#endif
                guard !Task.isCancelled else { return nil }
                guard let decoded else {
                    await ArtworkSourceStore.shared.discard(data, for: key)
                    return nil
                }
                if let existing = cache.image(for: key) { return existing }
                let cost = decoded.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
                let storedCost = max(1, cost)
                let evicted = cache.store(decoded, for: key, cost: storedCost)
                evictions += evicted.count
#if DEBUG || ARTWORK_DIAGNOSTICS
                if cache.image(for: key) != nil {
                    ArtworkCacheMonitor.willStore(image: decoded, key: key, cost: storedCost)
                }
                for removed in evicted {
                    ArtworkCacheMonitor.didEvict(image: removed)
                }
#endif
                return decoded
            }
            work = DecodeWork(id: id, task: task, lane: sharedLane, waiters: [waiterID], cancelGeneration: nil)
            inFlight[decodeKey] = work
        }
        return await withTaskCancellationHandler {
            let image = await work.task.value
            releaseWaiter(for: decodeKey, workID: work.id, waiterID: waiterID)
            return Task.isCancelled ? nil : image
        } onCancel: {
            Task { @MainActor in releaseWaiter(for: decodeKey, workID: work.id, waiterID: waiterID) }
        }
    }

    private static func releaseWaiter(for key: DecodeKey, workID: UUID, waiterID: UUID) {
        guard var work = inFlight[key], work.id == workID,
              work.waiters.remove(waiterID) != nil else { return }
        if work.waiters.isEmpty {
            let generation = UUID()
            work.cancelGeneration = generation
            inFlight[key] = work
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: recycleGraceNanoseconds)
                guard let pending = inFlight[key], pending.id == workID,
                      pending.cancelGeneration == generation,
                      pending.waiters.isEmpty else { return }
                inFlight[key] = nil
                pending.task.cancel()
            }
        } else {
            work.cancelGeneration = nil
            inFlight[key] = work
        }
    }

    nonisolated static func decode(data: Data, targetPixelWidth: Int, longestEdge: Bool = false) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [
            kCGImageSourceShouldCache: false
        ] as CFDictionary) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        let width = (properties?[kCGImagePropertyPixelWidth as String] as? NSNumber)?.doubleValue ?? 1
        let height = (properties?[kCGImagePropertyPixelHeight as String] as? NSNumber)?.doubleValue ?? 1
        // ImageIO caps the longest dimension. Preserve the requested width
        // for portrait posters instead of decoding them too small.
        let orientation = (properties?[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
        let ratio = (5...8).contains(orientation) ? width / max(1, height) : height / max(1, width)
        guard ratio.isFinite, ratio > 0 else { return nil }
        let longEdge = Int(ceil(min(2048, Double(max(1, targetPixelWidth)) * (longestEdge ? 1 : max(1, ratio)))))
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longEdge,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// Decoded bitmaps for one process. Backgrounding does not remove them.
@MainActor
private final class DecodedArtworkCache {
    private var budget: ArtworkMemoryBudget<ArtworkRequestKey>
    private var images: [ArtworkRequestKey: UIImage] = [:]
    private var sizes: [String: Set<ArtworkRequestKey>] = [:]
    private var visible: [String: Int] = [:]

    func retainVisible(_ key: ArtworkRequestKey) { visible[key.sourceID, default: 0] += 1 }
    func releaseVisible(_ key: ArtworkRequestKey) {
        let count = max(0, (visible[key.sourceID] ?? 0) - 1)
        visible[key.sourceID] = count == 0 ? nil : count
    }
    func resize(limit: Int) {
        budget.protectedKeys = Set(images.keys.filter { visible[$0.sourceID] != nil })
        for eviction in budget.resize(limit: limit) {
            sizes[eviction.key.sourceID]?.remove(eviction.key)
            if let image = images.removeValue(forKey: eviction.key) {
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkCacheMonitor.didEvict(image: image)
#endif
            }
        }
    }

    init(limit: Int) {
        budget = ArtworkMemoryBudget(limit: limit, countLimit: 256)
    }

    func contains(_ key: ArtworkRequestKey) -> Bool { images[key] != nil }

    func variant(for key: ArtworkRequestKey) -> (UIImage, Bool, ArtworkRequestKey)? {
        guard let variants = sizes[key.sourceID],
              let best = variants.filter({ $0.pixelWidth >= key.pixelWidth }).min(by: { $0.pixelWidth < $1.pixelWidth })
                    ?? variants.max(by: { $0.pixelWidth < $1.pixelWidth }),
              let image = image(for: best) else { return nil }
        return (image, best.pixelWidth >= key.pixelWidth, best)
    }

    func image(for key: ArtworkRequestKey) -> UIImage? {
        guard let image = images[key] else { return nil }
        budget.touch(key)
        return image
    }

    func store(_ image: UIImage, for key: ArtworkRequestKey, cost: Int) -> [UIImage] {
        budget.protectedKeys = Set(images.keys.filter { visible[$0.sourceID] != nil })
        // A sufficient replacement supersedes smaller derivatives of this exact scoped asset.
        var removed: [UIImage] = []
        for old in sizes[key.sourceID] ?? [] where old != key && old.pixelWidth <= key.pixelWidth {
            budget.remove(old)
            sizes[key.sourceID]?.remove(old)
            if let previous = images.removeValue(forKey: old) { removed.append(previous) }
        }
        let removedKeys = budget.store(key: key, cost: cost)
        for eviction in removedKeys {
            let sourceID = eviction.key.sourceID
            sizes[sourceID]?.remove(eviction.key)
            if sizes[sourceID]?.isEmpty == true { sizes[sourceID] = nil }
            if let existing = images.removeValue(forKey: eviction.key) {
                removed.append(existing)
            }
        }
        if budget.contains(key) {
            images[key] = image
            sizes[key.sourceID, default: []].insert(key)
        } else {
            images[key] = nil
        }
        return removed
    }

    func removeAll() {
        images.removeAll()
        sizes.removeAll()
        _ = budget.removeAll()
    }
}
