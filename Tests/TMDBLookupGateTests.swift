import Foundation

@main
struct TMDBLookupGateTests {
    @MainActor
    static func main() async {
        await visibleWorkJumpsQueuedPrefetch()
        await prefetchNeverHoldsEverySlot()
        await promotionMovesSharedLookupForward()
        await seasonStillsShareOneRequest()
        await failedStillLookupIsRetryable()
        print("TMDBLookupGateTests passed")
    }

    /// Lets queued continuations run.
    @MainActor private static func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    @MainActor
    static func visibleWorkJumpsQueuedPrefetch() async {
        let gate = TMDBLookupGate(limit: 1, prefetchLimit: 0)
        precondition(gate.prefetchLimit == 0)
        let gate2 = TMDBLookupGate(limit: 2, prefetchLimit: 1)
        let held = await gate2.acquire(.visible, key: "held")
        let heldPrefetch = await gate2.acquire(.prefetch, key: "p0")
        precondition(held == .visible && heldPrefetch == .prefetch && gate2.active == 2)

        var order: [String] = []
        let prefetch = Task { @MainActor in
            let lane = await gate2.acquire(.prefetch, key: "p1"); order.append("p1"); gate2.release(lane)
        }
        await settle()
        let visible = Task { @MainActor in
            let lane = await gate2.acquire(.visible, key: "v1"); order.append("v1"); gate2.release(lane)
        }
        await settle()
        precondition(gate2.queuedPrefetch == 1 && gate2.queuedVisible == 1)
        gate2.release(heldPrefetch)
        await settle()
        precondition(order.first == "v1", "A visible lookup queued later is served before queued prefetch")
        gate2.release(held)
        await prefetch.value
        await visible.value
        precondition(order == ["v1", "p1"] && gate2.active == 0, "Every slot is returned")
        _ = gate
    }

    @MainActor
    static func prefetchNeverHoldsEverySlot() async {
        let gate = TMDBLookupGate(limit: 3, prefetchLimit: 5)
        precondition(gate.prefetchLimit == 2, "Prefetch is capped below the total so visible work always has a slot")
        let a = await gate.acquire(.prefetch, key: "a")
        let b = await gate.acquire(.prefetch, key: "b")
        var thirdStarted = false
        let third = Task { @MainActor in
            let lane = await gate.acquire(.prefetch, key: "c"); thirdStarted = true; gate.release(lane)
        }
        await settle()
        precondition(!thirdStarted && gate.queuedPrefetch == 1, "A third prefetch waits")
        let visible = await gate.acquire(.visible, key: "v")
        precondition(visible == .visible && gate.active == 3, "A visible lookup still gets the reserved slot at once")
        gate.release(visible)
        gate.release(a)
        await third.value
        precondition(thirdStarted)
        gate.release(b)
        precondition(gate.active == 0 && gate.activePrefetch == 0)
    }

    @MainActor
    static func promotionMovesSharedLookupForward() async {
        // Prefetch's cap is reached, so further prefetch waits even though slots are free.
        let gate = TMDBLookupGate(limit: 3, prefetchLimit: 1)
        let heldPrefetch = await gate.acquire(.prefetch, key: "warm")
        var order: [String] = []
        let other = Task { @MainActor in
            let lane = await gate.acquire(.prefetch, key: "other"); order.append("other"); gate.release(lane)
        }
        await settle()
        let shared = Task { @MainActor in
            let lane = await gate.acquire(.prefetch, key: "season:1:1"); order.append("shared")
            precondition(lane == .visible, "A promoted lookup runs in the visible lane")
            gate.release(lane)
        }
        await settle()
        precondition(order.isEmpty && gate.queuedPrefetch == 2)
        // A visible card now waits on the queued season lookup.
        gate.promote(key: "season:1:1")
        await shared.value
        precondition(order == ["shared"] && gate.queuedPrefetch == 1,
                     "Promotion starts the shared lookup at once instead of behind other prefetch")
        gate.release(heldPrefetch)
        await other.value
        precondition(order == ["shared", "other"] && gate.active == 0)
    }

    private static func response(_ request: URLRequest, _ status: Int, _ body: String) -> (Data, URLResponse) {
        (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    @MainActor
    static func seasonStillsShareOneRequest() async {
        var requests: [URLRequest] = []
        let episodes = (1...10).map { #"{"episode_number":\#($0),"still_path":"/s\#($0).jpg"}"# }.joined(separator: ",")
        let client = TMDBTrendingClient(token: "fixture-token") { request in
            requests.append(request)
            await Task.yield()
            if request.url?.path == "/3/tv/77/season/3" { return response(request, 404, "{}") }
            return response(request, 200, #"{"episodes":[\#(episodes)]}"#)
        }
        let catalog = TMDBArtworkCatalog(client: client)
        // Ten episode cards appearing together: one request for the whole season.
        let stills = await withTaskGroup(of: (Int, String?).self) { group in
            for number in 1...10 {
                group.addTask { @MainActor in
                    (number, await catalog.episodeStill(seriesID: 77, seasonNumber: 1, episodeNumber: number))
                }
            }
            var found: [Int: String?] = [:]
            for await (number, path) in group { found[number] = path }
            return found
        }
        precondition(requests.count == 1, "A season of episode cards makes one TMDB request, not one per episode")
        precondition(stills.count == 10 && (1...10).allSatisfy { stills[$0] == "/s\($0).jpg" },
                     "Each card gets its own episode's still")
        let prefetched = await catalog.episodeStill(seriesID: 77, seasonNumber: 1, episodeNumber: 4, priority: .prefetch)
        precondition(prefetched == "/s4.jpg" && requests.count == 1, "Prefetch reuses the cached season")
        let unknown = await catalog.episodeStillLookup(seriesID: 77, seasonNumber: 3, episodeNumber: 1)
        precondition(unknown == .missing, "A season TMDB doesn't have is settled as missing, not retried forever")
        precondition(catalog.gate.active == 0)
    }

    @MainActor
    static func failedStillLookupIsRetryable() async {
        var calls = 0
        let client = TMDBTrendingClient(token: "fixture-token") { request in
            calls += 1
            if calls == 1 { throw URLError(.timedOut) }
            return response(request, 200, #"{"episodes":[{"episode_number":2,"still_path":"/two.jpg"}]}"#)
        }
        let catalog = TMDBArtworkCatalog(client: client)
        let first = await catalog.episodeStillLookup(seriesID: 88, seasonNumber: 1, episodeNumber: 2)
        precondition(first == .failed, "A dropped request is reported as a failure, not as missing artwork")
        let second = await catalog.episodeStillLookup(seriesID: 88, seasonNumber: 1, episodeNumber: 2)
        precondition(second == .found("/two.jpg") && calls == 2, "Failures are not cached, so a retry can succeed")
    }
}
