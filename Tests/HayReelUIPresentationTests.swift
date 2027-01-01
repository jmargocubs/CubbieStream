import Foundation

// host-test-extra: CubbieStreamPlayerLab/App/HayReelSeriesPresentation.swift
// host-test-extra: CubbieStreamPlayerLab/App/HayReelHomeCardPresentation.swift
// HayReel presentation rules: artwork fallback, facts/labels, episode selection, tabs, shelves, chips.
@main
struct HayReelUIPresentationTests {
    static let u = { (s: String) in URL(string: "https://example.test/\(s)")! }

    static func item(_ id: String, kind: MediaKind = .movie, title: String = "Title", poster: String? = nil,
                     backdrop: String? = nil, thumb: String? = nil, year: Int? = nil, minutes: Int? = nil,
                     rating: Double? = nil, genres: [String] = [], ticks: Int64 = 0, played: Bool = false,
                     series: String? = nil, season: Int? = nil, episode: Int? = nil,
                     subtitle: String = "") -> MediaItem {
        MediaItem(id: id, title: title, subtitle: subtitle, kind: kind, imageURL: poster.map(u),
                  backdropURL: backdrop.map(u), thumbURL: thumb.map(u), accent: "000000", year: year,
                  genres: genres, runtimeMinutes: minutes, rating: rating, isPlayed: played,
                  resumePositionTicks: ticks, seriesName: series, seasonNumber: season, episodeNumber: episode)
    }

    static func main() {
        artworkPlan()
        detailPresentation()
        episodeSelection()
        browsePresentation()
        cardCaptions()
        print("HayReelUIPresentationTests passed")
    }

    static func artworkPlan() {
        let movie = item("m", poster: "p", backdrop: "b", thumb: "t")
        precondition(HayReelArtworkPlan.candidates(for: movie, style: .poster) == [u("p"), u("t"), u("b")])
        precondition(HayReelArtworkPlan.candidates(for: movie, style: .still) == [u("b"), u("t"), u("p")],
                     "wide art first, poster last")
        precondition(HayReelArtworkPlan.candidates(for: movie, style: .hero) == [u("b"), u("t"), u("p")])
        precondition(HayReelArtworkPlan.backdropCandidates(for: movie) == [u("b"), u("t"), u("p")], "splash uses the poster last")
        // IPTV VOD: one poster only — still and hero fall back to it.
        let vod = item("v", poster: "only")
        precondition(HayReelArtworkPlan.candidates(for: vod, style: .still) == [u("only")])
        // Episode still: own still, then series art; duplicates removed.
        let series = item("s", kind: .series, poster: "sp", backdrop: "sb", thumb: "st")
        let fallback = HayReelArtworkPlan.seriesStillFallback(series)
        precondition(fallback == [u("sb"), u("st"), u("sp")])
        let ep = item("e", kind: .episode, poster: "still")
        precondition(HayReelArtworkPlan.candidates(for: ep, style: .still, seriesFallback: fallback)
                     == [u("still"), u("sb"), u("st"), u("sp")])
        let bare = item("e2", kind: .episode)
        precondition(HayReelArtworkPlan.candidates(for: bare, style: .still, seriesFallback: fallback) == fallback,
                     "an episode with no still uses the series backdrop")
        precondition(HayReelArtworkPlan.candidates(for: item("x", kind: .episode, poster: "sb"), style: .still,
                                                seriesFallback: fallback) == [u("sb"), u("st"), u("sp")],
                     "duplicates are dropped")
        precondition(HayReelArtworkPlan.seriesStillFallback(nil).isEmpty)
        precondition(HayReelArtworkPlan.placeholderSymbol(for: .movie) == "film")
        precondition(HayReelArtworkPlan.placeholderSymbol(for: .episode) == "tv")
    }

