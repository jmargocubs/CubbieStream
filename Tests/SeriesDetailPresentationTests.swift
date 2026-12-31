import Foundation

// host-test-extra: CubbieStreamPlayerLab/App/HayReelSeriesPresentation.swift
// host-test-extra: CubbieStreamPlayerLab/App/HayReelHomeCardPresentation.swift
// Series details: season ordering/labels, episode rail captions, progress, tags, latest-season guard.
@main
struct SeriesDetailPresentationTests {
    static func season(_ id: String, _ number: Int?, title: String = "") -> MediaItem {
        MediaItem(id: id, title: title, subtitle: "", kind: .series, imageURL: nil, accent: "000000", seasonNumber: number)
    }
    static func episode(_ id: String, title: String = "Pilot", season: Int? = 1, number: Int? = 2,
                        series: String? = "Show", ticks: Int64 = 0, minutes: Int? = nil, year: Int? = nil,
                        played: Bool = false) -> MediaItem {
        MediaItem(id: id, title: title, subtitle: "", kind: .episode, imageURL: nil, accent: "000000",
                  year: year, runtimeMinutes: minutes, isPlayed: played, resumePositionTicks: ticks,
                  seriesName: series, seasonNumber: season, episodeNumber: number)
    }

    static func main() {
        // Season order: numbered ascending, Specials last, duplicates dropped, unnumbered trail.
        let input = [season("sp", 0), season("s2", 2), season("x", nil, title: "Extras"),
                     season("s1", 1), season("s2b", 2)]
        let ordered = SeriesSeasonPresentation.ordered(input)
        precondition(ordered.map(\.id) == ["s1", "s2", "sp", "x"], "\(ordered.map(\.id))")
        precondition(SeriesSeasonPresentation.ordered([]).isEmpty)

        // Labels and titles.
        precondition(SeriesSeasonPresentation.label(for: season("a", 3)) == "Season 3")
        precondition(SeriesSeasonPresentation.label(for: season("a", 0)) == "Specials")
        precondition(SeriesSeasonPresentation.label(for: season("a", nil, title: "Finale Run")) == "Finale Run")
        precondition(SeriesSeasonPresentation.label(for: season("a", nil)) == "Season")
        precondition(SeriesSeasonPresentation.episodesTitle(for: nil) == "Episodes")
        precondition(SeriesSeasonPresentation.episodesTitle(for: season("a", 2)) == "Season 2 Episodes")
        precondition(SeriesSeasonPresentation.episodesTitle(for: season("a", 0)) == "Specials")
        precondition(SeriesSeasonPresentation.countText(1) == "1 episode")
        precondition(SeriesSeasonPresentation.countText(10) == "10 episodes")
        precondition(SeriesSeasonPresentation.countText(0) == nil && SeriesSeasonPresentation.countText(nil) == nil)
        precondition(SeriesSeasonPresentation.seasonCountText(input) == "2 Seasons", "specials/duplicates not counted")
        precondition(SeriesSeasonPresentation.seasonCountText([season("a", 1)]) == "1 Season")
        precondition(SeriesSeasonPresentation.seasonCountText([season("sp", 0)]) == nil)
        precondition(SeriesSeasonPresentation.initialSeason(in: input, preferredNumber: 2)?.id == "s2")
        precondition(SeriesSeasonPresentation.initialSeason(in: input, preferredNumber: 9)?.id == "s1")
        precondition(SeriesSeasonPresentation.initialSeason(in: [], preferredNumber: 1) == nil)

        // Rail captions.
        precondition(SeriesEpisodeCaption.code(season: 1, episode: 2) == "S01E02")
        precondition(SeriesEpisodeCaption.railTitle(for: episode("e")) == "S01E02 · Pilot")
        precondition(SeriesEpisodeCaption.railTitle(for: episode("e", title: "  ")) == "S01E02")
        precondition(SeriesEpisodeCaption.railTitle(for: episode("e", title: "show")) == "S01E02", "repeats series name")
        precondition(SeriesEpisodeCaption.railTitle(for: episode("e", season: nil, number: nil)) == "Pilot")
        precondition(SeriesEpisodeCaption.railTitle(for: episode("e", season: 0, number: 11)) == "S00E11 · Pilot")
        precondition(SeriesEpisodeCaption.railMetadata(for: episode("e", minutes: 52, year: 2019)) == "2019  ·  52m")
        precondition(SeriesEpisodeCaption.railMetadata(for: episode("e", minutes: 75)) == "1h 15m")
        precondition(SeriesEpisodeCaption.railMetadata(for: episode("e")) == nil)

        // Progress: part-watched shows a rail; played or unstarted does not.
        let half = episode("h", ticks: 30 * 60 * 10_000_000, minutes: 60)
        let fraction = SeriesEpisodeCaption.progress(for: half)
        precondition(fraction != nil && abs(fraction! - 0.5) < 0.01, "\(String(describing: fraction))")
        precondition(SeriesEpisodeCaption.progress(for: episode("u", minutes: 60)) == nil)
        precondition(SeriesEpisodeCaption.progress(for: episode("p", ticks: 30 * 60 * 10_000_000, minutes: 60, played: true)) == nil)

        // Tag only on the primary episode.
        precondition(SeriesEpisodeCaption.tag(for: half, primaryEpisodeID: "h") == "CONTINUE")
        precondition(SeriesEpisodeCaption.tag(for: episode("n", minutes: 60), primaryEpisodeID: "n") == "UP NEXT")
        precondition(SeriesEpisodeCaption.tag(for: half, primaryEpisodeID: "other") == nil)
        precondition(SeriesEpisodeCaption.tag(for: half, primaryEpisodeID: nil) == nil)

        // Spoken label.
        precondition(SeriesEpisodeCaption.accessibilityLabel(for: episode("e", minutes: 52), isUpNext: true)
                     == "Season 1, Episode 2, Pilot, 52 minutes, up next")
        precondition(SeriesEpisodeCaption.accessibilityLabel(for: episode("e", season: 0, number: 1, played: true), isUpNext: false)
                     == "Specials, Episode 1, Pilot, watched")
        precondition(SeriesEpisodeCaption.accessibilityLabel(for: half, isUpNext: false)
                     .hasSuffix("50 percent watched"))

        // Latest season choice wins.
        var guardState = SeriesSeasonRequestGuard()
        precondition(!guardState.accepts("s1"))
        guardState.begin("s1"); guardState.begin("s2")
        precondition(!guardState.accepts("s1") && guardState.accepts("s2"), "slow s1 response is dropped")
        guardState.cancel()
        precondition(!guardState.accepts("s2"))

        // Home card labels.
        let ep = episode("e", title: "Pilot", season: 1, number: 2, series: "Show", ticks: 30 * 60 * 10_000_000, minutes: 60)
        precondition(HomeCardPresentation.accessibilityLabel(for: ep, includesResume: true)
                     == "Show, Season 1, Episode 2, Pilot, 30m left")
        precondition(HomeCardPresentation.accessibilityLabel(for: ep, includesResume: false)
                     == "Show, Season 1, Episode 2, Pilot")
        let blank = episode("b", title: "show", season: 0, number: 3, series: "Show")
        precondition(HomeCardPresentation.accessibilityLabel(for: blank, includesResume: false) == "Show, Specials, Episode 3")
        let movie = MediaItem(id: "m", title: "Movie", subtitle: "2024", kind: .movie, imageURL: nil, accent: "0", isPlayed: true)
        precondition(HomeCardPresentation.accessibilityLabel(for: movie, includesResume: false) == "Movie, 2024, watched")
        precondition(HomeCardPresentation.showsWatchedCheck(movie))
        precondition(!HomeCardPresentation.showsWatchedCheck(episode("x", ticks: 5, played: true)), "mid-resume shows no check")
        precondition(!HomeCardPresentation.showsWatchedCheck(episode("y")))

        print("SeriesDetailPresentationTests OK")
    }
}
