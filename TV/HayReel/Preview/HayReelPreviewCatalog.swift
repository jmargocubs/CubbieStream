import Foundation

/// Sample Live TV + Sports + Library + Listen data so the tvOS shell can demonstrate focus
/// navigation before a provider is connected. Uses shared `IPTVChannel` / `EPGProgram`
/// / `MediaItem` / sports catalog types from this repo's Domain and Sports modules.
enum HayReelPreviewCatalog {
    static let providerID = UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-EF1234567890")!

    /// Public Apple HLS sample used so preview tunes exercise AetherEngine without a provider.
    /// Real IPTV / VOD stream URLs replace this once providers are wired into the tvOS target.
    static let previewStreamURL = URL(
        string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8"
    )!

    static func channels(now: Date = .now) -> [IPTVChannel] {
        let specs: [(String, String, String, String?)] = [
            ("espn", "ESPN", "Sports", "1"),
            ("espn2", "ESPN2", "Sports", "2"),
            ("fs1", "FS1", "Sports", "3"),
            ("nflnet", "NFL Network", "Sports", "4"),
            ("nbcsn", "NBC Sports", "Sports", "5"),
            ("cnn", "CNN", "News", "10"),
            ("msnbc", "MSNBC", "News", "11"),
            ("foxnews", "Fox News", "News", "12"),
            ("hbo", "HBO", "Premium", "20"),
            ("amc", "AMC", "Entertainment", "21"),
            ("tnt", "TNT", "Entertainment", "22"),
            ("usa", "USA Network", "Entertainment", "23"),
            ("disc", "Discovery", "Lifestyle", "30"),
            ("food", "Food Network", "Lifestyle", "31"),
            ("natgeo", "National Geographic", "Lifestyle", "32"),
        ]
        return specs.map { id, name, category, number in
            IPTVChannel(
                id: "preview|\(id)",
                providerID: providerID,
                guideID: id,
                name: name,
                streamURL: previewStreamURL,
                logoURL: nil,
                category: category,
                number: number
            )
        }
    }

    static func programs(for channels: [IPTVChannel], now: Date = .now) -> [EPGProgram] {
        // Full opponent names so SportsFeedMatcher can attach ranked Live Now evidence
        // the same way a real EPG with "NBA: Away at Home" titles does.
        let titles: [String: [String]] = [
            "Sports": [
                "NBA: Boston Celtics at Los Angeles Lakers",
                "NFL: Kansas City Chiefs at Buffalo Bills",
                "NHL: New York Rangers at Boston Bruins",
                "MLB: New York Yankees at Boston Red Sox",
                "Premier League: Arsenal vs Chelsea",
                "NBA: Golden State Warriors at Phoenix Suns",
                "NFL: Philadelphia Eagles at Dallas Cowboys",
                "SportsCenter",
            ],
            "News": ["Evening News", "World Report", "Politics Now", "Market Watch"],
            "Premium": ["Feature Presentation", "Original Series", "Documentary Special"],
            "Entertainment": ["Drama Hour", "Late Night", "Movie Night", "Reality Check"],
            "Lifestyle": ["Explorer", "Kitchen Live", "Wild Earth", "Home Makeover"],
        ]
        var programs: [EPGProgram] = []
        let slot: TimeInterval = 60 * 60
        let startBase = Calendar.current.date(
            bySettingHour: Calendar.current.component(.hour, from: now),
            minute: 0, second: 0, of: now
        ) ?? now
        let windowStart = startBase.addingTimeInterval(-2 * slot)

        for channel in channels {
            let pool = titles[channel.category] ?? ["Program"]
            for index in 0..<8 {
                let start = windowStart.addingTimeInterval(TimeInterval(index) * slot)
                let title = pool[index % pool.count]
                programs.append(
                    EPGProgram(
                        id: "\(channel.id)|\(Int(start.timeIntervalSince1970))",
                        channelID: channel.guideID ?? channel.id,
                        title: title,
                        startDate: start,
                        endDate: start.addingTimeInterval(slot),
                        synopsis: "\(title) on \(channel.name)"
                    )
                )
            }
        }
        return programs
    }

