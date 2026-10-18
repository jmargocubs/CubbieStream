import CoreGraphics
import Foundation
import ImageIO
import UIKit

/// Size-bounded derivatives for artwork surfaces. Download sharing belongs to
/// LibraryService; this layer also shares the off-main decode among callers.
@MainActor
enum ArtworkDecoding {
    private final class CacheKey: NSObject {
        let value: ArtworkRequestKey
        init(_ value: ArtworkRequestKey) { self.value = value }
        override var hash: Int { value.hashValue }
        override func isEqual(_ object: Any?) -> Bool {
            (object as? CacheKey)?.value == value
        }
    }

    nonisolated static let decodedCostLimit = 48 * 1024 * 1024
    private static let cache: NSCache<CacheKey, UIImage> = {
        let cache = NSCache<CacheKey, UIImage>()
        cache.totalCostLimit = decodedCostLimit
#if DEBUG || ARTWORK_DIAGNOSTICS
        cache.delegate = evictionWitness
        ArtworkCacheMonitor.installIfNeeded()
#endif
        return cache
    }()
#if DEBUG || ARTWORK_DIAGNOSTICS
    private static let evictionWitness = EvictionWitness()
    private final class EvictionWitness: NSObject, NSCacheDelegate {
        nonisolated func cache(_ cache: NSCache<AnyObject, AnyObject>, willEvictObject obj: Any) {
            guard let image = obj as? UIImage else { return }
            ArtworkCacheMonitor.didEvict(image: image)
        }
    }
#endif
    private struct DecodeWork {
        let id: UUID
        let task: Task<UIImage?, Never>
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
        guard let key else { return nil }
        return cache.object(forKey: CacheKey(key))
    }

    /// Release decoded artwork immediately when the authenticated library scope changes.
    static func clearCache() {
#if DEBUG || ARTWORK_DIAGNOSTICS
        ArtworkCacheMonitor.beginClear()
#endif
        cache.removeAllObjects()
#if DEBUG || ARTWORK_DIAGNOSTICS
        ArtworkCacheMonitor.endClear()
#endif
        for work in inFlight.values { work.task.cancel() }
        inFlight.removeAll()
    }

    static func image(at url: URL?, service: LibraryService?, targetPixelWidth: CGFloat) async -> UIImage? {
        guard let service,
              let key = requestKey(at: url, service: service, targetPixelWidth: targetPixelWidth) else { return nil }
        return await image(for: key, service: service)
    }

    static func image(for key: ArtworkRequestKey, service: LibraryService) async -> UIImage? {
        guard service.artworkScope == key.scope else { return nil }
        if let cached = cache.object(forKey: CacheKey(key)) {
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
            existing.waiters.insert(waiterID)
            existing.cancelGeneration = nil
            inFlight[key] = existing
            work = existing
        } else {
            // The shared task remains alive while at least one cell needs it.
            let task = Task { @MainActor in
                guard let data = await service.artworkData(at: key.url), !Task.isCancelled else {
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
#if DEBUG || ARTWORK_DIAGNOSTICS
                ArtworkCacheMonitor.willStore(image: decoded, key: key, cost: storedCost)
#endif
                cache.setObject(decoded, forKey: CacheKey(key), cost: storedCost)
                return decoded
            }
            work = DecodeWork(id: UUID(), task: task, waiters: [waiterID], cancelGeneration: nil)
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
