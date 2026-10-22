import Foundation

@main
struct PlaybackStartupCacheTests {
    static func main() async {
        cacheTests()
        await loaderTests()
        print("Playback startup cache tests passed")
    }

    static func cacheTests() {
        let start = Date(timeIntervalSince1970: 1_000)
        var cache = PlaybackStartupCache<String>(lifetime: 45, capacity: 2)
        cache.store("source-a", scope: "account-a", itemID: "movie", now: start)
        precondition(cache.take(scope: "account-b", itemID: "movie", now: start.addingTimeInterval(1)) == nil,
                     "A cached source never crosses account/session scope")
        precondition(cache.take(scope: "account-a", itemID: "movie", now: start.addingTimeInterval(44)) == "source-a")
        precondition(cache.take(scope: "account-a", itemID: "movie", now: start.addingTimeInterval(44)) == nil,
                     "A cached source is handed out once")
        cache.store("source-a", scope: "account-a", itemID: "movie", now: start)
        precondition(cache.take(scope: "account-a", itemID: "movie", now: start.addingTimeInterval(45)) == nil,
                     "PlaybackInfo expires at the configured TTL")
        precondition(cache.count == 0, "An expired entry is removed when read")
        cache.store("one", scope: "s", itemID: "1", now: start)
        cache.store("two", scope: "s", itemID: "2", now: start)
        cache.store("three", scope: "s", itemID: "3", now: start)
        precondition(cache.count == 2 && cache.take(scope: "s", itemID: "1", now: start) == nil,
                     "The warm cache has a strict capacity")
    }

    @MainActor static func loaderTests() async {
        var fetches = 0
        func fetcher(_ value: String, delay: Duration = .zero) -> @MainActor () async throws -> String {
            return {
                fetches += 1
                if delay > .zero { try await Task.sleep(for: delay) }
                return value
            }
        }

        // A prewarm nobody joined is cached and consumed by exactly one playback.
        let loader = PlaybackStartupLoader<String>()
        await loader.prewarm(scope: "a", itemID: "m", isCurrent: { true }, fetch: fetcher("warm"))
        precondition(fetches == 1 && loader.cachedCount == 1)
        let first = try! await loader.load(scope: "a", itemID: "m", fetch: fetcher("fresh"))
        precondition(first.value == "warm" && first.origin == .cache && fetches == 1)
        let second = try! await loader.load(scope: "a", itemID: "m", fetch: fetcher("fresh"))
        precondition(second.value == "fresh" && second.origin == .fetched && fetches == 2,
                     "A second playback gets a new server session, not the consumed one")
        precondition(loader.cachedCount == 0, "A playback's own request is never cached")

        // Scope isolation: a prewarm for one session is invisible to another.
        fetches = 0
        await loader.prewarm(scope: "a", itemID: "m", isCurrent: { true }, fetch: fetcher("scope-a"))
        let other = try! await loader.load(scope: "b", itemID: "m", fetch: fetcher("scope-b"))
        precondition(other.value == "scope-b" && other.origin == .fetched && fetches == 2)

        // A prewarm that finishes after the session changed is dropped.
        let stale = PlaybackStartupLoader<String>()
        await stale.prewarm(scope: "a", itemID: "m", isCurrent: { false }, fetch: fetcher("stale"))
        precondition(stale.cachedCount == 0, "An answer from a previous session is not stored")

        // Duplicate requests: a playback joins an in-flight prewarm, which then is not cached.
        fetches = 0
        let joined = PlaybackStartupLoader<String>()
        let warm = Task { @MainActor in
            await joined.prewarm(scope: "a", itemID: "m", isCurrent: { true },
                                 fetch: fetcher("shared", delay: .milliseconds(80)))
        }
        await Task.yield()
        precondition(joined.inFlightCount == 1)
        let join = try! await joined.load(scope: "a", itemID: "m", fetch: fetcher("unused"))
        await warm.value
        precondition(join.value == "shared" && join.origin == .joined && fetches == 1,
                     "Playback and prewarm share one PlaybackInfo request")
        precondition(joined.cachedCount == 0, "A claimed prewarm is not cached for a later playback")

        // Concurrent playback requests for one item coalesce too, and a repeated prewarm is a no-op.
        fetches = 0
        let coalesced = PlaybackStartupLoader<String>()
        let one = Task { @MainActor in try await coalesced.load(scope: "a", itemID: "m", fetch: fetcher("x", delay: .milliseconds(50))).value }
        let two = Task { @MainActor in try await coalesced.load(scope: "a", itemID: "m", fetch: fetcher("y", delay: .milliseconds(50))).value }
        let r1 = try! await one.value
        let r2 = try! await two.value
        precondition(fetches == 1 && r1 == r2, "Concurrent loads share one request")
        fetches = 0
        await coalesced.prewarm(scope: "a", itemID: "p", isCurrent: { true }, fetch: fetcher("p"))
        await coalesced.prewarm(scope: "a", itemID: "p", isCurrent: { true }, fetch: fetcher("p2"))
        precondition(fetches == 1 && coalesced.cachedCount == 1, "A warm entry is not fetched again")

        // A failed prewarm leaves nothing behind, and reset clears everything.
        struct Failure: Error {}
        let failing = PlaybackStartupLoader<String>()
        await failing.prewarm(scope: "a", itemID: "m", isCurrent: { true }, fetch: { throw Failure() })
        precondition(failing.cachedCount == 0 && failing.inFlightCount == 0)
        coalesced.reset()
        precondition(coalesced.cachedCount == 0 && coalesced.inFlightCount == 0)
    }
}
