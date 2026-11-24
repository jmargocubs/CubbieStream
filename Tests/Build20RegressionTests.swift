import Foundation

private actor Reads {
    var count = 0
    func fetch() async throws -> Int {
        count += 1
        try await Task.sleep(for: .milliseconds(20))
        return count
    }
}

@main
struct Build20RegressionTests {
    @MainActor static func main() async throws {
        let start = ContinuousClock.now
        var timing = HomeTiming(startup: start)
        let first = timing.record(.usable, visit: start, now: start.advanced(by: .milliseconds(164)))
        let visit = start.advanced(by: .seconds(80))
        let later = timing.record(.usable, visit: visit, now: visit.advanced(by: .milliseconds(12)))
        precondition(first.label == "first-usable-home" && first.milliseconds == 164)
        precondition(later.label == "home-visit-usable" && later.milliseconds == 12)

        let cache = ScopedReadCache<String, Int>(limit: 2)
        let reads = Reads()
        async let a = cache.read("profile-a", ttl: .seconds(30)) { try await reads.fetch() }
        async let b = cache.read("profile-a", ttl: .seconds(30)) { try await reads.fetch() }
        let values = try await [a, b]
        precondition(values == [1, 1])
        let warm = try await cache.read("profile-a", ttl: .seconds(30)) { try await reads.fetch() }
        let other = try await cache.read("profile-b", ttl: .seconds(30)) { try await reads.fetch() }
        precondition(warm == 1 && other == 2)
        do {
            _ = try await cache.read("failure", ttl: .seconds(30)) { throw URLError(.timedOut) }
            preconditionFailure("Failure must propagate")
        } catch {}
        let retry = try await cache.read("failure", ttl: .seconds(30)) { 3 }
        precondition(retry == 3)

        var paging = HomeServicePaging(region: "US", service: 8)
        let movie = paging.next[0]
        paging.accept(.init(ids: [1], totalPages: 3), for: movie)
        precondition(paging.next.contains { $0.kind == .movie && $0.page == 2 })
        while let next = paging.next.first { paging.accept(.init(ids: [], totalPages: 3), for: next) }
        precondition(paging.next.isEmpty)
        var large = HomeServicePaging(region: "US", service: 8)
        large.accept(.init(ids: [], totalPages: 700), for: large.next[0])
        precondition(large.limited && large.next.contains { $0.years != nil })
        precondition(HomeStreamingService.providerFilter(1899) == "1899|384")
        let titles = (1...100).map { id in
            UnifiedLibraryItem(id: "local-\(id)", title: "Movie \(id)", year: 2020, kind: .movie,
                externalIDs: .init(tmdb: String(id)), episode: nil,
                availability: [.init(providerID: .init("fixture"), providerItemID: String(id), isPlayable: true,
                    progress: nil, quality: nil, compatibility: nil, dataCost: nil)])
        }
        let index = try HomeMetadataIndex(titles)
        precondition(index.serviceMatches(Array(1...100), kind: .movie).count == 100)
        precondition(index.serviceMatches([1], kind: .tv).isEmpty)
        let client = TMDBTrendingClient(token: "fixture") { request in
            let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            precondition(components.path == "/3/discover/movie")
            precondition(components.queryItems!.contains(.init(name: "watch_region", value: "US")))
            precondition(components.queryItems!.contains(.init(name: "page", value: "1")))
            return (Data(#"{"results":[{"id":99}],"total_pages":7}"#.utf8),
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let page = try await client.serviceLibraryPage(movie)
        precondition(page.ids == [99] && page.totalPages == 7)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("build20-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let feedURL = directory.appendingPathComponent("feeds.json")
        let persistent = HomeAvailabilityCache(feedURL: feedURL)
        _ = try await persistent.browsePage(client: client, query: movie)
        let offline = TMDBTrendingClient(token: "fixture") { _ in throw URLError(.notConnectedToInternet) }
        let restored = HomeAvailabilityCache(feedURL: feedURL)
        let cachedPage = try await restored.browsePage(client: offline, query: movie)
        precondition(cachedPage.ids == [99])
        do {
            _ = try await restored.browsePage(client: offline,
                query: .init(region: "CA", service: 8, kind: .movie, years: nil, page: 1))
            preconditionFailure("Persistent service pages must be region scoped")
        } catch {}
        print("Build 20 paging, indexed intersections, scoped coalescing and timing passed")
    }
}
