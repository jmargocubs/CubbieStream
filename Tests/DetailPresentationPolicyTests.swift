import Foundation

@main
struct DetailPresentationPolicyTests {
    static func main() {
        let series = item(id: "series-1", kind: .series)
        let next = item(id: "episode-7", kind: .episode, seriesID: "series-1",
                        seasonNumber: 2, episodeNumber: 7)
        precondition(DetailPresentationPolicy.verifiedNextEpisode(next, for: series.id) == next)
        precondition(DetailPresentationPolicy.playableItem(for: series, verifiedNextEpisode: next) == next)
        precondition(DetailPresentationPolicy.verifiedNextEpisode(next, for: "other-series") == nil)
        precondition(DetailPresentationPolicy.playableItem(for: series, verifiedNextEpisode: nil) == nil,
                     "A series row alone must not invent an episode")
        precondition(DetailPresentationPolicy.episodeNumber(next) == "S02 · E07")
        seriesPrimaryCases()

        let movie = item(id: "movie", kind: .movie, ticks: 0)
        let continuingMovie = item(id: "movie-resume", kind: .movie, ticks: 3_000_000_000)
        precondition(DetailPresentationPolicy.playableItem(for: movie, verifiedNextEpisode: nil) == movie)
        precondition(!DetailPresentationPolicy.hasResumeProgress(movie))
        precondition(DetailPresentationPolicy.hasResumeProgress(continuingMovie))
        precondition(DetailPresentationPolicy.progressFraction(continuingMovie) == 0.05)
        precondition(!DetailPresentationPolicy.hasResumeProgress(item(id: "watched", kind: .movie,
                                                                        ticks: 3_000_000_000, isPlayed: true)))
        precondition(!DetailPresentationPolicy.hasResumeProgress(item(id: "near-end", kind: .movie,
                                                                        ticks: 35_400_000_000, runtimeMinutes: 60)))
        precondition(DetailPresentationPolicy.year(2008) == "2008")
        print("DetailPresentationPolicyTests passed")
    }

