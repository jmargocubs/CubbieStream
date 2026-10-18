import Foundation

@main
struct SimklTrendingTests {
    static func main() {
        // Synthetic fixture shaped like data.simkl.in/discover/trending/*/week_100.json.
        let json = """
        [
          {"title":"Alpha","poster":"20/aa","release_date":"10/14/2026","ids":{"simkl_id":11,"imdb":"tt0000011","tmdb":"213375","tvdb":426606}},
          {"title":"  ","ids":{"simkl_id":12,"imdb":"tt0000012"}},
          {"title":"No ids"},
          {"title":"Alpha duplicate","ids":{"simkl_id":11,"imdb":"tt0000011"}},
          {"title":"Broken","ids":{"simkl_id":"oops"}},
          {"title":"Bravo","ids":{"simkl_id":13,"tmdb":777}},
          {"title":"Zero id","ids":{"simkl_id":0}},
          {"title":"Charlie","poster":"","ids":{"simkl_id":14,"imdb":"tt0000014"}}
        ]
        """
        let titles = SimklTrendingParser.parse(Data(json.utf8), kind: .movie)
        precondition(titles.map(\.title) == ["Alpha", "Bravo", "Charlie"], "Order kept; invalid and duplicate entries dropped")
        precondition(titles.map(\.rank) == [1, 2, 3], "Ranks follow Simkl's order after dropping invalid entries")
        precondition(titles[0].year == 2026 && titles[0].tvdb == "426606", "Numeric IDs are read as text")
        precondition(titles[1].tmdb == "777" && titles[1].imdb == nil)
        precondition(titles[2].posterPath == nil, "An empty poster path is no poster")
        precondition(titles[0].providerQuery == ["Imdb.tt0000011", "Tmdb.213375", "Tvdb.426606"])

        // Only ten are kept, and bad data never crashes.
        let many = "[" + (1...30).map { "{\"title\":\"T\($0)\",\"ids\":{\"simkl_id\":\($0)}}" }.joined(separator: ",") + "]"
        let ten = SimklTrendingParser.parse(Data(many.utf8), kind: .tv)
        precondition(ten.count == 10 && ten.last?.rank == 10 && ten.last?.title == "T10")
        precondition(SimklTrendingParser.parse(Data("not json".utf8), kind: .tv).isEmpty)
        precondition(SimklTrendingParser.parse(Data("{}".utf8), kind: .tv).isEmpty)

        // Matching needs a shared external ID; the title is never used.
        let entry = titles[0]
        precondition(SimklMatcher.isMatch(entry, providerIDs: ["Imdb": "TT0000011"]), "Case-insensitive IMDb match")
        precondition(SimklMatcher.isMatch(entry, providerIDs: ["Tmdb": "213375"]))
        precondition(SimklMatcher.isMatch(entry, providerIDs: ["Tvdb": "426606"]))
        precondition(!SimklMatcher.isMatch(entry, providerIDs: ["Imdb": "tt9999999"]))
        precondition(!SimklMatcher.isMatch(entry, providerIDs: [:]), "No IDs, no match")
        let remake = SimklRankedTitle(kind: .movie, rank: 1, simklID: 99, title: "Alpha", year: 2026,
                                      imdb: nil, tmdb: nil, tvdb: nil, posterPath: nil)
        precondition(!SimklMatcher.isMatch(remake, providerIDs: ["Imdb": "tt0000011"]), "A same-titled entry with no IDs never matches")

        // Feeds, attribution, and the library type.
        precondition(SimklKind.movie.feedURL.absoluteString == "https://data.simkl.in/discover/trending/movies/week_100.json")
        precondition(SimklKind.tv.feedURL.absoluteString == "https://data.simkl.in/discover/trending/tv/week_100.json")
        precondition(SimklKind.movie.libraryItemType == "Movie" && SimklKind.tv.libraryItemType == "Series")
        for kind in [SimklKind.movie, .tv] {
            precondition(kind.heading.contains("Simkl") && kind.heading.contains("Most Watched"), "Attribution in the heading")
        }
        precondition(SimklImage.posterURL(path: "20/aa")?.absoluteString == "https://wsrv.nl/?url=https://simkl.in/posters/20/aa_m.webp&q=90")
        precondition(SimklImage.posterURL(path: nil) == nil && SimklImage.posterURL(path: "") == nil)

        // Ranking cache lasts about a day.
        let saved = Date(timeIntervalSince1970: 1_000_000)
        precondition(SimklRankingCachePolicy.isFresh(savedAt: saved, now: saved.addingTimeInterval(23 * 3600)))
        precondition(!SimklRankingCachePolicy.isFresh(savedAt: saved, now: saved.addingTimeInterval(25 * 3600)))
        precondition(!SimklRankingCachePolicy.isFresh(savedAt: saved, now: saved.addingTimeInterval(-60)), "A future timestamp is not fresh")

        // Round trip through the cache encoding.
        let data = try! JSONEncoder().encode(titles)
        precondition(try! JSONDecoder().decode([SimklRankedTitle].self, from: data) == titles)

        print("Simkl trending tests passed")
    }
}
