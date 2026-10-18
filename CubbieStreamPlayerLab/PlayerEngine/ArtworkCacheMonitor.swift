#if DEBUG || ARTWORK_DIAGNOSTICS
import Foundation
import UIKit

/// Diagnostics-only observer for the decoded-image cache. Release builds omit
/// this file's body, so they do not log, associate objects, or observe memory.
enum ArtworkCacheMonitor {
    private static let lock = NSLock()
    private static var trace = ArtworkRetentionTrace()
    private static var history = ArtworkKeyHistory()
    private static var tokenAssociation: UInt8 = 0
    private static var installed = false

    static func installIfNeeded() {
        lock.lock()
        let needsInstall = !installed
        if needsInstall { installed = true }
        lock.unlock()
        guard needsInstall else { return }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            ArtworkDiagnostics.recordFlash("memory-warning \(summary())")
        }
    }

    static func summary() -> String {
        lock.lock()
        defer { lock.unlock() }
        return summaryUnlocked()
    }

    static func willStore(image: UIImage, key: ArtworkRequestKey, cost: Int) {
        installIfNeeded()
        let token = UUID().uuidString
        objc_setAssociatedObject(image, &tokenAssociation, token as NSString, .OBJC_ASSOCIATION_RETAIN)
        let retention = retentionKey(key)
        let kind = ArtworkDiagnostics.kind(key.url)
        lock.lock()
        trace.willStore(token: token, key: retention, kind: kind, cost: cost)
        let line = "cache-store asset=\(retention.asset) kind=\(kind) width=\(key.pixelWidth) cost=\(cost) \(summaryUnlocked())"
        lock.unlock()
        ArtworkDiagnostics.recordFlash(line)
    }

    static func didEvict(image: UIImage) {
        guard let token = objc_getAssociatedObject(image, &tokenAssociation) as? String else { return }
        lock.lock()
        let eviction = trace.didEvict(token: token)
        let line = eviction.map {
            "cache-evict asset=\($0.asset) kind=\($0.kind) width=\($0.width) cost=\($0.cost) \(summaryUnlocked())"
        }
        lock.unlock()
        if let line { ArtworkDiagnostics.recordFlash(line) }
    }

    static func beginClear() {
        lock.lock()
        trace.beginClear()
        lock.unlock()
    }

    static func endClear() {
        lock.lock()
        trace.endClear()
        let line = "cache-cleared \(summaryUnlocked())"
        lock.unlock()
        ArtworkDiagnostics.recordFlash(line)
    }

    static func noteMemoryWarning() {
        lock.lock()
        let count = trace.residentCount
        trace.markAllMemoryWarning()
        let line = "cache-purge cause=memory-warning count=\(count) \(summaryUnlocked())"
        lock.unlock()
        ArtworkDiagnostics.recordFlash(line)
    }

    static func logPaint(event: String, surface: String, mediaID: String, requestedWidth: Int,
                         requests: [ArtworkRequestKey], branch: ArtworkPaint.Branch,
                         stateHit: Bool, cacheHit: Bool, liveCacheHit: Bool = false,
                         raw: String = "none", decoding: Bool = false) {
        installIfNeeded()
        let signature = requests.map {
            "\(ArtworkDiagnostics.asset($0.url)):\(ArtworkDiagnostics.kind($0.url)):w\($0.pixelWidth)"
        }.joined(separator: ",")
        let shown = signature.isEmpty ? "none" : signature
        let scope = requests.first.map { ArtworkDiagnostics.token($0.scope) } ?? "none"
        let width = requests.first?.pixelWidth ?? 0
        lock.lock()
        let reason = reasonUnlocked(branch: branch, cacheHit: cacheHit, liveCacheHit: liveCacheHit, requests: requests)
        let previous = history.note(id: "\(ArtworkDiagnostics.media(mediaID))|\(surface)", signature: shown)
        let stats = summaryUnlocked()
        lock.unlock()
        var line = "\(event) surface=\(surface) media=\(ArtworkDiagnostics.media(mediaID)) branch=\(branch.rawValue) state=\(stateHit) cache=\(cacheHit) raw=\(raw) decoding=\(decoding) requested=\(requestedWidth) width=\(width) scope=\(scope) keys=\(shown) reason=\(reason) \(stats) prefetch=\(PrefetchActivityProbe.shared.get())"
        if let previous { line += " previousKeys=\(previous)" }
        ArtworkDiagnostics.recordFlash(line)
    }

    private static func reasonUnlocked(branch: ArtworkPaint.Branch, cacheHit: Bool,
                                      liveCacheHit: Bool, requests: [ArtworkRequestKey]) -> String {
        if branch == .image { return cacheHit ? "cache" : "state" }
        // `onAppear` can log the branch captured before the bitmap was stored.
        // The decoded cache is checked again here so that late log is not a miss.
        if liveCacheHit { return "live-cache" }
        if requests.isEmpty { return "no-url" }
        if branch == .fallback { return "failed" }
        return requests.enumerated().map { index, key in
            let reason = trace.missReason(for: retentionKey(key))
            return index == 0 ? reason : "alt:\(reason)"
        }.joined(separator: "+")
    }

    private static func retentionKey(_ key: ArtworkRequestKey) -> ArtworkRetentionKey {
        ArtworkRetentionKey(scopeToken: ArtworkDiagnostics.token(key.scope),
                            asset: ArtworkDiagnostics.asset(key.url),
                            width: key.pixelWidth)
    }

    private static func summaryUnlocked() -> String {
        "resident=\(trace.residentCount) cost=\(trace.residentCost) evictions=\(trace.evictionCount) silent=\(trace.silentDropCount) clears=\(trace.clearCount) limit=\(ArtworkDecoding.decodedCostLimit)"
    }
}
#endif