    static func listings(now: Date = .now) -> [SportsListing] {
        let channels = channels(now: now)
        let programs = programs(for: channels, now: now)
        let byGuide = Dictionary(grouping: programs, by: \.channelID)
        return channels.map { channel in
            let key = channel.guideID ?? channel.id
            return SportsListing(channel: channel, programs: byGuide[key] ?? [])
        }
    }

    /// Preview-only Live Now scoreboard rows built from currently airing guide matchups.
    /// Lets the diagnostics board demonstrate ranked evidence without inventing ESPN data.
    static func liveNowDemoGames(
        listings: [SportsListing]? = nil,
        now: Date = .now
    ) -> [SportsFeedGame] {
        let sourceListings = listings ?? self.listings(now: now)
        let liveEvents = SportsHubCatalog.events(from: sourceListings, now: now)
            .filter { $0.isLive(at: now) }
        return liveEvents.prefix(8).map { event in
            let game = SportsFeedGame(
                id: "preview|live|\(event.id)",
                league: event.league,
                away: event.away,
                home: event.home,
                start: event.start,
                state: .live,
                awayScore: demoAwayScore(for: event),
                homeScore: demoHomeScore(for: event),
                status: demoStatus(for: event),
                venue: nil,
                broadcast: event.channels.first?.name,
                source: "Preview",
                competition: nil,
                competitionKey: nil,
                round: nil,
                playerIDs: [],
                sets: [],
                channels: event.channels
            )
            let ranked = SportsFeedMatcher.candidates(for: game, listings: sourceListings, now: now)
            if ranked.isEmpty {
                // Guide already attached channels; surface them as low-confidence evidence.
                let fallback = event.channels.prefix(4).map {
                    SportsStreamCandidate(
                        channel: $0,
                        confidence: .medium,
                        evidence: "Preview guide lists this matchup on \($0.name)"
                    )
                }
                return game.withStreamCandidates(Array(fallback))
            }
            return game.withStreamCandidates(ranked)
        }
    }

    private static func demoAwayScore(for event: SportsEvent) -> String {
        switch event.league {
        case .nba, .collegeBasketball, .collegeBasketballWomen: return "98"
        case .nfl, .collegeFootball: return "17"
        case .nhl: return "2"
        case .mlb: return "3"
        case .soccer: return "1"
        default: return "1"
        }
    }

    private static func demoHomeScore(for event: SportsEvent) -> String {
        switch event.league {
        case .nba, .collegeBasketball, .collegeBasketballWomen: return "101"
        case .nfl, .collegeFootball: return "21"
        case .nhl: return "3"
        case .mlb: return "2"
        case .soccer: return "1"
        default: return "0"
        }
    }

    private static func demoStatus(for event: SportsEvent) -> String {
        switch event.league {
        case .nba, .collegeBasketball, .collegeBasketballWomen: return "Q4 3:12"
        case .nfl, .collegeFootball: return "Q3 8:44"
        case .nhl: return "2nd"
        case .mlb: return "Bot 7"
        case .soccer: return "67'"
        default: return "In progress"
        }
    }

    // MARK: - Library (Movies / TV / Collections)

    /// Preview movies shaped as shared `MediaItem` records. Playable via the sample HLS URL.
    static func movies() -> [MediaItem] {
        movieSpecs.enumerated().map { index, spec in
            MediaItem(
                id: "preview|movie|\(spec.id)",
                title: spec.title,
                subtitle: spec.subtitle,
                kind: .movie,
                imageURL: nil,
                backdropURL: nil,
                accent: accent(at: index),
                overview: spec.overview,
                year: spec.year,
                genres: spec.genres,
                runtimeMinutes: spec.runtime,
                rating: spec.rating,
                isPlayed: spec.resumeFraction >= 0.95,
                resumePositionTicks: ticks(fraction: spec.resumeFraction, runtimeMinutes: spec.runtime)
            )
        }
    }

    /// Preview series plus a couple of episodes so detail can offer a season row.
    static func series() -> [MediaItem] {
        seriesSpecs.enumerated().map { index, spec in
            MediaItem(
                id: "preview|series|\(spec.id)",
                title: spec.title,
                subtitle: "\(spec.seasons) seasons",
                kind: .series,
                imageURL: nil,
                backdropURL: nil,
                accent: accent(at: index + 3),
                overview: spec.overview,
                year: spec.year,
                genres: spec.genres,
                rating: spec.rating,
                unplayedItemCount: spec.unplayed
            )
        }
    }