    private static func seriesPrimaryCases() {
        let seriesID = "andor"
        let seasons = DetailLookup.ready([season(1)])
        let kassa = episode("kassa", title: "Kassa", seriesID: seriesID, season: 1, episode: 1)
        let second = episode("e2", title: "That Would Be Me", seriesID: seriesID, season: 1, episode: 2)
        let reckoning = episode("e3", title: "Reckoning", seriesID: seriesID, season: 1, episode: 3,
                                ticks: 3_000_000_000)
        let listing = DetailLookup.ready([kassa, second, reckoning])

        let resume = select(seriesID: seriesID, nextUp: .ready(reckoning), seasons: seasons, premiere: listing)
        precondition(resume == .play(reckoning), "In-progress Next Up stays ahead of the premiere")
        precondition(DetailPresentationPolicy.hasResumeProgress(reckoning))
        precondition(DetailPresentationPolicy.playbackActionTitle(for: reckoning, continuing: true) == "Continue S1 E3")
        precondition(DetailPresentationPolicy.episodeActionTitle(reckoning) == "Reckoning")

        let nextUp = episode("next", title: "Reckoning", seriesID: seriesID, season: 1, episode: 3)
        let chosenNext = select(seriesID: seriesID, nextUp: .ready(nextUp), seasons: seasons,
                                premiere: .ready([kassa, second]))
        precondition(chosenNext == .play(nextUp), "A verified Next Up episode wins over S01E01")
        precondition(!DetailPresentationPolicy.hasResumeProgress(nextUp))
        precondition(DetailPresentationPolicy.playbackActionTitle(for: nextUp, continuing: false) == "Play S1 E3")

        let andor = select(seriesID: seriesID, nextUp: .ready(nil), seasons: seasons,
                           premiere: .ready([kassa, second]))
        precondition(andor == .play(kassa), "No Next Up still starts at a verified S01E01")
        precondition(DetailPresentationPolicy.playbackActionTitle(for: kassa, continuing: false) == "Play S1 E1")
        precondition(DetailPresentationPolicy.episodeActionTitle(kassa) == "Kassa")

        let missingPremiere = select(seriesID: seriesID, nextUp: .ready(nil), seasons: seasons,
                                     premiere: .ready([second]))
        precondition(missingPremiere == .unavailable(.premiereMissing), "A gap must not select episode 2")

        let sourceless = episode("", title: "Kassa", seriesID: seriesID, season: 1, episode: 1)
        let missingSource = select(seriesID: seriesID, nextUp: .ready(nil), seasons: seasons,
                                   premiere: .ready([sourceless, second]))
        precondition(missingSource == .unavailable(.missingPlaybackSource))

        let sessionChange = select(seriesID: seriesID, sessionMatches: false, nextUp: .ready(kassa),
                                   seasons: seasons, premiere: .ready([kassa]))
        precondition(sessionChange == .unavailable(.sessionChanged))
        let other = episode("other", title: "Elsewhere", seriesID: "other-series", season: 1, episode: 1)
        let foreignNextUp = select(seriesID: seriesID, nextUp: .ready(other), seasons: seasons,
                                   premiere: .ready([kassa]))
        precondition(foreignNextUp == .play(kassa), "Another series' Next Up cannot replace this premiere")
        let foreignListing = select(seriesID: seriesID, nextUp: .ready(nil), seasons: seasons,
                                    premiere: .ready([other, second]))
        precondition(foreignListing == .unavailable(.premiereMissing),
                     "An episode from another series does not count as this premiere")

        let playedPremiere = episode("kassa", title: "Kassa", seriesID: seriesID, season: 1, episode: 1, isPlayed: true)
        let endOfSeries = select(seriesID: seriesID, nextUp: .ready(nil), seasons: seasons,
                                 premiere: .ready([playedPremiere]))
        precondition(endOfSeries == .play(playedPremiere), "A finished series can still start from S01E01")
        precondition(!DetailPresentationPolicy.hasResumeProgress(playedPremiere))
        precondition(DetailPresentationPolicy.playbackActionTitle(for: playedPremiere, continuing: false) == "Play S1 E1")

        precondition(select(seriesID: seriesID, nextUp: .failed, seasons: .failed, premiere: .failed) == .unavailable(.lookupFailed))
        precondition(select(seriesID: seriesID, nextUp: .ready(nil), seasons: .ready([]), premiere: .ready([])) == .unavailable(.none))
        precondition(select(seriesID: seriesID, nextUp: .failed, seasons: seasons, premiere: .ready([kassa])) == .play(kassa))
        let laterSeason = episode("s2e1", title: "One Way Out", seriesID: seriesID, season: 2, episode: 1)
        precondition(select(seriesID: seriesID, nextUp: .ready(nil), seasons: .ready([season(2)]),
                            premiere: .ready([laterSeason])) == .unavailable(.premiereMissing))
        precondition(select(seriesID: seriesID, nextUp: .pending, seasons: seasons,
                            premiere: .ready([kassa])) == .unavailable(.checking))
        precondition(DetailPresentationPolicy.episodeActionTitle(episode("blank", title: "  ", seriesID: seriesID,
                                                                         season: 1, episode: 1)) == nil)
    }

    private static func select(seriesID: String, sessionMatches: Bool = true,
                               nextUp: DetailLookup<MediaItem?>,
                               seasons: DetailLookup<[MediaItem]>,
                               premiere: DetailLookup<[MediaItem]>) -> DetailSeriesPrimary {
        DetailPresentationPolicy.seriesPrimaryAction(seriesID: seriesID, sessionMatches: sessionMatches,
                                                     nextUp: nextUp, seasons: seasons, premiereEpisodes: premiere)
    }

    private static func season(_ number: Int) -> MediaItem {
        item(id: "season-\(number)", kind: .series, title: "Season \(number)", seasonNumber: number)
    }

    private static func episode(_ id: String, title: String, seriesID: String, season: Int, episode: Int,
                                ticks: Int64 = 0, isPlayed: Bool = false) -> MediaItem {
        item(id: id, kind: .episode, title: title, seriesID: seriesID, seasonNumber: season,
             episodeNumber: episode, ticks: ticks, isPlayed: isPlayed)
    }

    private static func item(id: String, kind: MediaKind, title: String = "Title", seriesID: String? = nil,
                             seasonNumber: Int? = nil, episodeNumber: Int? = nil,
                             ticks: Int64 = 0, isPlayed: Bool = false,
                             runtimeMinutes: Int = 100) -> MediaItem {
        MediaItem(id: id, title: title, subtitle: "", kind: kind, imageURL: nil,
                  accent: "", runtimeMinutes: runtimeMinutes, isPlayed: isPlayed,
                  resumePositionTicks: ticks, seriesID: seriesID,
                  seasonNumber: seasonNumber, episodeNumber: episodeNumber)
    }
}
