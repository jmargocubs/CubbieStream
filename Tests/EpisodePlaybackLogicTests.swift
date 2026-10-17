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

        precondition(EpisodePlaybackLogic.isCurrent(episode: ep2, currentEpisodeID: "e2"))
        precondition(!EpisodePlaybackLogic.isCurrent(episode: ep2, currentEpisodeID: "e3"))
        precondition(!EpisodePlaybackLogic.isCurrent(episode: ep2, currentEpisodeID: nil))

        precondition(EpisodePlaybackLogic.episodeLabel(for: ep3) == "3. Third")
        let unnumbered = MediaItem(id: "u", title: "Special", subtitle: "S1", kind: .episode,
                                   imageURL: nil, accent: "orange", seriesID: "series", seasonNumber: 1)
        precondition(EpisodePlaybackLogic.episodeLabel(for: unnumbered) == "Special")

        print("Episode playback logic tests passed")
    }
}