    static func episodes() -> [MediaItem] {
        var items: [MediaItem] = []
        for (seriesIndex, series) in seriesSpecs.enumerated() {
            for season in 1...min(series.seasons, 2) {
                for episode in 1...4 {
                    let resume: Double = (seriesIndex == 0 && season == 1 && episode == 2) ? 0.42 : 0
                    items.append(
                        MediaItem(
                            id: "preview|episode|\(series.id)|s\(season)e\(episode)",
                            title: "\(series.title) S\(season)E\(episode)",
                            subtitle: "Season \(season) · Episode \(episode)",
                            kind: .episode,
                            imageURL: nil,
                            backdropURL: nil,
                            accent: accent(at: seriesIndex + season),
                            overview: "Episode \(episode) of \(series.title).",
                            year: series.year,
                            genres: series.genres,
                            runtimeMinutes: 48,
                            rating: series.rating,
                            isPlayed: resume >= 0.95,
                            resumePositionTicks: ticks(fraction: resume, runtimeMinutes: 48),
                            seriesName: series.title,
                            seriesID: "preview|series|\(series.id)",
                            seasonNumber: season,
                            episodeNumber: episode
                        )
                    )
                }
            }
        }
        return items
    }

    static func collections() -> [MediaCollection] {
        [
            MediaCollection(
                id: "preview|collection|space",
                title: "Space Adventures",
                imageURL: nil,
                overview: "Sci-fi movies and series from the preview catalog."
            ),
            MediaCollection(
                id: "preview|collection|drama",
                title: "Prime-Time Drama",
                imageURL: nil,
                overview: "Character-driven stories for the living room."
            ),
        ]
    }

    /// Member title IDs for each preview collection.
    static func collectionMemberIDs(for collectionID: String) -> [String] {
        switch collectionID {
        case "preview|collection|space":
            ["preview|movie|nebula", "preview|movie|orbit", "preview|series|signal"]
        case "preview|collection|drama":
            ["preview|movie|harbor", "preview|series|crown", "preview|series|signal"]
        default:
            []
        }
    }

    static func streamURL(forItemID id: String) -> URL? {
        if id.hasPrefix("preview|") {
            return previewStreamURL
        }
        return nil
    }

    /// Preview audiobooks with chapter lists and seeded resume progress.
    static func audiobooks() -> [HayReelAudiobook] {
        audiobookSpecs.enumerated().map { index, spec in
            let bookID = "preview|audiobook|\(spec.id)"
            let chapters: [HayReelAudioChapter] = spec.chapterTitles.enumerated().map { chapterIndex, title in
                HayReelAudioChapter(
                    id: "\(bookID)|ch\(chapterIndex + 1)",
                    index: chapterIndex + 1,
                    title: title,
                    durationSeconds: TimeInterval(spec.chapterMinutes[chapterIndex]) * 60
                )
            }
            let resumeChapter = spec.resumeChapterIndex.flatMap { idx -> HayReelAudioChapter? in
                guard idx >= 0, idx < chapters.count else { return nil }
                return chapters[idx]
            }
            return HayReelAudiobook(
                id: bookID,
                title: spec.title,
                author: spec.author,
                narrator: spec.narrator,
                overview: spec.overview,
                year: spec.year,
                genres: spec.genres,
                accent: accent(at: index + 2),
                chapters: chapters,
                resumeChapterID: resumeChapter?.id,
                resumePositionSeconds: resumeChapter == nil ? 0 : spec.resumeSeconds,
                isFinished: false
            )
        }
    }

    /// Preview podcast shows and their episode IDs.
    static func podcastShows() -> [HayReelPodcastShow] {
        podcastShowSpecs.enumerated().map { index, spec in
            let showID = "preview|podcast|\(spec.id)"
            let episodeIDs = (1...spec.episodeCount).map { "\(showID)|ep\($0)" }
            return HayReelPodcastShow(
                id: showID,
                title: spec.title,
                publisher: spec.publisher,
                overview: spec.overview,
                genres: spec.genres,
                accent: accent(at: index + 4),
                episodeIDs: episodeIDs
            )
        }
    }