    static func detailPresentation() {
        typealias P = HayReelDetailPresentation
        precondition(P.runtime(minutes: 45) == "45m" && P.runtime(minutes: 60) == "1h 0m"
                     && P.runtime(minutes: 135) == "2h 15m" && P.runtime(minutes: 0) == nil && P.runtime(minutes: nil) == nil)
        let movie = item("m", year: 2019, minutes: 112, rating: 7.84, genres: ["Drama", "Thriller", "Crime"])
        precondition(P.factsLine(for: movie) == [.text("2019"), .text("1h 52m"), .text("★ 7.8")])
        precondition(P.sourceTokens(for: movie) == ["Drama, Thriller"])
        precondition(P.metadataTokens(facts: P.factsLine(for: movie), source: P.sourceTokens(for: movie))
                     == ["2019", "1h 52m", "★ 7.8", "Drama, Thriller"])
        let show = item("s", kind: .series, year: 2008, minutes: 47)
        precondition(P.factsLine(for: show) == [.text("2008")], "season count stays off until seasons load")
        precondition(P.factsLine(for: show, seasonCount: 5) == [.text("2008"), .text("5 Seasons")])
        precondition(P.factsLine(for: show, seasonCount: 1) == [.text("2008"), .text("1 Season")])
        precondition(P.factsLine(for: item("bare")).isEmpty, "missing provider fields produce no tokens")
        let ep = item("e", kind: .episode, genres: ["Comedy"], series: "Show", season: 0, episode: 3)
        precondition(P.sourceTokens(for: ep) == ["Specials · Episode 3", "Comedy"])
        precondition(P.eyebrow(for: ep) == "Show" && P.eyebrow(for: movie) == nil)
        precondition(P.episodeNumberLabel(season: 2, episode: nil) == "Season 2")
        precondition(P.episodeNumberLabel(season: nil, episode: nil) == nil)

        let credits = HayReelCreditNames(directors: ["A", "B", "C"], writers: ["W"], creators: [], cast: ["X", "Y", "Z", "Q"])
        precondition(P.creditText(for: .movie, credits: credits) == "Directed by A, B")
        precondition(P.creditText(for: .series, credits: credits) == "Starring X, Y, Z")
        precondition(P.creditText(for: .episode, credits: credits) == nil)
        precondition(P.creditText(for: .movie, credits: .empty) == nil)

        precondition(P.splitTitle("Monarch: Legacy of Monsters") == ("Monarch", "Legacy of Monsters"))
        precondition(P.splitTitle("Plain") == ("Plain", nil))
        precondition(P.splitTitle(": Nothing").subtitle == nil)

        precondition(P.itemPlayLabel(isResuming: true) == "Resume" && P.itemPlayLabel(isResuming: false) == "Play")
        precondition(P.episodePlayLabel(item("e", kind: .episode, season: 1, episode: 2), isResuming: true) == "Resume S1·E2")
        precondition(P.episodePlayLabel(item("e", kind: .episode), isResuming: false) == "Play")

        let facts = P.detailFacts(for: movie, credits: HayReelCreditNames(directors: ["A", "A"], writers: ["1", "2", "3", "4"]))
        precondition(facts.map(\.label) == ["Director", "Written by", "Genres", "Released", "Runtime", "Rating"], "\(facts)")
        precondition(facts[0].value == "A", "names de-duplicated")
        precondition(facts[1].value == "1, 2, 3, …")
        let seriesFacts = P.detailFacts(for: show, credits: HayReelCreditNames(creators: ["C"]), seasonCount: 3)
        precondition(seriesFacts.map(\.label) == ["Created by", "First Aired", "Seasons"], "\(seriesFacts)")
        precondition(P.detailFacts(for: item("bare"), credits: .empty).isEmpty)
    }

    static func episodeSelection() {
        let e1 = item("e1", kind: .episode, season: 1, episode: 1)
        let e2 = item("e2", kind: .episode, ticks: 600_000_000, season: 1, episode: 2)
        precondition(HayReelEpisodeSelection.current(selectedID: nil, loadedEpisodes: [e1, e2], policyEpisode: e1)?.id == "e1")
        precondition(HayReelEpisodeSelection.current(selectedID: "e2", loadedEpisodes: [e1, e2], policyEpisode: e1)?.id == "e2")
        precondition(HayReelEpisodeSelection.current(selectedID: "gone", loadedEpisodes: [e1], policyEpisode: e1)?.id == "e1",
                     "a pick outside the loaded season falls back to the policy episode")
        precondition(HayReelEpisodeSelection.current(selectedID: "e1", loadedEpisodes: [e1], policyEpisode: nil)?.id == "e1")
        precondition(HayReelEpisodeSelection.current(selectedID: nil, loadedEpisodes: [], policyEpisode: nil) == nil)
        // Tags.
        precondition(SeriesEpisodeCaption.tag(for: e1, primaryEpisodeID: "e1", pickedByViewer: true) == "NOW VIEWING")
        precondition(SeriesEpisodeCaption.tag(for: e1, primaryEpisodeID: "e1") == "UP NEXT")
        precondition(SeriesEpisodeCaption.tag(for: e1, primaryEpisodeID: "e2", pickedByViewer: true) == nil)
        // Start Over keeps identity, drops the resume point.
        let restarted = e2.startingOver()
        precondition(restarted.id == e2.id && restarted.resumePositionTicks == 0 && restarted.episodeNumber == 2)
    }

