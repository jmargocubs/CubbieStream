import Foundation

@main
struct ArtworkPaintTests {
    static func main() {
        precondition(ArtworkPaint.branch(cacheHit: true, stateHit: false, requestsEmpty: false, failed: false) == .image)
        precondition(ArtworkPaint.branch(cacheHit: false, stateHit: true, requestsEmpty: false, failed: false) == .image,
                     "Matching view state keeps the image when the cache misses")
        precondition(ArtworkPaint.branch(cacheHit: false, stateHit: false, requestsEmpty: false, failed: false) == .placeholder,
                     "A recreated cell with a decoded-cache miss paints the placeholder")
        precondition(ArtworkPaint.branch(cacheHit: false, stateHit: false, requestsEmpty: true, failed: false) == .fallback)
        precondition(ArtworkPaint.branch(cacheHit: false, stateHit: false, requestsEmpty: false, failed: true) == .fallback)
        precondition(ArtworkPaint.branch(cacheHit: true, stateHit: false, requestsEmpty: true, failed: true) == .image)

        precondition(ArtworkReveal.fades(isNewDownload: true, reduceMotion: false),
                     "A newly downloaded image fades in")
        precondition(!ArtworkReveal.fades(isNewDownload: false, reduceMotion: false),
                     "A decoded-cache hit paints without animation")
        precondition(!ArtworkReveal.fades(isNewDownload: true, reduceMotion: true),
                     "Reduce Motion turns the fade off")
        precondition((0.2...0.3).contains(ArtworkReveal.duration))

        let key = ArtworkRetentionKey(scopeToken: "SCOPE", asset: "POSTER", width: 720)
        var trace = ArtworkRetentionTrace()
        precondition(trace.missReason(for: key) == "never-stored")

        trace.willStore(token: "bitmap", key: key, kind: "backdrop", cost: 1_200_000)
        precondition(trace.residentCount == 1)
        let eviction = trace.didEvict(token: "bitmap")
        precondition(eviction?.asset == "POSTER" && eviction?.width == 720 && eviction?.cost == 1_200_000)
        precondition(trace.residentCount == 0)
        precondition(trace.missReason(for: key) == "evicted cost=1200000",
                     "Scrolling back after NSCache eviction is an evicted miss, not a new asset")

        var resident = ArtworkRetentionTrace()
        resident.willStore(token: "kept", key: key, kind: "backdrop", cost: 10)
        precondition(resident.missReason(for: key) == "resident cost=10")
        precondition(resident.residentCount == 1, "A late miss log must not drop a bitmap that is still stored")
        precondition(resident.missReason(for: key) == "resident cost=10")

        var cleared = ArtworkRetentionTrace()
        cleared.willStore(token: "gone", key: key, kind: "thumb", cost: 10)
        cleared.beginClear()
        precondition(cleared.didEvict(token: "gone") == nil, "Scope clears must not be reported as ordinary evictions")
        cleared.endClear()
        precondition(cleared.missReason(for: key) == "cleared cost=10")
        precondition(cleared.residentCount == 0)

        var pressured = ArtworkRetentionTrace()
        pressured.willStore(token: "warm", key: key, kind: "backdrop", cost: 10)
        pressured.markAllMemoryWarning()
        precondition(pressured.residentCount == 0)
        precondition(pressured.missReason(for: key) == "memory-warning cost=10")

        var history = ArtworkKeyHistory()
        precondition(history.note(id: "show|card-wide", signature: "AAAA:backdrop:w720") == nil)
        precondition(history.note(id: "show|card-wide", signature: "AAAA:backdrop:w720") == nil)
        precondition(history.note(id: "show|card-wide", signature: "BBBB:thumb:w720") == "AAAA:backdrop:w720")

        print("Artwork paint tests passed")
    }
}