    /// Preview podcast episodes across shows, newest first within each show.
    static func podcastEpisodes(now: Date = .now) -> [HayReelPodcastEpisode] {
        var episodes: [HayReelPodcastEpisode] = []
        for (showIndex, spec) in podcastShowSpecs.enumerated() {
            let showID = "preview|podcast|\(spec.id)"
            for number in 1...spec.episodeCount {
                let published = Calendar.current.date(
                    byAdding: .day,
                    value: -((spec.episodeCount - number) * 7 + showIndex),
                    to: now
                ) ?? now
                let resume: TimeInterval
                let played: Bool
                if showIndex == 0 && number == spec.episodeCount {
                    resume = 12 * 60
                    played = false
                } else if showIndex == 1 && number == spec.episodeCount - 1 {
                    resume = 0
                    played = true
                } else {
                    resume = 0
                    played = false
                }
                episodes.append(
                    HayReelPodcastEpisode(
                        id: "\(showID)|ep\(number)",
                        showID: showID,
                        showTitle: spec.title,
                        title: "\(spec.episodePrefix) \(number)",
                        subtitle: spec.episodeSubtitle,
                        overview: "\(spec.episodePrefix) \(number): \(spec.overview)",
                        publishedAt: published,
                        durationSeconds: Double(spec.episodeMinutes) * 60,
                        accent: accent(at: showIndex + 4),
                        resumePositionSeconds: resume,
                        isPlayed: played
                    )
                )
            }
        }
        return episodes.sorted { $0.publishedAt > $1.publishedAt }
    }

    /// Titles absent from the preview library so Requests can demonstrate discover → available.
    static func requestDiscoverTitles() -> [HayReelRequestableTitle] {
        requestDiscoverSpecs.enumerated().map { index, spec in
            HayReelRequestableTitle(
                id: "preview|discover|\(spec.id)",
                title: spec.title,
                subtitle: spec.subtitle,
                kind: spec.kind,
                year: spec.year,
                overview: spec.overview,
                accent: accent(at: index + 5),
                genres: spec.genres
            )
        }
    }

    // MARK: - Private library specs

    private struct MovieSpec {
        let id: String
        let title: String
        let subtitle: String
        let overview: String
        let year: Int
        let genres: [String]
        let runtime: Int
        let rating: Double
        let resumeFraction: Double
    }

    private struct SeriesSpec {
        let id: String
        let title: String
        let overview: String
        let year: Int
        let genres: [String]
        let seasons: Int
        let rating: Double
        let unplayed: Int
    }

    private static let movieSpecs: [MovieSpec] = [
        .init(
            id: "nebula",
            title: "Nebula Run",
            subtitle: "Action · Sci-Fi",
            overview: "A courier races a collapsing star lane to deliver a sealed drive before the gate fails.",
            year: 2024,
            genres: ["Action", "Sci-Fi"],
            runtime: 118,
            rating: 7.8,
            resumeFraction: 0.35
        ),
        .init(
            id: "harbor",
            title: "Harbor Lights",
            subtitle: "Drama",
            overview: "Two estranged siblings reopen a coastal lighthouse and confront what the town buried.",
            year: 2023,
            genres: ["Drama"],
            runtime: 104,
            rating: 7.2,
            resumeFraction: 0
        ),
        .init(
            id: "orbit",
            title: "Orbit Protocol",
            subtitle: "Thriller",
            overview: "An orbital lab loses contact. The rescue team finds a protocol that should not exist.",
            year: 2025,
            genres: ["Thriller", "Sci-Fi"],
            runtime: 126,
            rating: 8.1,
            resumeFraction: 0
        ),
        .init(
            id: "ember",
            title: "Ember Court",
            subtitle: "Mystery",
            overview: "A retired detective is drawn back when a cold case reappears in a mountain town festival.",
            year: 2022,
            genres: ["Mystery", "Crime"],
            runtime: 111,
            rating: 7.5,
            resumeFraction: 0.62
        ),
        .init(
            id: "glass",
            title: "Glass Season",
            subtitle: "Romance · Drama",
            overview: "A glassblower and a touring musician spend one winter rebuilding what they left unfinished.",
            year: 2021,
            genres: ["Romance", "Drama"],
            runtime: 98,
            rating: 6.9,
            resumeFraction: 0
        ),
        .init(
            id: "volt",
            title: "Volt Line",
            subtitle: "Action",
            overview: "Saboteurs hit the high-speed rail grid. One engineer has ninety minutes to keep the line alive.",
            year: 2024,
            genres: ["Action"],
            runtime: 109,
            rating: 7.0,
            resumeFraction: 0
        ),
    ]