    static func browsePresentation() {
        precondition(HayReelLibraryTab.available(supportsRecommended: true, supportsCollections: true)
                     == [.recommended, .library, .collections])
        precondition(HayReelLibraryTab.available(supportsRecommended: false, supportsCollections: false) == [.library],
                     "IPTV VOD gets the Library tab only")
        precondition(HayReelLibraryTab.resolved(.collections, in: [.recommended, .library]) == .recommended)
        precondition(HayReelLibraryTab.resolved(.library, in: [.recommended, .library]) == .library)
        precondition(HayReelLibraryTab.resolved(nil, in: [.library]) == .library)

        precondition(LibrarySort.title.siloDirectionLabel == "A–Z" && LibrarySort.dateAdded.siloDirectionLabel == "Newest"
                     && LibrarySort.rating.siloDirectionLabel == "Highest")
        precondition(LibrarySort.dateAdded.siloLabel == "Date Added")

        var query = LibraryBrowseQuery(kind: .movie)
        precondition(query.siloChips.isEmpty && query.siloActiveFacetCount == 0)
        query.sort = .rating
        precondition(query.siloChips.isEmpty, "sort is not a facet chip")
        query.genreSelection = "Drama"; query.watchFilter = .unwatched
        precondition(query.siloChips == [.genre("Drama"), .watch(.unwatched)] && query.siloActiveFacetCount == 2)
        let withoutGenre = query.removing(.genre("Drama"))
        precondition(withoutGenre.genre == nil && withoutGenre.watchFilter == .unwatched && withoutGenre.sort == .rating)
        precondition(query.removing(.watch(.unwatched)).watchFilter == .all)

        let movieShelves = HayReelRecommendedPlan.shelves(for: .movie, genres: ["Drama", " drama", "", "Action", "A", "B", "C"])
        precondition(movieShelves.map(\.id) == ["continue", "recent", "unwatched", "top", "released",
                                                "genre:Drama", "genre:Action", "genre:A", "genre:B"], "\(movieShelves.map(\.id))")
        precondition(movieShelves.first?.usesStills == true && movieShelves.dropFirst().allSatisfy { !$0.usesStills })
        let tvShelves = HayReelRecommendedPlan.shelves(for: .series, genres: [])
        precondition(tvShelves.prefix(2).map(\.source) == [.continueWatching, .nextUp])
        precondition(tvShelves.prefix(2).allSatisfy(\.usesStills))
        precondition(tvShelves.contains { $0.title == "Unwatched Shows" })

        let resume = [item("m"), item("e", kind: .episode), item("s", kind: .series)]
        precondition(HayReelRecommendedPlan.continueWatching(resume, for: .movie).map(\.id) == ["m"])
        precondition(HayReelRecommendedPlan.continueWatching(resume, for: .series).map(\.id) == ["e", "s"])

        precondition(HayReelLibrarySelectorLabel.label(sourceName: "Den", kind: .movie, isIPTV: false) == ("Den", "Movies"))
        precondition(HayReelLibrarySelectorLabel.label(sourceName: "Provider", kind: .series, isIPTV: true) == ("Provider", "IPTV · TV Shows"))
        precondition(HayReelLibrarySelectorLabel.label(sourceName: "  ", kind: .series, isIPTV: false) == ("TV Shows", ""))
    }

    static func cardCaptions() {
        precondition(HomeFeedMeta.posterSecondLine(for: item("m", year: 2021, subtitle: "2021 · 98m")) == "2021",
                     "Silo shows the year alone under posters")
        precondition(HomeFeedMeta.posterSecondLine(for: item("m", subtitle: "Action")) == "Action")
        precondition(HomeFeedMeta.posterSecondLine(for: item("m")) == nil)
        precondition(HomeFeedMeta.posterSecondLine(for: item("e", kind: .episode, title: "Pilot", series: "Show",
                                                           season: 1, episode: 2)) == "S01E02 · Pilot")
    }
}
