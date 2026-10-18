import CoreGraphics
import Foundation
import ImageIO
import UIKit

/// Size-bounded derivatives for artwork surfaces. Download sharing belongs to
/// LibraryService; this layer also shares the off-main decode among callers.
@MainActor
enum ArtworkDecoding {
    nonisolated static let decodedCostLimit = 48 * 1024 * 1024
    /// NSCache discards every object when iOS backgrounds the app, even under
    /// its cost limit. This store evicts only for the cost limit and for an
    /// explicit memory warning.
    private static let cache = DecodedArtworkCache(limit: decodedCostLimit)
    private static var memoryWarningObserver: NSObjectProtocol?

    private static func installMemoryWarningHandler() {
        guard memoryWarningObserver == nil else { return }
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
    private static var inFlight: [ArtworkRequestKey: DecodeWork] = [:]
    /// Keep shared decode work briefly after the last visible cell recycles so
    /// a neighboring card can join instead of restarting the same download.
    private static let recycleGraceNanoseconds: UInt64 = 350_000_000

    static func requestKey(at url: URL?, service: LibraryService?, targetPixelWidth: CGFloat) -> ArtworkRequestKey? {
        guard let url, let service, targetPixelWidth >= 32 else { return nil }
        let width = Int(min(1600, max(120, targetPixelWidth)).rounded(.up))
        return ArtworkRequestKey(scope: service.artworkScope, url: url, pixelWidth: width)
    }

    /// Synchronous lookup lets a newly recreated SwiftUI cell render a decoded
    /// image on its first frame, without a placeholder while an async task starts.
    static func cachedImage(for key: ArtworkRequestKey?) -> UIImage? {
        installMemoryWarningHandler()
        guard let key else { return nil }
        return cache.image(for: key)
    }

#if DEBUG || ARTWORK_DIAGNOSTICS
    /// Whether a bitmap is stored. Unlike `cachedImage`, this does not update
    /// recency, so a diagnostic read cannot keep an off-screen image alive.
    static func hasDecodedImage(for key: ArtworkRequestKey) -> Bool {
        cache.contains(key)
    }

    static func isDecoding(_ key: ArtworkRequestKey) -> Bool {
        inFlight[key] != nil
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
#if DEBUG || ARTWORK_DIAGNOSTICS
        ArtworkCacheMonitor.noteMemoryWarning()
#endif
        cache.removeAll()
    }

    static func image(at url: URL?, service: LibraryService?, targetPixelWidth: CGFloat) async -> UIImage? {
        guard let service,
              let key = requestKey(at: url, service: service, targetPixelWidth: targetPixelWidth) else { return nil }
        return await image(for: key, service: service)
    }

    static func image(for key: ArtworkRequestKey, service: LibraryService,
                      lane: ArtworkFetchLane = ArtworkFetchLane(visible: true)) async -> UIImage? {
        installMemoryWarningHandler()
        guard service.artworkScope == key.scope else { return nil }
        if let cached = cache.image(for: key) {
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.record("decoded-hit asset=\(ArtworkDiagnostics.asset(key.url)) width=\(key.pixelWidth)")
#endif
            return cached
        }
        let waiterID = UUID()
        let work: DecodeWork
        if var existing = inFlight[key] {
#if DEBUG || ARTWORK_DIAGNOSTICS
            ArtworkDiagnostics.record("decode-joined asset=\(ArtworkDiagnostics.asset(key.url)) width=\(key.pixelWidth)")
#endif
            if lane.isVisible { existing.lane.promoteToVisible() }
            existing.waiters.insert(waiterID)
            existing.cancelGeneration = nil
            inFlight[key] = existing
            work = existing
        } else {
            let sharedLane = lane
            // The shared task remains alive while at least one cell needs it.
            // User-initiated priority keeps a download that a visible cell joins
            // from being scheduled behind unrelated utility work. The download
            // gate, not this priority, caps how many run at once.
            let task = Task(priority: .userInitiated) { @MainActor in
                guard let data = await service.artworkData(at: key.url, lane: sharedLane), !Task.isCancelled else {
                    return nil as UIImage?
                }
#if DEBUG || ARTWORK_DIAGNOSTICS
                let decodeStartedAt = ProcessInfo.processInfo.systemUptime
#endif
                let decoded = await Task.detached(priority: .userInitiated) {
                    decode(data: data, targetPixelWidth: key.pixelWidth)
                }.value
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkDiagnostics.record("decode asset=\(ArtworkDiagnostics.asset(key.url)) width=\(key.pixelWidth) bytes=\(data.count) ms=\(ArtworkDiagnostics.milliseconds(since: decodeStartedAt)) success=\(decoded != nil)")
#endif
                guard let decoded, !Task.isCancelled,
                      service.artworkScope == key.scope else { return nil }
                let cost = decoded.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
                let storedCost = max(1, cost)
                let evicted = cache.store(decoded, for: key, cost: storedCost)
#if DEBUG || ARTWORK_DIAGNOSTICS
                if cache.image(for: key) != nil {
                    ArtworkCacheMonitor.willStore(image: decoded, key: key, cost: storedCost)
                }
                for removed in evicted {
                    ArtworkCacheMonitor.didEvict(image: removed)
                }
#endif
                return cache.image(for: key)
            }
            work = DecodeWork(id: UUID(), task: task, lane: sharedLane, waiters: [waiterID], cancelGeneration: nil)
            inFlight[key] = work
        }
        return await withTaskCancellationHandler {
            let image = await work.task.value
            releaseWaiter(for: key, workID: work.id, waiterID: waiterID)
            return Task.isCancelled ? nil : image
        } onCancel: {
            Task { @MainActor in releaseWaiter(for: key, workID: work.id, waiterID: waiterID) }
        }
    }

    private static func releaseWaiter(for key: ArtworkRequestKey, workID: UUID, waiterID: UUID) {
        guard var work = inFlight[key], work.id == workID,
              work.waiters.remove(waiterID) != nil else { return }
        if work.waiters.isEmpty {
            let generation = UUID()
            work.cancelGeneration = generation
            inFlight[key] = work
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: recycleGraceNanoseconds)
                guard var pending = inFlight[key], pending.id == workID,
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

    nonisolated private static func decode(data: Data, targetPixelWidth: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        let width = (properties?[kCGImagePropertyPixelWidth as String] as? NSNumber)?.doubleValue ?? 1
        let height = (properties?[kCGImagePropertyPixelHeight as String] as? NSNumber)?.doubleValue ?? 1
        // ImageIO caps the longest dimension. Preserve the requested width
        // for portrait posters instead of decoding them too small.
        let longEdge = Int(ceil(Double(targetPixelWidth) * max(1, height / max(1, width))))
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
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

    init(limit: Int) {
        budget = ArtworkMemoryBudget(limit: limit)
    }

    func contains(_ key: ArtworkRequestKey) -> Bool { images[key] != nil }

    func image(for key: ArtworkRequestKey) -> UIImage? {
        guard let image = images[key] else { return nil }
        budget.touch(key)
        return image
    }

    func store(_ image: UIImage, for key: ArtworkRequestKey, cost: Int) -> [UIImage] {
        let removedKeys = budget.store(key: key, cost: cost)
        var removed: [UIImage] = []
        for eviction in removedKeys {
            if let existing = images.removeValue(forKey: eviction.key) {
                removed.append(existing)
            }
        }
        if budget.contains(key) {
            images[key] = image
        } else {
            images[key] = nil
        }
        return removed
    }

    func removeAll() {
        images.removeAll()
        _ = budget.removeAll()
    }
}
