import Foundation

@main
struct HomeMetadataIndexTests {
    @MainActor static func main() async throws {
        let items = [item("Café Noir (2020)", "local"), item("Other", "exact", tmdb: "12"),
            item("Duplicate", "a"), item("Duplicate", "b"), item("Known IMDb", "imdb", imdb: "tt42"),
            item("Unknown Year", "no-year", year: nil), item("Not Playable", "not-playable", playable: false),
            item("Café Noir", "show", kind: .series)]
        let catalog = try HomeMetadataIndex(items)
        let matched = catalog.matches([candidate("Cafe Noir", 10), candidate("New Title", 12),
            candidate("Duplicate", 13), candidate("Known IMDb", 14), candidate("Unknown Year", 15),
            candidate("Not Playable", 16), candidate("Cafe Noir", 10, kind: .tv), candidate("Cafe Noir", 17, year: 2021)])
        precondition(catalog.eligibleCount == 1 && catalog.uniqueIDCount == 1)
        precondition(matched.map { $0.availability[0].providerItemID } == ["local", "exact", "show"])
        precondition(matched.map(\.externalIDs.tmdb) == ["10", "12", "10"] && items[0].externalIDs.tmdb == nil)
        precondition(catalog.matches([candidate("Cafe Noir", 10)], corroborating: [candidate("Cafe Noir", 20)]).isEmpty)
        let manyMovies = (1...40).map { item("Movie \($0)", "m\($0)", tmdb: String($0)) }
        let verification = HomeMetadataIndex.streamingVerificationOrder(manyMovies + manyMovies + [matched[2]])
        precondition(verification.count == 32 && verification[1].kind == .series)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("home-feed-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.appendingPathExtension("services"))
        }
        let client = TMDBTrendingClient(token: "fixture") { request in
            let requestURL = request.url!
            let query = URLComponents(url: requestURL, resolvingAgainstBaseURL: false)!.queryItems!
            let body: String
            if requestURL.path.hasSuffix("/watch/providers") {
                body = #"{"results":{"US":{"flatrate":[{"provider_id":8,"logo_path":"/n.jpg"}]}}}"#
            } else {
                precondition(query.contains(.init(name: "watch_region", value: "US")))
                precondition(query.contains(.init(name: "with_watch_monetization_types", value: "flatrate")))
                let page = Int(query.first { $0.name == "page" }!.value!)!
                precondition((1...3).contains(page))
                body = #"{"results":[{"id":\#(page),"title":"Movie","release_date":"2020-01-01"}]}"#
            }
            return (Data(body.utf8), HTTPURLResponse(url: requestURL, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let first = HomeAvailabilityCache(feedURL: url)
        let feed = try await first.candidates(client: client, kind: .movie, region: "US")
        let available = try await first.services(client: client, kind: .movie, id: 1, region: "US")
        first.persistServiceResults()
        precondition(feed.map(\.tmdbID) == [1, 2, 3] && available.map(\.id) == [8])
        let offline = TMDBTrendingClient(token: "fixture") { _ in throw URLError(.notConnectedToInternet) }
        let restored = HomeAvailabilityCache(feedURL: url)
        let warmFeed = try await restored.candidates(client: offline, kind: .movie, region: "US")
        let warmAvailability = try await restored.services(client: offline, kind: .movie, id: 1, region: "US")
        precondition(warmFeed == feed && warmAvailability == available)
        do {
            _ = try await restored.services(client: offline, kind: .movie, id: 1, region: "CA")
            preconditionFailure("US availability must not cross into Canada")
        } catch {}
        let canada = try await restored.services(client: client, kind: .movie, id: 1, region: "CA")
        precondition(canada.isEmpty, "earlier failure must not prevent retry; the result has no Canadian subscription")
        print("Home metadata matching, verification bounds and persistent regional cache passed")
    }

    static func item(_ title: String, _ id: String, kind: UnifiedMediaKind = .movie, year: Int? = 2020,
                     tmdb: String? = nil, imdb: String? = nil, playable: Bool = true) -> UnifiedLibraryItem {
        .init(id: id, title: title, year: year, kind: kind, externalIDs: .init(tmdb: tmdb, imdb: imdb), episode: nil,
              availability: [.init(providerID: .init("fixture"), providerItemID: id, isPlayable: playable,
                                   progress: nil, quality: nil, compatibility: nil, dataCost: nil)])
    }

    static func candidate(_ title: String, _ id: Int, kind: TrendingKind = .movie, year: Int = 2020) -> TrendingTitle {
        .init(kind: kind, tmdbID: id, title: title, year: year, overview: nil, posterPath: nil, backdropPath: nil)
    }
}
