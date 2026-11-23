import Foundation

@main
struct RelatedTitleTests {
    static func main() {
        func title(_ kind: TrendingKind, _ id: Int, _ name: String) -> TrendingTitle {
            TrendingTitle(kind: kind, tmdbID: id, title: name, year: nil,
                          overview: nil, posterPath: nil, backdropPath: nil)
        }

        let movieRow = RelatedTitleOrder.candidates(kind: .movie, currentTMDBID: 2,
            franchise: [title(.movie, 1, "Earlier"), title(.movie, 2, "Current"), title(.movie, 3, "Sequel")],
            recommendations: [title(.movie, 3, "Duplicate"), title(.movie, 4, "Recommended")],
            similar: [title(.movie, 4, "Duplicate"), title(.movie, 5, "Similar"), title(.tv, 6, "Wrong kind")])
        precondition(movieRow.map(\.tmdbID) == [3, 4, 5],
                     "Movie detail rows prioritize franchise and recommendations, de-duplicate, and omit the current/wrong kind")
        precondition(MovieRecommendationOrder.candidates(currentTMDBID: 2,
            franchise: [title(.movie, 2, "Current"), title(.movie, 3, "Sequel")],
            recommendations: [title(.movie, 4, "Recommended")],
            similar: [title(.movie, 4, "Duplicate"), title(.movie, 5, "Similar")]).map(\.tmdbID) == [3, 4, 5],
            "Autoplay recommendations retain exact TMDB priority and de-duplicate candidates")

        let showRow = RelatedTitleOrder.candidates(kind: .tv, currentTMDBID: 20,
            recommendations: [title(.tv, 21, "Recommended Show"), title(.tv, 20, "Current Show")],
            similar: [title(.tv, 21, "Duplicate Show"), title(.tv, 22, "Similar Show"), title(.movie, 23, "Wrong kind")])
        precondition(showRow.map(\.tmdbID) == [21, 22],
                     "TV detail rows preserve exact TV IDs and omit current/duplicate/movie results")

        precondition(RelatedTitleOrder.kind(for: .movie) == .movie)
        precondition(RelatedTitleOrder.kind(for: .series) == .tv)
        precondition(RelatedTitleOrder.kind(for: .episode) == nil)

        let searchHits = [
            TrendingTitle(kind: .movie, tmdbID: 80, title: "Amélie", year: 2001, overview: nil, posterPath: nil, backdropPath: nil),
            TrendingTitle(kind: .movie, tmdbID: 81, title: "Amelie", year: 2002, overview: nil, posterPath: nil, backdropPath: nil),
            TrendingTitle(kind: .tv, tmdbID: 82, title: "Amelie", year: 2001, overview: nil, posterPath: nil, backdropPath: nil)
        ]
        precondition(VerifiedTMDBIdentity.resolve(title: "Amelie", year: 2001, kind: .movie, candidates: searchHits) == 80,
                     "Identity uses exact normalized title, matching year, and media kind")
        precondition(VerifiedTMDBIdentity.resolve(title: "Amelie", year: 2002, kind: .tv, candidates: searchHits) == nil,
                     "Wrong media type cannot establish identity")
        let duplicate = TrendingTitle(kind: .movie, tmdbID: 83, title: "Amelie", year: 2001, overview: nil, posterPath: nil, backdropPath: nil)
        precondition(VerifiedTMDBIdentity.resolve(title: "Amelie", year: 2001, kind: .movie,
                     candidates: [searchHits[0], duplicate]) == nil,
                     "Multiple exact plausible candidates are rejected")

        var partialIndex = LibraryProviderIndex()
        partialIndex.add(itemID: "seen", providerIDs: ["Tmdb": "80"])
        precondition(TrendingMatch.resolve(tmdbID: 999, in: partialIndex, complete: false) == .unconfirmed,
                     "Absence in an incomplete catalog must not mean unavailable")
        print("Related title tests passed")
    }
}