    private static let seriesSpecs: [SeriesSpec] = [
        .init(
            id: "signal",
            title: "Deep Signal",
            overview: "A deep-space relay crew decodes a message that predates human radio by centuries.",
            year: 2023,
            genres: ["Sci-Fi", "Drama"],
            seasons: 3,
            rating: 8.4,
            unplayed: 6
        ),
        .init(
            id: "crown",
            title: "Crown & Canal",
            overview: "Political intrigue along a city of canals where every alliance has a tide.",
            year: 2022,
            genres: ["Drama", "History"],
            seasons: 2,
            rating: 7.9,
            unplayed: 3
        ),
        .init(
            id: "kitchen",
            title: "Late Kitchen",
            overview: "Chefs, critics, and regulars collide after midnight in a city that never closes.",
            year: 2024,
            genres: ["Comedy", "Drama"],
            seasons: 1,
            rating: 7.3,
            unplayed: 8
        ),
        .init(
            id: "ridge",
            title: "North Ridge",
            overview: "Park rangers protect a wilderness that keeps rewriting its own map.",
            year: 2021,
            genres: ["Adventure", "Mystery"],
            seasons: 4,
            rating: 8.0,
            unplayed: 2
        ),
    ]

    private struct RequestDiscoverSpec {
        let id: String
        let title: String
        let subtitle: String
        let kind: HayReelRequestMediaKind
        let year: Int
        let overview: String
        let genres: [String]
    }

    private static let requestDiscoverSpecs: [RequestDiscoverSpec] = [
        .init(
            id: "aurora",
            title: "Aurora Protocol",
            subtitle: "Sci-Fi · Thriller",
            kind: .movie,
            year: 2025,
            overview: "A polar research station intercepts a signal that rewrites every instrument overnight.",
            genres: ["Sci-Fi", "Thriller"]
        ),
        .init(
            id: "midnight-ferry",
            title: "Midnight Ferry",
            subtitle: "Drama",
            kind: .movie,
            year: 2024,
            overview: "Night crews on a city ferry ferry secrets between two neighborhoods that never meet by day.",
            genres: ["Drama"]
        ),
        .init(
            id: "iron-garden",
            title: "Iron Garden",
            subtitle: "Action",
            kind: .movie,
            year: 2023,
            overview: "A botanist and a smuggler race to protect a seed vault hidden under a contested border.",
            genres: ["Action", "Adventure"]
        ),
        .init(
            id: "cable-house",
            title: "Cable House",
            subtitle: "Mystery · Drama",
            kind: .series,
            year: 2024,
            overview: "Operators of an aging undersea cable station decode messages meant for someone else.",
            genres: ["Mystery", "Drama"]
        ),
        .init(
            id: "second-shift",
            title: "Second Shift",
            subtitle: "Comedy",
            kind: .series,
            year: 2025,
            overview: "Hospital night staff improvise their way through every crisis the day shift left behind.",
            genres: ["Comedy"]
        ),
        .init(
            id: "red-basin",
            title: "Red Basin",
            subtitle: "Western · Crime",
            kind: .series,
            year: 2022,
            overview: "A desert county sheriff maps a crime wave that follows the same dry riverbed each season.",
            genres: ["Western", "Crime"]
        ),
    ]

    private struct AudiobookSpec {
        let id: String
        let title: String
        let author: String
        let narrator: String
        let overview: String
        let year: Int
        let genres: [String]
        let chapterTitles: [String]
        let chapterMinutes: [Int]
        /// Zero-based chapter index with resume progress, or nil for unstarted.
        let resumeChapterIndex: Int?
        let resumeSeconds: TimeInterval
    }

    private struct PodcastShowSpec {
        let id: String
        let title: String
        let publisher: String
        let overview: String
        let genres: [String]
        let episodeCount: Int
        let episodePrefix: String
        let episodeSubtitle: String
        let episodeMinutes: Int
    }

