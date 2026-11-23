import Foundation

@main
struct EpisodePlaybackLogicTests {
    static func main() {
        let s1 = MediaItem(id: "s1", title: "Season 1", subtitle: "Season 1", kind: .series,
                           imageURL: nil, accent: "orange", seasonNumber: 1)
        let s2 = MediaItem(id: "s2", title: "Season 2", subtitle: "Season 2", kind: .series,
                           imageURL: nil, accent: "orange", seasonNumber: 2)
        let seasons = [s1, s2]

        precondition(EpisodePlaybackLogic.defaultSeasonID(seasons: seasons, currentSeasonNumber: 2) == "s2")
        precondition(EpisodePlaybackLogic.defaultSeasonID(seasons: seasons, currentSeasonNumber: 5) == "s1",
                     "An unknown season falls back to the first")
        precondition(EpisodePlaybackLogic.defaultSeasonID(seasons: seasons, currentSeasonNumber: nil) == "s1")
        precondition(EpisodePlaybackLogic.defaultSeasonID(seasons: [], currentSeasonNumber: 1) == nil)

        let ep3 = MediaItem(id: "e3", title: "Third", subtitle: "S1:E3", kind: .episode,
                            imageURL: nil, accent: "orange", seriesID: "series", seasonNumber: 1, episodeNumber: 3)
        let ep1 = MediaItem(id: "e1", title: "First", subtitle: "S1:E1", kind: .episode,
                            imageURL: nil, accent: "orange", seriesID: "series", seasonNumber: 1, episodeNumber: 1)
        let ep2 = MediaItem(id: "e2", title: "Second", subtitle: "S1:E2", kind: .episode,
                            imageURL: nil, accent: "orange", seriesID: "series", seasonNumber: 1, episodeNumber: 2)

        let sorted = EpisodePlaybackLogic.sortedEpisodes([ep3, ep1, ep2])
        precondition(sorted.map(\.id) == ["e1", "e2", "e3"])
        precondition(EpisodePlaybackLogic.sequentialNextEpisode(current: ep1, currentSeason: [ep1, ep2, ep3],
                                                                nextNonemptySeason: nil)?.id == "e2")
        let nextSeasonOne = MediaItem(id: "s2e1", title: "Next season", subtitle: "S2:E1", kind: .episode,
                                      imageURL: nil, accent: "orange", seriesID: "series", seasonNumber: 2,
                                      episodeNumber: 1)
        precondition(EpisodePlaybackLogic.sequentialNextEpisode(current: ep3, currentSeason: [ep1, ep2, ep3],
                                                                nextNonemptySeason: [nextSeasonOne])?.id == "s2e1",
                     "A season finale continues at episode 1 of the next available season")
        precondition(EpisodePlaybackLogic.sequentialNextEpisode(current: ep1, currentSeason: [ep1, ep3],
                                                                nextNonemptySeason: [nextSeasonOne]) == nil,
                     "A missing in-season episode prevents skipping to episode 3 or another season")
        let nextSeasonTwo = MediaItem(id: "s2e2", title: "Second", subtitle: "S2:E2", kind: .episode,
                                      imageURL: nil, accent: "orange", seriesID: "series", seasonNumber: 2,
                                      episodeNumber: 2)
        precondition(EpisodePlaybackLogic.sequentialNextEpisode(current: ep3, currentSeason: [ep1, ep2, ep3],
                                                                nextNonemptySeason: [nextSeasonTwo]) == nil,
                     "A next season missing episode 1 is not entered")
        precondition(EpisodePlaybackLogic.sequentialNextEpisode(current: ep3, currentSeason: [ep1, ep2, ep3],
                                                                nextNonemptySeason: nil) == nil,
                     "A series finale has no next episode")

        precondition(EpisodePlaybackLogic.isCurrent(episode: ep2, currentEpisodeID: "e2"))
        precondition(!EpisodePlaybackLogic.isCurrent(episode: ep2, currentEpisodeID: "e3"))
        precondition(!EpisodePlaybackLogic.isCurrent(episode: ep2, currentEpisodeID: nil))

        precondition(EpisodePlaybackLogic.episodeLabel(for: ep3) == "3. Third")
        let unnumbered = MediaItem(id: "u", title: "Special", subtitle: "S1", kind: .episode,
                                   imageURL: nil, accent: "orange", seriesID: "series", seasonNumber: 1)
        precondition(EpisodePlaybackLogic.episodeLabel(for: unnumbered) == "Special")

        let series = "series"
        func episode(_ id: String, season: Int, number: Int, seriesID: String = series) -> MediaItem {
            MediaItem(id: id, title: id, subtitle: "", kind: .episode, imageURL: nil, accent: "orange",
                      seriesID: seriesID, seasonNumber: season, episodeNumber: number)
        }
        let e1 = episode("e1", season: 1, number: 1)
        let e2 = episode("e2", season: 1, number: 2)
        let e3 = episode("e3", season: 1, number: 3)
        let s2e1 = episode("s2e1", season: 2, number: 1)
        let s2e2 = episode("s2e2", season: 2, number: 2)
        let season2 = MediaItem(id: "season-2", title: "Season 2", subtitle: "", kind: .series,
                                imageURL: nil, accent: "orange", seasonNumber: 2)
        let season3 = MediaItem(id: "season-3", title: "Season 3", subtitle: "", kind: .series,
                                imageURL: nil, accent: "orange", seasonNumber: 3)
        let stale = episode("next-up", season: 1, number: 1)

        let sameSeason = EpisodePlaybackLogic.nextPlayableEpisode(
            after: e1, currentSeasonEpisodes: [e1, e3, e2], nextSeason: season2,
            nextSeasonEpisodes: [s2e1], cachedNextUp: stale)
        precondition(sameSeason?.id == "e2", "Same-season successor is the next number")

        let boundary = EpisodePlaybackLogic.nextPlayableEpisode(
            after: e2, currentSeasonEpisodes: [e1, e2], nextSeason: season2,
            nextSeasonEpisodes: [s2e2, s2e1], cachedNextUp: stale)
        precondition(boundary?.id == "s2e1", "Season boundary opens on episode 1")

        let finale = EpisodePlaybackLogic.nextPlayableEpisode(
            after: e2, currentSeasonEpisodes: [e2], nextSeason: nil,
            nextSeasonEpisodes: [s2e1], cachedNextUp: stale)
        precondition(finale == nil, "The last episode has no successor")

        let gap = EpisodePlaybackLogic.nextPlayableEpisode(
            after: e1, currentSeasonEpisodes: [e1, e3], nextSeason: season2,
            nextSeasonEpisodes: [s2e1], cachedNextUp: e3)
        precondition(gap == nil, "A missing episode is not skipped")

        let skippedSeason = EpisodePlaybackLogic.nextPlayableEpisode(
            after: e2, currentSeasonEpisodes: [e2], nextSeason: season3,
            nextSeasonEpisodes: [episode("s3e1", season: 3, number: 1)], cachedNextUp: stale)
        precondition(skippedSeason == nil, "A missing season is not skipped")

        let otherSeries = episode("foreign", season: 1, number: 2, seriesID: "other")
        let unrelated = EpisodePlaybackLogic.nextPlayableEpisode(
            after: e1, currentSeasonEpisodes: [e1, otherSeries], nextSeason: nil,
            nextSeasonEpisodes: [], cachedNextUp: otherSeries)
        precondition(unrelated == nil, "Another series and a stale Next Up row are not playable successors")

        let missingPremiere = EpisodePlaybackLogic.nextPlayableEpisode(
            after: e2, currentSeasonEpisodes: [e2], nextSeason: season2,
            nextSeasonEpisodes: [s2e2], cachedNextUp: s2e2)
        precondition(missingPremiere == nil, "The next season is unverified without episode 1")

        let withoutCache = EpisodePlaybackLogic.nextPlayableEpisode(
            after: e1, currentSeasonEpisodes: [e1, e2], nextSeason: nil, nextSeasonEpisodes: [])
        precondition(withoutCache?.id == sameSeason?.id, "Cached Next Up does not change the successor")

        print("Episode playback logic tests passed")
    }
}
