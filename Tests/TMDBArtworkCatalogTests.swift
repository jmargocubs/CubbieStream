import Foundation

@main
struct TMDBArtworkCatalogTests {
    @MainActor
    static func main() async {
        var requests: [URLRequest] = []
        let client = TMDBTrendingClient(token: "fixture-token") { request in
            requests.append(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200,
                                           httpVersion: nil, headerFields: nil)!
            if request.url?.path.contains("/season/") == true {
                return (Data("{\"episodes\":[{\"episode_number\":4,\"still_path\":\"/still.jpg\"},{\"episode_number\":5,\"still_path\":\"/still5.jpg\"},{\"episode_number\":6,\"still_path\":null}]}".utf8), response)
            }
            return (Data("{\"poster_path\":\"/poster.jpg\",\"backdrop_path\":\"/backdrop.jpg\"}".utf8), response)
        }
        let catalog = TMDBArtworkCatalog(client: client)
        let first = await catalog.paths(kind: .tv, id: 404)
        let second = await catalog.paths(kind: .tv, id: 404)
        precondition(first == second && requests.count == 1, "Metadata lookup is cached by kind and verified ID")
        precondition(requests[0].url?.path == "/3/tv/404", "The lookup must never search by title")

        let trending = TrendingTitle(kind: .tv, tmdbID: 505, title: "Known", year: nil,
                                     overview: nil, posterPath: "/known.jpg", backdropPath: "/known-wide.jpg")
        catalog.seed(trending)
        let seeded = await catalog.paths(kind: .tv, id: 505)
        precondition(seeded?.posterPath == "/known.jpg" && requests.count == 1,
                     "Trending artwork is reused by the confirmed library series")
        precondition(seeded?.backdropPath == trending.backdropPath)
        let missingArtwork = TrendingTitle(kind: .movie, tmdbID: 606, title: "Artwork Lookup",
                                            year: nil, overview: nil, posterPath: nil, backdropPath: nil)
        catalog.seed(missingArtwork)
        let lookedUp = await catalog.paths(kind: .movie, id: 606)
        precondition(lookedUp?.posterPath == "/poster.jpg" && requests.count == 2,
                     "A search result without artwork does not block the existing ID-based artwork lookup")
        precondition(requests[1].url?.path == "/3/movie/606")

        let still = await catalog.episodeStill(seriesID: 123, seasonNumber: 2, episodeNumber: 4)
        let stillCached = await catalog.episodeStill(seriesID: 123, seasonNumber: 2, episodeNumber: 4)
        precondition(still == "/still.jpg" && stillCached == still && requests.count == 3,
                     "Episode stills use and cache the verified series/season identity")
        precondition(requests[2].url?.path == "/3/tv/123/season/2", "One request covers the whole season")
        let sibling = await catalog.episodeStill(seriesID: 123, seasonNumber: 2, episodeNumber: 5)
        precondition(sibling == "/still5.jpg" && requests.count == 3,
                     "Another episode of a loaded season needs no further request")
        let noStill = await catalog.episodeStillLookup(seriesID: 123, seasonNumber: 2, episodeNumber: 6)
        precondition(noStill == .missing && requests.count == 3, "An episode without a still is settled as missing")
        print("TMDBArtworkCatalogTests passed")
    }
}