    private static let audiobookSpecs: [AudiobookSpec] = [
        .init(
            id: "midnight-atlas",
            title: "Midnight Atlas",
            author: "Elena Voss",
            narrator: "Marcus Hale",
            overview: "A cartographer inherits a book of maps that redraw themselves every night.",
            year: 2024,
            genres: ["Fantasy", "Mystery"],
            chapterTitles: ["The First Fold", "River of Ink", "False North", "The Quiet Key", "Last Contour"],
            chapterMinutes: [42, 38, 45, 40, 36],
            resumeChapterIndex: 1,
            resumeSeconds: 18 * 60
        ),
        .init(
            id: "signal-room",
            title: "The Signal Room",
            author: "Jonah Pierce",
            narrator: "Ava Quinn",
            overview: "Operators at a Cold War listening post hear a message meant for tomorrow.",
            year: 2023,
            genres: ["Thriller", "History"],
            chapterTitles: ["Headphones On", "Static Protocol", "Name Without Face", "Tape 17", "Clear Channel"],
            chapterMinutes: [35, 41, 39, 44, 33],
            resumeChapterIndex: nil,
            resumeSeconds: 0
        ),
        .init(
            id: "glass-harbor",
            title: "Glass Harbor",
            author: "Mira Chen",
            narrator: "Devon Blake",
            overview: "A coastal town rebuilds after a storm that left every window intact and every door open.",
            year: 2022,
            genres: ["Literary", "Drama"],
            chapterTitles: ["High Tide", "Broken Pier", "Letters in Salt", "The Lighthouse Keeper", "Homecoming"],
            chapterMinutes: [30, 34, 37, 32, 29],
            resumeChapterIndex: 3,
            resumeSeconds: 8 * 60
        ),
        .init(
            id: "orbit-notes",
            title: "Orbit Notes",
            author: "Dr. Samir Okonkwo",
            narrator: "Priya Nair",
            overview: "Field notes from a year aboard a research station that orbits a silent moon.",
            year: 2025,
            genres: ["Science", "Memoir"],
            chapterTitles: ["Launch Window", "Day 47", "Silent Side", "Supply Drift", "Reentry Brief"],
            chapterMinutes: [28, 31, 33, 36, 27],
            resumeChapterIndex: nil,
            resumeSeconds: 0
        ),
    ]

    private static let podcastShowSpecs: [PodcastShowSpec] = [
        .init(
            id: "after-dark-grid",
            title: "After Dark Grid",
            publisher: "Northline Audio",
            overview: "Night-shift stories from the people who keep cities running after midnight.",
            genres: ["Society", "Stories"],
            episodeCount: 5,
            episodePrefix: "Night Shift",
            episodeSubtitle: "Living-room listen",
            episodeMinutes: 48
        ),
        .init(
            id: "scoreline",
            title: "Scoreline Daily",
            publisher: "HayReel Sports Desk",
            overview: "Quick-hit analysis of tonight's games, trades, and injury reports.",
            genres: ["Sports"],
            episodeCount: 4,
            episodePrefix: "Daily Brief",
            episodeSubtitle: "Sports desk",
            episodeMinutes: 22
        ),
        .init(
            id: "reel-notes",
            title: "Reel Notes",
            publisher: "Cubbie House",
            overview: "Directors, editors, and composers break down the cuts you felt but could not name.",
            genres: ["Film", "Culture"],
            episodeCount: 4,
            episodePrefix: "Cut Room",
            episodeSubtitle: "Film culture",
            episodeMinutes: 55
        ),
    ]

    private static let accents = ["#C7A0E8", "#8F6BB5", "#E08AA0", "#6B8FCE", "#A0D4C7", "#E0C56B"]

    private static func accent(at index: Int) -> String {
        accents[index % accents.count]
    }

    /// Jellyfin-style ticks: 10,000,000 per second.
    private static func ticks(fraction: Double, runtimeMinutes: Int) -> Int64 {
        guard fraction > 0, fraction < 0.95, runtimeMinutes > 0 else { return 0 }
        let seconds = Double(runtimeMinutes) * 60.0 * fraction
        return Int64(seconds * 10_000_000)
    }
}
