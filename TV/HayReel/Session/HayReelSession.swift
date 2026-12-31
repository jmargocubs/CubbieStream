import Foundation
import MediaPlayer
import Observation

enum HayReelTab: String, CaseIterable, Identifiable {
    case home, liveTV, sports, library, listen, requests, together, downloads, notifications, settings

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "Home"
        case .liveTV: "Live TV"
        case .sports: "Sports"
        case .library: "Library"
        case .listen: "Listen"
        case .requests: "Requests"
        case .together: "Together"
        case .downloads: "Downloads"
        case .notifications: "Alerts"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house.fill"
        case .liveTV: "tv"
        case .sports: "sportscourt.fill"
        case .library: "square.stack.fill"
        case .listen: "headphones"
        case .requests: "plus.bubble.fill"
        case .together: "person.3.fill"
        case .downloads: "arrow.down.circle.fill"
        case .notifications: "bell.fill"
        case .settings: "gearshape.fill"
        }
    }
}

enum HayReelPlaybackRoute: Equatable, Identifiable {
    case live(channelID: String)
    case sports(eventID: String, channelID: String)
    case library(itemID: String)
    case audio(id: String)

    var id: String {
        switch self {
        case .live(let channelID): "live|\(channelID)"
        case .sports(let eventID, let channelID): "sports|\(eventID)|\(channelID)"
        case .library(let itemID): "library|\(itemID)"
        case .audio(let id): "audio|\(id)"
        }
    }

    var supportsChannelZap: Bool {
        switch self {
        case .live, .sports: true
        case .library, .audio: false
        }
    }
}

/// Focus destination for the Sports hub detail surface (guide event or feed game).
enum HayReelSportsDetailRoute: Equatable, Identifiable {
    case guide(eventID: String)
    case feed(gameID: String)

    var id: String {
        switch self {
        case .guide(let eventID): "guide|\(eventID)"
        case .feed(let gameID): "feed|\(gameID)"
        }
    }
}

/// Focus destination for the Sports manual IPTV channel picker (unverified stream).
enum HayReelSportsManualPickerRoute: Equatable, Identifiable {
    case guide(eventID: String)
    case feed(gameID: String)

    var id: String {
        switch self {
        case .guide(let eventID): "manual-guide|\(eventID)"
        case .feed(let gameID): "manual-feed|\(gameID)"
        }
    }
}

/// Focus destination for Library title / collection detail.
enum HayReelLibraryDetailRoute: Equatable, Identifiable {
    case item(id: String)
    case collection(id: String)

    var id: String {
        switch self {
        case .item(let id): "item|\(id)"
        case .collection(let id): "collection|\(id)"
        }
    }
}

/// Focus destination for a Watch Together lobby.
struct HayReelWatchPartyRoute: Equatable, Identifiable {
    let id: String
}

/// Focus destination for Listen (audiobook / podcast show) detail.
enum HayReelAudioDetailRoute: Equatable, Identifiable {
    case audiobook(id: String)
    case podcastShow(id: String)

    var id: String {
        switch self {
        case .audiobook(let id): "audiobook|\(id)"
        case .podcastShow(let id): "podcast|\(id)"
        }
    }
}

/// tvOS shell session. Owns presentation state and currently drives Live TV (classic
/// Home/Guide/Favorites/Channels/Search modes + Now-row polish + failed-tune recovery +
/// sticky NOW PLAYING while browsing + in-player Details/Game/Guide) / Sports
/// (Live Now diagnostics board + ranked evidence + failover + manual pick + score refresh) /
/// Library / Listen / Requests / Downloads / Watch Together / Notifications from the shared
/// Domain and Sports catalog types.
/// Full provider wiring lands in a later round once the adapter stack is compiled into this target.
@MainActor
@Observable
final class HayReelSession {
    var selectedTab: HayReelTab = .home
    /// Active playback route (live may stay set while minimized to browse).
    var playback: HayReelPlaybackRoute?
    /// Fullscreen watch cover vs mini browse-while-live (sticky NOW PLAYING).
    private(set) var livePresentation: PlaybackPresentation = .inactive
    /// Survives channel zap / retune while the full-screen player cover stays up.
    var liveWatchChromeTab: HayReelLiveWatchChromeTab = .player
    var sportsDetail: HayReelSportsDetailRoute?
    /// Unverified IPTV channel search for a live Sports matchup.
    var sportsManualPicker: HayReelSportsManualPickerRoute?
    var libraryDetail: HayReelLibraryDetailRoute?
    var watchPartyDetail: HayReelWatchPartyRoute?
    var audioDetail: HayReelAudioDetailRoute?

    /// Shared AetherEngine host so channel zap and library play reuse one engine.
    let player = HayReelPlayerController()

    private(set) var channels: [IPTVChannel] = []
    private(set) var programsByChannelID: [String: [EPGProgram]] = [:]
    private(set) var favoriteChannelIDs: Set<String> = []
    private(set) var recentChannelIDs: [String] = []
    /// Classic last-channel / swap partner (the channel Last returns to).
    private(set) var lastChannelID: String?
    /// Ordered Sports matchup keys (`feed|…` / `guide|…`) for the Recently Watched rail.
    private(set) var recentSportsMatchKeys: [String] = []
    /// Classic Live TV destinations (Home / Guide / Favorites / Channels / Search).
    private(set) var liveTVMode: LiveTVMode = .home
    private(set) var guideCategory: String?
    private(set) var guideFavoritesOnly = false
    /// When true, guide rows are restricted to recently watched channels (recents order).
    private(set) var guideRecentsOnly = false
    private(set) var guideQuery = ""
    /// Dedicated Search-mode query (channel + programme), independent of guide filters.
    private(set) var liveSearchQuery = ""
    /// Bumped when Home / header asks the guide to jump to now (and optionally a channel).
    private(set) var guideJumpSerial = 0
    private(set) var guideJumpChannelID: String?
    @ObservationIgnored private var channelSearchDocuments: [IPTVChannelSearchDocument] = []
    private(set) var sportsEvents: [SportsEvent] = []
    private(set) var feedGames: [SportsFeedGame] = []
    private(set) var feedLoading = false
    /// True when the last scoreboard refresh failed and no fresh games replaced it.
    private(set) var feedStale = false
    private(set) var feedError: String?
    /// Last successful (or retained) Sports feed load used to throttle in-player refresh.
    @ObservationIgnored private var lastSportsFeedRefreshAt: Date?
    private(set) var selectedLeague: SportsLeague?
    private(set) var selectedSoccerKey = "eng.1"
    /// Local calendar day used for Sports scoreboard / schedule browsing.
    private(set) var selectedSportsDay = Calendar.current.startOfDay(for: .now)
    private(set) var favoriteLeagues: Set<String> = []
    private(set) var favoriteTeams: Set<String> = []
    private(set) var standings: SportsStandings?
    private(set) var standingsLoading = false
    private(set) var standingsStale = false
    private(set) var standingsError: String?
    private(set) var leagueNews: [SportsFeedDetail.Article] = []
    private(set) var leagueNewsLoading = false
    private(set) var leagueNewsStale = false
    private(set) var leagueNewsError: String?
    /// ESPN/Sleeper game summary for the open Sports detail (stats, box, news).
    private(set) var sportsGameDetail: SportsFeedDetail?
    private(set) var sportsGameDetailLoading = false
    private(set) var sportsGameDetailStale = false
    private(set) var sportsGameDetailError: String?
    /// Sticky sports watch chrome for the hub after full-screen playback dismisses.
    private(set) var pinnedSportsWatch: (title: String, detail: String, league: String, channelID: String, eventID: String?)?
    /// Ranked Live TV / Sports streams for startup failover (best / selected first).
    private(set) var liveFailoverQueue: [IPTVChannel] = []
    private(set) var liveFailoverEnabled = false
    /// Shown while auto-advancing to the next ranked stream after a failed start.
    private(set) var liveFailoverNote: String?
    /// Last live tune notice for Guide / Channels Retry · Try next · Dismiss banner.
    private(set) var liveTuneNotice: HayReelLiveTVPresentation.TuneNotice?
    /// Channel that owns `liveTuneNotice` (Retry retunes this id).
    private(set) var liveTuneFailedChannelID: String?
    /// EPG window for the active live channel — player chrome / system Now Playing read this.
    private(set) var liveProgramSurface: HayReelLiveTVPresentation.ProgramSurface?

    private(set) var movies: [MediaItem] = []
    private(set) var series: [MediaItem] = []
    private(set) var episodes: [MediaItem] = []
    private(set) var collections: [MediaCollection] = []
    private(set) var favoriteLibraryIDs: Set<String> = []
    private(set) var collectionMembersByID: [String: [String]] = [:]

    private(set) var audiobooks: [HayReelAudiobook] = []
    private(set) var podcastShows: [HayReelPodcastShow] = []
    private(set) var podcastEpisodes: [HayReelPodcastEpisode] = []
    private(set) var favoriteAudiobookIDs: Set<String> = []
    private(set) var favoritePodcastShowIDs: Set<String> = []

    private(set) var downloads: [HayReelDownloadItem] = []
    private(set) var mediaRequests: [HayReelMediaRequest] = []
    private(set) var requestDiscoverCatalog: [HayReelRequestableTitle] = []
    private(set) var watchParties: [HayReelWatchParty] = []
    private(set) var activeWatchPartyID: String?

    private(set) var notifications: [HayReelNotificationItem] = []
    private(set) var notificationPreferences = HayReelNotificationPreferences.default

    private(set) var usingPreviewCatalog = true
    private(set) var lastRefreshed: Date?
    private(set) var topShelfSnapshot = HayReelTopShelfStore.loadOrEmpty()
    private(set) var topShelfPublished = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let feed = SportsFeedClient()
    @ObservationIgnored private var feedGeneration = 0
    @ObservationIgnored private var standingsGeneration = 0
    @ObservationIgnored private var standingsScope: String?
    @ObservationIgnored private var leagueNewsGeneration = 0
    @ObservationIgnored private var leagueNewsScope: String?
    @ObservationIgnored private var sportsGameDetailGeneration = 0
    @ObservationIgnored private var sportsFeedRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var downloadPumpTask: Task<Void, Never>?
    @ObservationIgnored private var requestPumpTask: Task<Void, Never>?

    private static let favoritesKey = "hayreel.tv.favorites"
    private static let recentsKey = "hayreel.tv.recents"
    private static let lastChannelKey = "hayreel.tv.lastChannel"
    private static let recentSportsKey = "hayreel.tv.sports.recentMatches"
    private static let leaguesKey = "hayreel.tv.sports.leagues"
    private static let teamsKey = "hayreel.tv.sports.teams"
    private static let soccerKey = "hayreel.tv.sports.soccer"
    private static let libraryFavoritesKey = "hayreel.tv.library.favorites"
    private static let maxConcurrentDownloads = 2
    private static let maxRecentWatchParties = 12
    private static let maxMediaRequests = 40

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favoriteChannelIDs = Set(defaults.stringArray(forKey: Self.favoritesKey) ?? [])
        recentChannelIDs = defaults.stringArray(forKey: Self.recentsKey) ?? []
        lastChannelID = defaults.string(forKey: Self.lastChannelKey)
        recentSportsMatchKeys = defaults.stringArray(forKey: Self.recentSportsKey) ?? []
        favoriteLeagues = Set(defaults.stringArray(forKey: Self.leaguesKey) ?? [])
        favoriteTeams = Set(defaults.stringArray(forKey: Self.teamsKey) ?? [])
        if let savedSoccer = defaults.string(forKey: Self.soccerKey),
           SportsSoccerRegistry.verified.contains(where: { $0.key == savedSoccer }) {
            selectedSoccerKey = savedSoccer
        }
        favoriteLibraryIDs = Set(defaults.stringArray(forKey: Self.libraryFavoritesKey) ?? [])
        favoriteAudiobookIDs = Set(defaults.stringArray(forKey: HayReelAudioProgressStore.favoriteBooksKey) ?? [])
        favoritePodcastShowIDs = Set(defaults.stringArray(forKey: HayReelAudioProgressStore.favoriteShowsKey) ?? [])
        downloads = HayReelDownloadStore.load(from: defaults)
        mediaRequests = HayReelRequestStore.load(from: defaults)
        watchParties = HayReelWatchTogetherStore.loadParties(from: defaults)
        activeWatchPartyID = HayReelWatchTogetherStore.loadActivePartyID(from: defaults)
        notifications = HayReelNotificationStore.loadItems(from: defaults)
        notificationPreferences = HayReelNotificationStore.loadPreferences(from: defaults)
        loadPreviewCatalog()
        seedPreviewDownloadsIfNeeded()
        seedPreviewRequestsIfNeeded()
        seedPreviewWatchPartyIfNeeded()
        seedPreviewNotificationsIfNeeded()
        refreshDerivedNotifications()
        publishTopShelf()
        ensureDownloadPumpRunning()
        ensureRequestPumpRunning()
    }

    var categories: [IPTVCategory] {
        IPTVGuideCatalog(channels: channels, providerID: channels.first?.providerID).categories
    }

    var visibleChannels: [IPTVChannel] {
        let catalog = IPTVGuideCatalog(channels: channels, providerID: channels.first?.providerID)
        var rows = catalog.rows(
            category: guideCategory,
            favoritesOnly: guideFavoritesOnly,
            favoriteIDs: favoriteChannelIDs
        )
        if guideRecentsOnly {
            rows = HayReelLiveTVPresentation.guideRecentsOnlyChannels(
                orderedIDs: recentChannelIDs,
                from: rows
            )
        }
        let query = guideQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return rows }
        return rows.filter { channel in
            channel.name.localizedCaseInsensitiveContains(query)
                || (channel.number?.localizedCaseInsensitiveContains(query) ?? false)
                || channel.category.localizedCaseInsensitiveContains(query)
        }
    }

    /// Sports hub NOW WATCHING / continue strip (active playback or last sports tune).
    var nowWatchingSports: (title: String, detail: String, league: String?, channelID: String?, eventID: String?, isLive: Bool)? {
        if case .sports(let eventID, let channelID) = playback {
            if let event = sportsEvent(id: eventID) {
                let channel = channel(id: channelID)?.name ?? "Live"
                return (event.title, "\(event.league.rawValue) · \(channel)", event.league.rawValue, channelID, eventID, true)
            }
        }
        if case .live(let channelID) = playback, let channel = channel(id: channelID),
           let program = currentProgram(for: channel),
           let parsed = SportsHubCatalog.parse(program.title, channel: channel) {
            let title = "\(parsed.away) vs \(parsed.home)"
            return (title, "\(parsed.league.rawValue) · \(channel.name)", parsed.league.rawValue, channelID, nil, true)
        }
        if let pinned = pinnedSportsWatch {
            return (pinned.title, pinned.detail, pinned.league, pinned.channelID, pinned.eventID, false)
        }
        return nil
    }

    /// Other live feed games in the same league as the current sports watch context.
    var sameLeagueLiveGames: [SportsFeedGame] {
        guard let league = activeSportsWatchLeague else { return [] }
        return SportsHubPresentation.sameLeagueLiveGames(
            from: feedGames,
            league: league,
            excludingID: activeSportsWatchGame?.id ?? nowWatchingSports?.eventID
        )
    }

    /// Route driving the fullscreen watch cover (nil while minimized or idle).
    var presentedWatchRoute: HayReelPlaybackRoute? {
        livePresentation == .fullscreen ? playback : nil
    }

    /// Sticky NOW PLAYING strip while browsing Live TV with a minimized live session.
    var showsLiveNowPlayingStrip: Bool {
        HayReelLiveTVPresentation.showsNowPlayingStrip(
            presentation: livePresentation,
            hasLiveChannel: playback?.supportsChannelZap == true,
            watchCoverPresented: livePresentation == .fullscreen
        )
    }

    /// Live channel currently owned by a mini / fullscreen live session.
    var activeLiveChannel: IPTVChannel? {
        guard let playback else { return nil }
        switch playback {
        case .live(let channelID), .sports(_, let channelID):
            return channel(id: channelID)
        case .library, .audio:
            return nil
        }
    }

    /// Programs for the active live channel via the dedicated surface (empty when mismatched / idle).
    func liveSurfacePrograms(for channel: IPTVChannel) -> [EPGProgram] {
        liveProgramSurface?.programs(for: channel) ?? []
    }

    /// ON NOW listing from the program surface when it matches `channel`.
    func liveSurfaceCurrentProgram(for channel: IPTVChannel, at date: Date = .now) -> EPGProgram? {
        liveSurfacePrograms(for: channel).first { $0.isCurrent(at: date) }
    }

    /// Whether the in-player chrome should expose the Sports Game tab.
    var showsSportsWatchChrome: Bool {
        let hasSportsRoute: Bool = {
            if case .sports = playback { return true }
            return false
        }()
        let hasLiveParse: Bool = {
            guard case .live(let channelID) = playback,
                  let channel = channel(id: channelID),
                  let program = currentProgram(for: channel)
            else { return false }
            return SportsHubCatalog.parse(program.title, channel: channel) != nil
        }()
        return SportsHubPresentation.showsInPlayerGameChrome(
            hasSportsPlaybackRoute: hasSportsRoute,
            hasLiveProgramSportsParse: hasLiveParse,
            hasPinnedSportsWatch: pinnedSportsWatch != nil && playback?.supportsChannelZap == true
        )
    }

    /// League for the active sports watch context (route, live parse, or pin).
    var activeSportsWatchLeague: SportsLeague? {
        if let name = nowWatchingSports?.league {
            return SportsLeague(rawValue: name)
        }
        return nil
    }

    /// Scoreboard game driving in-player Game chrome, when resolvable.
    var activeSportsWatchGame: SportsFeedGame? {
        let watching = nowWatchingSports
        if let eventID = watching?.eventID, let game = feedGame(id: eventID) {
            return game
        }
        var league = watching?.league.flatMap(SportsLeague.init(rawValue:))
        var away: String?
        var home: String?
        if let eventID = watching?.eventID, let event = sportsEvent(id: eventID) {
            league = event.league
            away = event.away
            home = event.home
        } else if case .live(let channelID) = playback,
                  let channel = channel(id: channelID),
                  let program = currentProgram(for: channel),
                  let parsed = SportsHubCatalog.parse(program.title, channel: channel) {
            league = parsed.league
            away = parsed.away
            home = parsed.home
        }
        return SportsHubPresentation.resolveActiveFeedGame(
            eventID: watching?.eventID,
            league: league,
            away: away,
            home: home,
            feedGames: feedGames
        )
    }

    func clearPinnedSportsWatch() {
        pinnedSportsWatch = nil
    }

    private func pinSportsWatch(title: String, detail: String, league: SportsLeague, channelID: String, eventID: String?) {
        pinnedSportsWatch = (title, detail, league.rawValue, channelID, eventID)
    }

    var favoriteChannels: [IPTVChannel] {
        IPTVGuideCatalog(channels: channels, providerID: channels.first?.providerID)
            .favorites(for: favoriteChannelIDs)
    }

    var recentChannels: [IPTVChannel] {
        let catalog = IPTVGuideCatalog(channels: channels, providerID: channels.first?.providerID)
        return catalog.channels(for: recentChannelIDs)
    }

    /// Bounded Live TV Home rails (continue / recents / favorites / Up Next) over shared EPG helpers.
    /// Featured hero cards for Live TV Home (recents first, then favorites).
    func liveTVFeaturedHeroCards(now: Date = .now) -> [HayReelLiveTVPresentation.FeaturedHeroCard] {
        HayReelLiveTVPresentation.featuredHeroCards(
            recents: recentChannels,
            favorites: favoriteChannels,
            programs: { programs(for: $0) },
            now: now,
            isPlayable: { $0.streamURL != nil }
        )
    }

    /// In-player Sports score bug for the active watch context, when resolvable.
    var sportsScoreBug: SportsHubPresentation.ScoreBug? {
        SportsHubPresentation.scoreBug(for: activeSportsWatchGame)
    }

    func liveTVHomeSections(now: Date = .now) -> IPTVHomeSections {
        IPTVHomeSections.build(
            providerID: channels.first?.providerID,
            recents: recentChannels,
            favorites: favoriteChannels,
            now: now
        ) { channel in
            programs(for: channel)
        }
    }

    var liveTVUpNext: [IPTVHomeUpNext] {
        liveTVHomeSections().upNext
    }

    var sportsDayOptions: [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        return (-1...2).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    var isSportsDayToday: Bool {
        Calendar.current.isDateInToday(selectedSportsDay)
    }

    var liveSportsEvents: [SportsEvent] {
        sportsEvents.filter { $0.isLive(at: .now) }
    }

    var upcomingSportsEvents: [SportsEvent] {
        let now = Date.now
        return sportsEvents.filter { $0.start > now }.prefix(40).map { $0 }
    }

    var visibleFeedGames: [SportsFeedGame] {
        guard let selectedLeague else { return feedGames }
        return feedGames.filter { $0.league == selectedLeague }
    }

    /// Feed games involving favorited teams (Home / Sports "My Teams").
    var myTeamsGames: [SportsFeedGame] {
        feedGames.filter { game in
            isFavoriteTeam(game.away, league: game.league)
                || isFavoriteTeam(game.home, league: game.league)
        }
    }

    /// Feed games in favorited leagues (Home / Sports "My Leagues").
    var myLeaguesGames: [SportsFeedGame] {
        feedGames.filter { favoriteLeagues.contains($0.league.rawValue) }
    }

    var myTeamsEvents: [SportsEvent] {
        sportsEvents.filter { event in
            isFavoriteTeam(event.away, league: event.league)
                || isFavoriteTeam(event.home, league: event.league)
        }
    }

    var myLeaguesEvents: [SportsEvent] {
        sportsEvents.filter { favoriteLeagues.contains($0.league.rawValue) }
    }

    var continueWatching: [MediaItem] {
        (movies + episodes)
            .filter { $0.resumePositionTicks > 0 && !$0.isPlayed }
            .sorted { $0.resumePositionTicks > $1.resumePositionTicks }
    }

    var favoriteLibraryItems: [MediaItem] {
        libraryItems.filter { favoriteLibraryIDs.contains($0.id) }
    }

    var favoriteMovies: [MediaItem] {
        favoriteLibraryItems.filter { $0.kind == .movie }
    }

    var favoriteSeries: [MediaItem] {
        favoriteLibraryItems.filter { $0.kind == .series }
    }

    var recentlyAddedMovies: [MediaItem] {
        movies.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
    }

    var recentlyAddedSeries: [MediaItem] {
        series.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
    }

    var readyDownloads: [HayReelDownloadItem] {
        downloads.filter { $0.status == .ready }
    }

    var activeDownloads: [HayReelDownloadItem] {
        downloads.filter { $0.status == .downloading || $0.status == .queued }
    }

    var downloadStorageLabel: String {
        let bytes = downloads
            .filter { $0.status == .ready || $0.status == .downloading }
            .reduce(Int64(0)) { partial, item in
                partial + Int64(Double(item.estimatedBytes) * min(max(item.progress, 0), 1))
            }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: bytes)
    }

    var activeWatchParty: HayReelWatchParty? {
        guard let activeWatchPartyID else { return nil }
        return watchParties.first { $0.id == activeWatchPartyID && $0.isActive }
    }

    var recentWatchParties: [HayReelWatchParty] {
        watchParties.sorted { $0.updatedAt > $1.updatedAt }
    }

    var activeWatchParties: [HayReelWatchParty] {
        watchParties.filter(\.isActive).sorted { $0.updatedAt > $1.updatedAt }
    }

    var openMediaRequests: [HayReelMediaRequest] {
        mediaRequests.filter(\.status.isOpen).sorted { $0.updatedAt > $1.updatedAt }
    }

    var availableMediaRequests: [HayReelMediaRequest] {
        mediaRequests.filter { $0.status == .available }.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Discover titles not already requested (open or available) and not already in the library.
    var requestDiscoverTitles: [HayReelRequestableTitle] {
        let requestedIDs = Set(mediaRequests.compactMap { request -> String? in
            switch request.status {
            case .cancelled: return nil
            default: return request.catalogID
            }
        })
        let libraryTitles = Set(libraryItems.map { $0.title.lowercased() })
        return requestDiscoverCatalog.filter { title in
            !requestedIDs.contains(title.id) && !libraryTitles.contains(title.title.lowercased())
        }
    }

    var favoriteAudiobooks: [HayReelAudiobook] {
        audiobooks.filter { favoriteAudiobookIDs.contains($0.id) }
    }

    var favoritePodcastShows: [HayReelPodcastShow] {
        podcastShows.filter { favoritePodcastShowIDs.contains($0.id) }
    }

    var latestPodcastEpisodes: [HayReelPodcastEpisode] {
        podcastEpisodes.sorted { $0.publishedAt > $1.publishedAt }
    }

    /// In-progress audiobooks and podcast episodes for Home / Listen / Top Shelf.
    var continueListening: [HayReelAudioPlayable] {
        var items: [HayReelAudioPlayable] = []
        for book in audiobooks where book.hasProgress {
            guard let chapter = book.currentChapter else { continue }
            items.append(
                HayReelAudioPlayable(
                    id: "\(book.id)|\(chapter.id)",
                    source: .audiobookChapter(bookID: book.id, chapterID: chapter.id),
                    title: book.title,
                    subtitle: "\(book.author) · \(chapter.title)",
                    accent: book.accent,
                    kind: .audiobook,
                    progressFraction: book.progressFraction,
                    durationLabel: book.durationLabel
                )
            )
        }
        for episode in podcastEpisodes where episode.hasProgress {
            items.append(
                HayReelAudioPlayable(
                    id: episode.id,
                    source: .podcastEpisode(episodeID: episode.id),
                    title: episode.title,
                    subtitle: episode.showTitle,
                    accent: episode.accent,
                    kind: .podcastEpisode,
                    progressFraction: episode.progressFraction,
                    durationLabel: episode.durationLabel
                )
            )
        }
        return items.sorted { $0.progressFraction > $1.progressFraction }
    }

    var unreadNotifications: [HayReelNotificationItem] {
        notifications.filter { !$0.isRead }
    }

    private var libraryItems: [MediaItem] {
        movies + series + episodes
    }

    func sportsEvent(id: String) -> SportsEvent? {
        sportsEvents.first { $0.id == id }
    }

    func feedGame(id: String) -> SportsFeedGame? {
        feedGames.first { $0.id == id }
    }

    func libraryItem(id: String) -> MediaItem? {
        libraryItems.first { $0.id == id }
    }

    func collection(id: String) -> MediaCollection? {
        collections.first { $0.id == id }
    }

    func collectionMembers(id: String) -> [MediaItem] {
        let ids = collectionMembersByID[id] ?? []
        return ids.compactMap { libraryItem(id: $0) }
    }

    func episodes(forSeriesID seriesID: String) -> [MediaItem] {
        episodes
            .filter { $0.seriesID == seriesID }
            .sorted {
                let lhs = ($0.seasonNumber ?? 0, $0.episodeNumber ?? 0)
                let rhs = ($1.seasonNumber ?? 0, $1.episodeNumber ?? 0)
                return lhs < rhs
            }
    }

    func programs(for channel: IPTVChannel) -> [EPGProgram] {
        let key = channel.guideID ?? channel.id
        return programsByChannelID[key]
            ?? programsByChannelID[channel.id]
            ?? []
    }

    func currentProgram(for channel: IPTVChannel, at date: Date = .now) -> EPGProgram? {
        programs(for: channel).first { $0.isCurrent(at: date) }
    }

    func loadPreviewCatalog(now: Date = .now) {
        let previewChannels = HayReelPreviewCatalog.channels(now: now)
        let previewPrograms = HayReelPreviewCatalog.programs(for: previewChannels, now: now)
        apply(channels: previewChannels, programs: previewPrograms, preview: true, now: now)
        seedPreviewLiveTVRailsIfNeeded(channels: previewChannels)
        applyLibrary(
            movies: HayReelPreviewCatalog.movies(),
            series: HayReelPreviewCatalog.series(),
            episodes: HayReelPreviewCatalog.episodes(),
            collections: HayReelPreviewCatalog.collections(),
            collectionMembers: Dictionary(
                uniqueKeysWithValues: HayReelPreviewCatalog.collections().map {
                    ($0.id, HayReelPreviewCatalog.collectionMemberIDs(for: $0.id))
                }
            )
        )
        applyAudioCatalog(
            audiobooks: HayReelPreviewCatalog.audiobooks(),
            podcastShows: HayReelPreviewCatalog.podcastShows(),
            podcastEpisodes: HayReelPreviewCatalog.podcastEpisodes(now: now)
        )
        requestDiscoverCatalog = HayReelPreviewCatalog.requestDiscoverTitles()
    }

    func applyAudioCatalog(
        audiobooks: [HayReelAudiobook],
        podcastShows: [HayReelPodcastShow],
        podcastEpisodes: [HayReelPodcastEpisode]
    ) {
        let bookProgress = HayReelAudioProgressStore.loadBookProgress(from: defaults)
        let episodeProgress = HayReelAudioProgressStore.loadEpisodeProgress(from: defaults)
        self.audiobooks = audiobooks.map { book in
            var next = book
            if let saved = bookProgress[book.id] {
                next.resumeChapterID = saved.resumeChapterID
                next.resumePositionSeconds = saved.resumePositionSeconds
                next.isFinished = saved.isFinished
            }
            return next
        }
        self.podcastShows = podcastShows
        self.podcastEpisodes = podcastEpisodes.map { episode in
            var next = episode
            if let saved = episodeProgress[episode.id] {
                next.resumePositionSeconds = saved.resumePositionSeconds
                next.isPlayed = saved.isPlayed
            }
            return next
        }
        publishTopShelf()
    }

    func apply(channels: [IPTVChannel], programs: [EPGProgram], preview: Bool, now: Date = .now) {
        self.channels = channels
        var grouped: [String: [EPGProgram]] = [:]
        for program in programs {
            grouped[program.channelID, default: []].append(program)
        }
        for key in grouped.keys {
            grouped[key]?.sort { $0.startDate < $1.startDate }
        }
        programsByChannelID = grouped
        channelSearchDocuments = IPTVChannelSearchEngine.build(channels: channels)
        usingPreviewCatalog = preview
        lastRefreshed = now
        let listings = channels.map {
            SportsListing(channel: $0, programs: self.programs(for: $0))
        }
        sportsEvents = SportsHubCatalog.events(from: listings, now: now)
        if preview {
            // Seed Live Now diagnostics immediately; network refresh merges real scores later.
            feedGames = HayReelPreviewCatalog.liveNowDemoGames(listings: listings, now: now)
            feedStale = false
            feedError = nil
            lastSportsFeedRefreshAt = now
        }
        syncLiveProgramSurface()
        publishTopShelf(now: now)
    }

    /// Rebuilds the active-channel EPG surface for fullscreen HUD / system Now Playing.
    func syncLiveProgramSurface() {
        guard let channel = activeLiveChannel else {
            updateLiveProgramSurface(nil)
            return
        }
        updateLiveProgramSurface(
            HayReelLiveTVPresentation.ProgramSurface(
                channel: channel,
                programs: programs(for: channel)
            )
        )
    }

    /// Pushes (or clears) the Live TV program surface and refreshes system Now Playing.
    func updateLiveProgramSurface(_ surface: HayReelLiveTVPresentation.ProgramSurface?) {
        guard let surface else {
            liveProgramSurface = nil
            publishSystemNowPlaying()
            return
        }
        guard let channel = activeLiveChannel, surface.matches(channel) else { return }
        liveProgramSurface = surface
        publishSystemNowPlaying()
    }

    /// Siri Remote / Control Center title prefers the ON NOW programme when known.
    func publishSystemNowPlaying() {
        guard let channel = activeLiveChannel else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }
        let programTitle = liveSurfaceCurrentProgram(for: channel)?.title
        let title = HayReelLiveTVPresentation.nowPlayingTitle(
            channelName: channel.name,
            programTitle: programTitle
        )
        let rate: Double = {
            switch player.phase {
            case .playing, .rebuffering: return 1
            default: return 0
            }
        }()
        let snapshot = NowPlayingSnapshot(
            title: title,
            duration: 0,
            position: 0,
            rate: rate,
            isLive: true
        )
        MPNowPlayingInfoCenter.default().nowPlayingInfo = NowPlayingInfoBuilder.dictionary(snapshot)
        MPNowPlayingInfoCenter.default().playbackState = rate > 0 ? .playing : .paused
    }

    func applyLibrary(
        movies: [MediaItem],
        series: [MediaItem],
        episodes: [MediaItem],
        collections: [MediaCollection],
        collectionMembers: [String: [String]]
    ) {
        self.movies = movies
        self.series = series
        self.episodes = episodes
        self.collections = collections
        collectionMembersByID = collectionMembers
        publishTopShelf()
    }

    func setGuideCategory(_ category: String?) {
        guideCategory = category
        if category != nil {
            guideFavoritesOnly = false
            guideRecentsOnly = false
        }
    }

    func setGuideFavoritesOnly(_ favoritesOnly: Bool) {
        guideFavoritesOnly = favoritesOnly
        if favoritesOnly {
            guideCategory = nil
            guideRecentsOnly = false
        }
    }

    func setGuideRecentsOnly(_ recentsOnly: Bool) {
        guideRecentsOnly = recentsOnly
        if recentsOnly {
            guideCategory = nil
            guideFavoritesOnly = false
        }
    }

    func setGuideQuery(_ query: String) {
        guideQuery = query
    }

    func setLiveSearchQuery(_ query: String) {
        liveSearchQuery = query
    }

    func clearGuideFilters() {
        guideCategory = nil
        guideFavoritesOnly = false
        guideRecentsOnly = false
        guideQuery = ""
    }

    func setLiveTVMode(_ mode: LiveTVMode) {
        liveTVMode = mode
        switch mode {
        case .favorites:
            setGuideRecentsOnly(false)
            setGuideFavoritesOnly(true)
            setGuideCategory(nil)
        case .guide:
            // Mode strip entry starts Guide unfiltered; in-guide chips may re-enable Favorites/Recents.
            setGuideFavoritesOnly(false)
            setGuideRecentsOnly(false)
        case .channels:
            setGuideFavoritesOnly(false)
            setGuideRecentsOnly(false)
        case .home, .search:
            break
        }
    }

    /// Opens Live TV into a classic mode. Guide jumps optionally center Now.
    func openLiveTV(
        mode: LiveTVMode = .guide,
        channelID: String? = nil,
        jumpToNow: Bool = true,
        category: String? = nil
    ) {
        selectedTab = .liveTV
        if let category {
            setGuideCategory(category)
            setGuideFavoritesOnly(false)
        } else if mode == .guide || mode == .channels {
            clearGuideFilters()
        }
        setLiveTVMode(mode)
        guard jumpToNow, mode == .guide else { return }
        requestGuideJumpToNow(channelID: channelID ?? recentChannelIDs.first)
    }

    /// Opens Live TV Guide, optionally clearing filters and asking the guide to jump to now.
    func openLiveTVGuide(channelID: String? = nil, jumpToNow: Bool = true) {
        openLiveTV(mode: .guide, channelID: channelID, jumpToNow: jumpToNow)
    }

    /// Indexed channel-name / category search over the loaded catalog.
    func searchLiveChannels(query: String, limit: Int = 40) -> [IPTVChannelSearchResult] {
        IPTVChannelSearchEngine.search(channelSearchDocuments, query: query, limit: limit)
    }

    /// Programme-title search over imported EPG for the next 24 hours (one hit per channel).
    func searchLivePrograms(query: String, now: Date = .now, limit: Int = 40) -> [LiveTVProgramMatch] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard needle.count >= 2, limit > 0 else { return [] }
        let end = now.addingTimeInterval(24 * 3600)
        var rows: [LiveTVProgramMatch] = []
        var titleCache: [String: Bool] = [:]
        for channel in channels {
            var best: EPGProgram?
            for program in programs(for: channel) where program.endDate > now && program.startDate < end {
                if let best, best.startDate <= program.startDate { continue }
                let match: Bool
                if let cached = titleCache[program.title] {
                    match = cached
                } else {
                    match = program.title.range(
                        of: needle,
                        options: [.caseInsensitive, .diacriticInsensitive]
                    ) != nil
                    if titleCache.count < 4096 {
                        titleCache[program.title] = match
                    }
                }
                if match { best = program }
            }
            if let best {
                rows.append(LiveTVProgramMatch(channel: channel, program: best))
            }
            if rows.count >= limit { break }
        }
        return rows
    }

    /// Nearby guide rows for the in-player Guide tab (current ± window).
    func watchGuideNeighbors(around channelID: String?, window: Int = 8) -> [IPTVChannel] {
        let catalog = IPTVGuideCatalog(channels: channels, providerID: channels.first?.providerID)
        let rows = catalog.rows(category: nil, favoritesOnly: false, favoriteIDs: favoriteChannelIDs)
        guard !rows.isEmpty else { return [] }
        guard let channelID,
              let index = rows.firstIndex(where: { $0.id == channelID })
        else {
            return Array(rows.prefix(max(1, window * 2 + 1)))
        }
        let lower = max(0, index - window)
        let upper = min(rows.count, index + window + 1)
        return Array(rows[lower..<upper])
    }

    func requestGuideJumpToNow(channelID: String? = nil) {
        guideJumpSerial += 1
        guideJumpChannelID = channelID
    }

    func consumeGuideJump() {
        guideJumpChannelID = nil
    }

    func toggleFavorite(_ channel: IPTVChannel) {
        if !favoriteChannelIDs.insert(channel.id).inserted {
            favoriteChannelIDs.remove(channel.id)
        }
        defaults.set(Array(favoriteChannelIDs).sorted(), forKey: Self.favoritesKey)
        publishTopShelf()
    }

    func isFavorite(_ channel: IPTVChannel) -> Bool {
        favoriteChannelIDs.contains(channel.id)
    }

    func recordRecent(_ channel: IPTVChannel) {
        var next = recentChannelIDs.filter { $0 != channel.id }
        next.insert(channel.id, at: 0)
        recentChannelIDs = Array(next.prefix(20))
        defaults.set(recentChannelIDs, forKey: Self.recentsKey)
        publishTopShelf()
    }

    /// Channel Last returns to (nil when unset or already on that channel).
    var lastChannel: IPTVChannel? {
        HayReelLiveTVPresentation.lastChannelPartner(
            currentID: activeLiveChannel?.id,
            partnerID: lastChannelID,
            in: channels
        )
    }

    var canSwapLastChannel: Bool { lastChannel != nil }

    private func rememberLastChannelPartner(beforeTuningTo channel: IPTVChannel) {
        let fromID = activeLiveChannel?.id
        guard let partnerID = HayReelLiveTVPresentation.lastChannelPartnerID(
            afterTuningFrom: fromID,
            to: channel.id
        ) else { return }
        lastChannelID = partnerID
        defaults.set(partnerID, forKey: Self.lastChannelKey)
    }

    /// Classic last-channel swap. Returns false when no partner is available.
    @discardableResult
    func swapToLastChannel(autoFailover: Bool = true) -> Bool {
        guard let partner = lastChannel else { return false }
        tune(to: partner, autoFailover: autoFailover)
        return true
    }

    func tune(to channel: IPTVChannel, autoFailover: Bool = true) {
        rememberLastChannelPartner(beforeTuningTo: channel)
        recordRecent(channel)
        clearLiveTuneNotice()
        let context = liveFailoverContext(for: channel)
        beginLiveFailover(
            selected: channel,
            queue: context,
            enabled: autoFailover && context.count > 1
        )
        presentWatch(.live(channelID: channel.id))
    }

    /// Resolve a channel-number buffer against the full catalog (exact, then unique prefix).
    func channel(matchingNumber digits: String) -> IPTVChannel? {
        HayReelLiveTVPresentation.matchChannelNumber(digits, in: channels).channel
    }

    /// Tune by channel number when the buffer resolves to a unique channel.
    @discardableResult
    func tuneByChannelNumber(_ digits: String, autoFailover: Bool = true) -> Bool {
        guard let channel = channel(matchingNumber: digits) else { return false }
        tune(to: channel, autoFailover: autoFailover)
        return true
    }

    func zap(offset: Int) {
        guard playback?.supportsChannelZap != false else { return }
        let channelID: String?
        switch playback {
        case .live(let id):
            channelID = id
        case .sports(_, let id):
            channelID = id
        case .library, .audio, nil:
            channelID = nil
        }
        // Zap walks the full catalog order so favorites-only guide filtering
        // does not strand the living-room remote on a one-channel list.
        let zapList = IPTVGuideCatalog(channels: channels, providerID: channels.first?.providerID)
            .rows(category: guideCategory, favoritesOnly: false, favoriteIDs: favoriteChannelIDs)
        guard let channelID,
              let index = zapList.firstIndex(where: { $0.id == channelID })
        else { return }
        let count = zapList.count
        guard count > 0 else { return }
        let next = (index + offset + count) % count
        // Manual zap keeps the route list for recovery without forcing a new sports queue.
        tune(to: zapList[next], autoFailover: true)
    }

    func openSportsDetail(event: SportsEvent) {
        rememberSportsMatch(guideEventID: event.id)
        clearSportsGameDetail()
        sportsDetail = .guide(eventID: event.id)
    }

    func openSportsDetail(game: SportsFeedGame) {
        rememberSportsMatch(feedGameID: game.id)
        clearSportsGameDetail()
        sportsDetail = .feed(gameID: game.id)
    }

    /// Living-room Recently Watched cards resolved against the current feed + guide catalogs.
    func sportsRecentlyWatchedCards(now: Date = .now) -> [SportsHubPresentation.RecentlyWatchedCard] {
        let guideEvents = liveSportsEvents + upcomingSportsEvents
        return SportsHubPresentation.recentlyWatchedCards(
            keys: recentSportsMatchKeys,
            feedGames: feedGames,
            guideEvents: guideEvents,
            now: now
        )
    }

    func openRecentlyWatchedCard(_ card: SportsHubPresentation.RecentlyWatchedCard) {
        switch card.kind {
        case .feed(let gameID):
            if let game = feedGame(id: gameID) {
                openSportsDetail(game: game)
            }
        case .guide(let eventID):
            if let event = sportsEvent(id: eventID) {
                openSportsDetail(event: event)
            }
        }
    }

    private func rememberSportsMatch(feedGameID: String) {
        let key = SportsHubPresentation.recentlyWatchedFeedKey(gameID: feedGameID)
        recentSportsMatchKeys = SportsHubPresentation.rememberingRecentlyWatchedKey(
            key, in: recentSportsMatchKeys)
        defaults.set(recentSportsMatchKeys, forKey: Self.recentSportsKey)
    }

    private func rememberSportsMatch(guideEventID: String) {
        let key = SportsHubPresentation.recentlyWatchedGuideKey(eventID: guideEventID)
        recentSportsMatchKeys = SportsHubPresentation.rememberingRecentlyWatchedKey(
            key, in: recentSportsMatchKeys)
        defaults.set(recentSportsMatchKeys, forKey: Self.recentSportsKey)
    }

    func dismissSportsDetail() {
        sportsDetail = nil
        clearSportsGameDetail()
    }

    func loadSportsGameDetail(for game: SportsFeedGame) async {
        sportsGameDetailGeneration += 1
        let generation = sportsGameDetailGeneration
        sportsGameDetail = nil
        sportsGameDetailError = nil
        sportsGameDetailLoading = true
        do {
            let result = try await feed.detail(for: game)
            guard generation == sportsGameDetailGeneration else { return }
            sportsGameDetail = result.0
            sportsGameDetailStale = result.1
        } catch {
            guard generation == sportsGameDetailGeneration else { return }
            sportsGameDetail = nil
            sportsGameDetailStale = false
            sportsGameDetailError = SportsHubPresentation.detailUnavailableMessage(for: game)
        }
        sportsGameDetailLoading = false
    }

    func clearSportsGameDetail() {
        sportsGameDetailGeneration += 1
        sportsGameDetail = nil
        sportsGameDetailError = nil
        sportsGameDetailLoading = false
        sportsGameDetailStale = false
    }

    /// Live matchups use the sports playback route; otherwise tune the channel as Live TV.
    /// Ranked event streams fail over automatically when startup fails.
    func watchSports(
        event: SportsEvent,
        channel: IPTVChannel,
        autoFailover: Bool = true,
        recordMatch: Bool = true
    ) {
        if recordMatch {
            rememberSportsMatch(guideEventID: event.id)
        }
        rememberLastChannelPartner(beforeTuningTo: channel)
        recordRecent(channel)
        sportsDetail = nil
        sportsManualPicker = nil
        pinSportsWatch(
            title: event.title,
            detail: "\(event.league.rawValue) · \(channel.name)",
            league: event.league,
            channelID: channel.id,
            eventID: event.id
        )
        let ordered = rankedSportsChannels(selected: channel, from: event.channels)
        beginLiveFailover(selected: channel, queue: ordered, enabled: autoFailover && ordered.count > 1)
        clearLiveTuneNotice()
        if SportsWatchPlan(channel: channel, event: event) != nil {
            presentWatch(.sports(eventID: event.id, channelID: channel.id))
        } else {
            presentWatch(.live(channelID: channel.id))
        }
    }

    func watchSports(game: SportsFeedGame, channel: IPTVChannel, autoFailover: Bool = true) {
        rememberSportsMatch(feedGameID: game.id)
        if let event = game.watchEvent() {
            // Prefer scored candidates when present so failover walks confidence order.
            let orderedChannels: [IPTVChannel]
            if game.streamCandidates.isEmpty {
                orderedChannels = event.channels
            } else {
                orderedChannels = game.streamCandidates.map(\.channel)
            }
            let orderedEvent = SportsEvent(
                id: event.id, league: event.league, title: event.title,
                away: event.away, home: event.home, start: event.start, end: event.end,
                channels: rankedSportsChannels(selected: channel, from: orderedChannels)
            )
            watchSports(
                event: orderedEvent,
                channel: channel,
                autoFailover: autoFailover,
                recordMatch: false
            )
            return
        }
        rememberLastChannelPartner(beforeTuningTo: channel)
        recordRecent(channel)
        sportsDetail = nil
        sportsManualPicker = nil
        pinSportsWatch(
            title: game.title,
            detail: "\(game.league.rawValue) · \(channel.name)",
            league: game.league,
            channelID: channel.id,
            eventID: game.id
        )
        let ordered = rankedSportsChannels(
            selected: channel,
            from: game.streamCandidates.isEmpty ? game.channels : game.streamCandidates.map(\.channel)
        )
        beginLiveFailover(selected: channel, queue: ordered, enabled: autoFailover && ordered.count > 1)
        clearLiveTuneNotice()
        presentWatch(.live(channelID: channel.id))
    }

    func openSportsManualPicker(game: SportsFeedGame) {
        guard SportsHubPresentation.allowsManualChannelPick(isLive: game.isLive, feedStale: feedStale) else {
            return
        }
        sportsManualPicker = .feed(gameID: game.id)
    }

    func openSportsManualPicker(event: SportsEvent, now: Date = .now) {
        guard SportsHubPresentation.allowsManualChannelPick(
            isLive: event.isLive(at: now),
            feedStale: false
        ) else {
            return
        }
        sportsManualPicker = .guide(eventID: event.id)
    }

    func dismissSportsManualPicker() {
        sportsManualPicker = nil
    }

    /// Playable IPTV channels for the manual Sports picker (unverified contents).
    func manualSportsChannels(
        query: String,
        excludingMatchedFrom matched: [IPTVChannel] = [],
        limit: Int = 100
    ) -> [IPTVChannel] {
        let excluded = Set(matched.flatMap { ["\($0.providerID.uuidString)|\($0.id)", $0.id] })
        return SportsHubPresentation.manualChannelCandidates(
            from: channels,
            query: query,
            excludingIDs: excluded,
            limit: limit
        )
    }

    /// Explicit unverified IPTV pick for a live scoreboard game. No ranked failover.
    func watchSportsManually(game: SportsFeedGame, channel: IPTVChannel, now: Date = .now) {
        guard SportsHubPresentation.allowsManualChannelPick(isLive: game.isLive, feedStale: feedStale),
              channel.streamURL != nil else { return }
        let event = SportsHubPresentation.manualWatchEvent(for: game, channel: channel, now: now)
        sportsManualPicker = nil
        rememberSportsMatch(feedGameID: game.id)
        watchSports(event: event, channel: channel, autoFailover: false, recordMatch: false)
        if var pinned = pinnedSportsWatch {
            pinned.detail = "\(game.league.rawValue) · Manual · \(channel.name)"
            pinnedSportsWatch = pinned
        }
    }

    /// Explicit unverified IPTV pick for a guide-backed Sports event. No ranked failover.
    func watchSportsManually(event: SportsEvent, channel: IPTVChannel, now: Date = .now) {
        guard SportsHubPresentation.allowsManualChannelPick(
            isLive: event.isLive(at: now),
            feedStale: false
        ), channel.streamURL != nil else { return }
        let manual = SportsEvent(
            id: event.id,
            league: event.league,
            title: event.title,
            away: event.away,
            home: event.home,
            start: now.addingTimeInterval(-60),
            end: now.addingTimeInterval(4 * 3600),
            channels: [channel]
        )
        sportsManualPicker = nil
        watchSports(event: manual, channel: channel, autoFailover: false)
        if var pinned = pinnedSportsWatch {
            pinned.detail = "\(event.league.rawValue) · Manual · \(channel.name)"
            pinnedSportsWatch = pinned
        }
    }

    /// Throttled scoreboard refresh while a Sports live session is open.
    /// Returns true when a refresh was started.
    @discardableResult
    func refreshSportsFeedWhileWatching(
        now: Date = .now,
        minimumInterval: TimeInterval = SportsHubPresentation.liveScoreRefreshInterval
    ) -> Bool {
        guard showsSportsWatchChrome else { return false }
        if let last = lastSportsFeedRefreshAt, now.timeIntervalSince(last) < minimumInterval {
            return false
        }
        if feedLoading { return false }
        sportsFeedRefreshTask?.cancel()
        sportsFeedRefreshTask = Task { [weak self] in
            await self?.refreshSportsFeed(now: now)
            guard let self, let game = self.activeSportsWatchGame else { return }
            await self.loadSportsGameDetail(for: game)
        }
        return true
    }

    /// Advance to the next ranked stream after a failed live/sports startup.
    /// Returns true when a new route was applied.
    @discardableResult
    func advanceLiveFailover(after message: String) -> Bool {
        guard liveFailoverEnabled, !liveFailoverQueue.isEmpty else {
            liveFailoverNote = nil
            recordLiveTuneFailure(message)
            return false
        }
        let currentID: String?
        let currentProvider: UUID?
        switch playback {
        case .live(let id):
            currentID = id
            currentProvider = channel(id: id)?.providerID
        case .sports(_, let id):
            currentID = id
            currentProvider = channel(id: id)?.providerID
        case .library, .audio, nil:
            currentID = nil
            currentProvider = nil
        }
        guard let currentID,
              let index = liveFailoverQueue.firstIndex(where: {
                  $0.id == currentID && (currentProvider == nil || $0.providerID == currentProvider)
              })
        else {
            liveFailoverNote = nil
            recordLiveTuneFailure(message)
            return false
        }
        let remaining = Array(liveFailoverQueue.suffix(from: index + 1)).filter { $0.streamURL != nil }
        guard let next = remaining.first else {
            liveFailoverEnabled = false
            liveFailoverNote = nil
            recordLiveTuneFailure(message)
            return false
        }
        liveFailoverNote = "Trying next stream…"
        liveTuneNotice = .failoverInProgress("Trying next stream…")
        liveFailoverQueue = Array(liveFailoverQueue.suffix(from: index))
        recordRecent(next)
        if case .sports(let eventID, _) = playback {
            presentWatch(.sports(eventID: eventID, channelID: next.id), preserveFailover: true)
            if var pinned = pinnedSportsWatch {
                pinned.channelID = next.id
                pinned.detail = pinned.detail
                    .components(separatedBy: " · ")
                    .first
                    .map { "\($0) · \(next.name)" } ?? "\(next.name)"
                pinnedSportsWatch = pinned
            }
        } else {
            presentWatch(.live(channelID: next.id), preserveFailover: true)
        }
        _ = message
        return true
    }

    func clearLiveFailoverNote() {
        liveFailoverNote = nil
    }

    func clearLiveTuneNotice() {
        liveTuneNotice = nil
        liveTuneFailedChannelID = nil
    }

    /// Retry the channel that last failed to tune.
    func retryFailedLiveTune() {
        guard let id = liveTuneFailedChannelID, let channel = channel(id: id) else {
            clearLiveTuneNotice()
            return
        }
        tune(to: channel, autoFailover: true)
    }

    /// Skip to the next playable channel after a failed tune (guide / failover order).
    @discardableResult
    func tryNextLiveChannelAfterFailure() -> Bool {
        let current = liveTuneFailedChannelID.flatMap { channel(id: $0) } ?? activeLiveChannel
        guard let current else {
            clearLiveTuneNotice()
            return false
        }
        let list = liveFailoverQueue.isEmpty ? liveFailoverContext(for: current) : liveFailoverQueue
        guard let next = HayReelLiveTVPresentation.nextPlayableChannel(after: current, in: list) else {
            return false
        }
        tune(to: next, autoFailover: true)
        return true
    }

    /// Explicit in-player "Try another stream" (Sports-style) for the active live route.
    @discardableResult
    func tryAnotherLiveStream(reason: String = "Trying next stream…") -> Bool {
        if advanceLiveFailover(after: reason) {
            return true
        }
        return tryNextLiveChannelAfterFailure()
    }

    func recordLiveTuneFailure(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = trimmed.isEmpty ? "Playback failed" : trimmed
        liveTuneNotice = .failed(text)
        switch playback {
        case .live(let id), .sports(_, let id):
            liveTuneFailedChannelID = id
        case .library, .audio, nil:
            break
        }
    }

    private func beginLiveFailover(selected: IPTVChannel, queue: [IPTVChannel], enabled: Bool) {
        let playable = queue.filter { $0.streamURL != nil }
        let ordered = rankedSportsChannels(selected: selected, from: playable)
        liveFailoverQueue = ordered
        liveFailoverEnabled = enabled && ordered.count > 1
        liveFailoverNote = nil
    }

    private func liveFailoverContext(for channel: IPTVChannel) -> [IPTVChannel] {
        let catalog = IPTVGuideCatalog(channels: channels, providerID: channel.providerID)
        let rows = catalog.rows(
            category: guideCategory,
            favoritesOnly: guideFavoritesOnly,
            favoriteIDs: favoriteChannelIDs
        )
        let sameProvider = rows.filter { $0.providerID == channel.providerID && $0.streamURL != nil }
        if sameProvider.contains(where: { $0.id == channel.id }) {
            return sameProvider
        }
        return channels.filter { $0.providerID == channel.providerID && $0.streamURL != nil }
    }

    private func rankedSportsChannels(selected: IPTVChannel, from channels: [IPTVChannel]) -> [IPTVChannel] {
        let playable = channels.filter { $0.streamURL != nil }
        let head = playable.filter { $0.id == selected.id && $0.providerID == selected.providerID }
        let tail = playable.filter { $0.id != selected.id || $0.providerID != selected.providerID }
        if head.isEmpty {
            return [selected].filter { $0.streamURL != nil } + tail
        }
        return head + tail
    }

    func openLibraryDetail(itemID: String) {
        libraryDetail = .item(id: itemID)
    }

    func openLibraryDetail(collectionID: String) {
        libraryDetail = .collection(id: collectionID)
    }

    func dismissLibraryDetail() {
        libraryDetail = nil
    }

    func toggleLibraryFavorite(_ item: MediaItem) {
        if !favoriteLibraryIDs.insert(item.id).inserted {
            favoriteLibraryIDs.remove(item.id)
        }
        defaults.set(Array(favoriteLibraryIDs).sorted(), forKey: Self.libraryFavoritesKey)
        publishTopShelf()
    }

    func isLibraryFavorite(_ item: MediaItem) -> Bool {
        favoriteLibraryIDs.contains(item.id)
    }

    func playLibrary(item: MediaItem) {
        guard item.kind == .movie || item.kind == .episode else {
            openLibraryDetail(itemID: item.id)
            return
        }
        libraryDetail = nil
        presentWatch(.library(itemID: item.id))
    }

    func audiobook(id: String) -> HayReelAudiobook? {
        audiobooks.first { $0.id == id }
    }

    func podcastShow(id: String) -> HayReelPodcastShow? {
        podcastShows.first { $0.id == id }
    }

    func podcastEpisode(id: String) -> HayReelPodcastEpisode? {
        podcastEpisodes.first { $0.id == id }
    }

    func episodes(forPodcastShowID showID: String) -> [HayReelPodcastEpisode] {
        podcastEpisodes
            .filter { $0.showID == showID }
            .sorted { $0.publishedAt > $1.publishedAt }
    }

    func openAudioDetail(audiobookID: String) {
        audioDetail = .audiobook(id: audiobookID)
    }

    func openAudioDetail(podcastShowID: String) {
        audioDetail = .podcastShow(id: podcastShowID)
    }

    func dismissAudioDetail() {
        audioDetail = nil
    }

    func isAudiobookFavorite(_ id: String) -> Bool {
        favoriteAudiobookIDs.contains(id)
    }

    func toggleAudiobookFavorite(_ id: String) {
        if !favoriteAudiobookIDs.insert(id).inserted {
            favoriteAudiobookIDs.remove(id)
        }
        defaults.set(Array(favoriteAudiobookIDs).sorted(), forKey: HayReelAudioProgressStore.favoriteBooksKey)
        publishTopShelf()
    }

    func isPodcastShowFavorite(_ id: String) -> Bool {
        favoritePodcastShowIDs.contains(id)
    }

    func togglePodcastShowFavorite(_ id: String) {
        if !favoritePodcastShowIDs.insert(id).inserted {
            favoritePodcastShowIDs.remove(id)
        }
        defaults.set(Array(favoritePodcastShowIDs).sorted(), forKey: HayReelAudioProgressStore.favoriteShowsKey)
        publishTopShelf()
    }

    func playAudio(_ item: HayReelAudioPlayable) {
        switch item.source {
        case .audiobookChapter(let bookID, let chapterID):
            playAudiobookChapter(bookID: bookID, chapterID: chapterID)
        case .podcastEpisode(let episodeID):
            if let episode = podcastEpisode(id: episodeID) {
                playPodcastEpisode(episode)
            }
        }
    }

    func playAudiobook(_ book: HayReelAudiobook) {
        let chapterID = book.currentChapter?.id ?? book.chapters.first?.id
        guard let chapterID else { return }
        playAudiobookChapter(bookID: book.id, chapterID: chapterID)
    }

    func playAudiobookChapter(bookID: String, chapterID: String) {
        guard let index = audiobooks.firstIndex(where: { $0.id == bookID }),
              audiobooks[index].chapters.contains(where: { $0.id == chapterID })
        else { return }
        if audiobooks[index].resumeChapterID != chapterID {
            audiobooks[index].resumeChapterID = chapterID
            audiobooks[index].resumePositionSeconds = 0
            audiobooks[index].isFinished = false
            persistAudioProgress()
        }
        audioDetail = nil
        selectedTab = .listen
        presentWatch(.audio(id: chapterID))
        publishTopShelf()
    }

    func playPodcastEpisode(_ episode: HayReelPodcastEpisode) {
        guard podcastEpisode(id: episode.id) != nil else { return }
        audioDetail = nil
        selectedTab = .listen
        presentWatch(.audio(id: episode.id))
        publishTopShelf()
    }

    func streamURL(forAudioID id: String) -> URL? {
        HayReelPreviewCatalog.streamURL(forItemID: id)
    }

    func audioTitle(forPlayableID id: String) -> (title: String, subtitle: String, badge: String)? {
        if let book = audiobooks.first(where: { book in
            book.chapters.contains(where: { $0.id == id })
        }), let chapter = book.chapters.first(where: { $0.id == id }) {
            return (book.title, "\(book.author) · \(chapter.title)", "AUDIOBOOK")
        }
        if let episode = podcastEpisode(id: id) {
            return (episode.title, episode.showTitle, "PODCAST")
        }
        return nil
    }

    /// Marks progress when leaving audio playback so Continue Listening stays warm.
    func markAudioPlaybackProgress(forPlayableID id: String) {
        if let bookIndex = audiobooks.firstIndex(where: { book in
            book.chapters.contains(where: { $0.id == id })
        }) {
            if audiobooks[bookIndex].resumeChapterID != id {
                audiobooks[bookIndex].resumeChapterID = id
                audiobooks[bookIndex].resumePositionSeconds = 90
            } else if audiobooks[bookIndex].resumePositionSeconds < 90 {
                audiobooks[bookIndex].resumePositionSeconds = 90
            }
            audiobooks[bookIndex].isFinished = false
            persistAudioProgress()
            publishTopShelf()
            return
        }
        if let episodeIndex = podcastEpisodes.firstIndex(where: { $0.id == id }) {
            if podcastEpisodes[episodeIndex].resumePositionSeconds < 90 {
                podcastEpisodes[episodeIndex].resumePositionSeconds = 90
            }
            podcastEpisodes[episodeIndex].isPlayed = false
            persistAudioProgress()
            publishTopShelf()
        }
    }

    func download(forItemID id: String) -> HayReelDownloadItem? {
        downloads.first { $0.id == id }
    }

    @discardableResult
    func enqueueDownload(_ item: MediaItem) -> HayReelDownloadItem? {
        guard item.kind == .movie || item.kind == .episode else { return nil }
        if let existing = download(forItemID: item.id) {
            if existing.status == .failed || existing.status == .paused {
                resumeDownload(id: existing.id)
            }
            return download(forItemID: item.id)
        }
        let next = HayReelDownloadItem.enqueue(from: item)
        downloads.insert(next, at: 0)
        promoteQueuedDownloads()
        persistDownloads()
        ensureDownloadPumpRunning()
        publishTopShelf()
        return download(forItemID: item.id)
    }

    func pauseDownload(id: String) {
        guard let index = downloads.firstIndex(where: { $0.id == id }) else { return }
        guard downloads[index].status == .downloading || downloads[index].status == .queued else { return }
        downloads[index].status = .paused
        downloads[index].updatedAt = .now
        promoteQueuedDownloads()
        persistDownloads()
    }

    func resumeDownload(id: String) {
        guard let index = downloads.firstIndex(where: { $0.id == id }) else { return }
        let prior = downloads[index].status
        guard prior == .paused || prior == .failed else { return }
        if prior == .failed {
            downloads[index].progress = min(downloads[index].progress, 0.95)
        }
        downloads[index].status = .queued
        downloads[index].errorMessage = nil
        downloads[index].updatedAt = .now
        promoteQueuedDownloads()
        persistDownloads()
        ensureDownloadPumpRunning()
    }

    func removeDownload(id: String) {
        downloads.removeAll { $0.id == id }
        promoteQueuedDownloads()
        persistDownloads()
        publishTopShelf()
        ensureDownloadPumpRunning()
    }

    func playDownload(_ item: HayReelDownloadItem) {
        guard item.isPlayable, let media = libraryItem(id: item.id) else {
            openLibraryDetail(itemID: item.id)
            return
        }
        selectedTab = .downloads
        playLibrary(item: media)
    }

    func watchParty(id: String) -> HayReelWatchParty? {
        watchParties.first { $0.id == id }
    }

    func openWatchPartyDetail(id: String?) {
        if let id {
            watchPartyDetail = HayReelWatchPartyRoute(id: id)
        } else {
            watchPartyDetail = nil
        }
    }

    func dismissWatchPartyDetail() {
        watchPartyDetail = nil
    }

    @discardableResult
    func createWatchParty(from item: MediaItem) -> HayReelWatchParty? {
        guard item.kind == .movie || item.kind == .episode else { return nil }
        if let active = activeWatchParty, active.isHost {
            endWatchParty(id: active.id, keepHistory: true)
        }
        var party = HayReelWatchParty.create(from: item)
        // Avoid colliding with an existing live code in the local history.
        while watchParties.contains(where: { $0.isActive && $0.code == party.code }) {
            party.code = HayReelWatchPartyCode.generate()
        }
        watchParties.insert(party, at: 0)
        trimWatchParties()
        activeWatchPartyID = party.id
        persistWatchParties()
        selectedTab = .together
        libraryDetail = nil
        openWatchPartyDetail(id: party.id)
        refreshDerivedNotifications()
        publishTopShelf()
        return party
    }

    /// Returns an error message when join fails; nil on success.
    @discardableResult
    func joinWatchParty(code: String) -> String? {
        let normalized = HayReelWatchPartyCode.normalize(code)
        guard HayReelWatchPartyCode.isValid(normalized) else {
            return "Enter a 6-character party code."
        }
        guard let index = watchParties.firstIndex(where: {
            $0.code == normalized && $0.isActive
        }) else {
            return "No active party uses that code. Ask the host to share theirs."
        }
        if watchParties[index].participants.contains(where: \.isLocal) {
            activeWatchPartyID = watchParties[index].id
            persistWatchParties()
            selectedTab = .together
            openWatchPartyDetail(id: watchParties[index].id)
            return nil
        }
        var party = watchParties[index]
        // Local join rehearses guest role against a hosted preview party.
        party.role = .guest
        party.participants.removeAll(where: \.isLocal)
        party.participants.append(.localGuest())
        party.updatedAt = .now
        watchParties[index] = party
        activeWatchPartyID = party.id
        persistWatchParties()
        selectedTab = .together
        openWatchPartyDetail(id: party.id)
        refreshDerivedNotifications()
        publishTopShelf()
        return nil
    }

    func invitePreviewGuests(partyID: String) {
        guard let index = watchParties.firstIndex(where: { $0.id == partyID }) else { return }
        guard watchParties[index].isHost else { return }
        let existingNames = Set(watchParties[index].participants.map(\.displayName))
        let candidates = ["Alex", "Sam", "Jordan", "Riley"].filter { !existingNames.contains($0) }
        guard !candidates.isEmpty else { return }
        let now = Date.now
        for (offset, name) in candidates.prefix(2).enumerated() {
            watchParties[index].participants.append(
                HayReelWatchParticipant(
                    id: "preview-\(partyID)-\(offset)-\(name.lowercased())",
                    displayName: name,
                    isHost: false,
                    isLocal: false,
                    isReady: true,
                    joinedAt: now
                )
            )
        }
        watchParties[index].updatedAt = now
        persistWatchParties()
        publishTopShelf()
    }

    func startWatchPartyPlayback(partyID: String) {
        guard let index = watchParties.firstIndex(where: { $0.id == partyID }) else { return }
        guard watchParties[index].isHost else { return }
        guard let media = libraryItem(id: watchParties[index].itemID),
              media.kind == .movie || media.kind == .episode
        else { return }
        watchParties[index].phase = .playing
        watchParties[index].isPlaying = true
        watchParties[index].updatedAt = .now
        activeWatchPartyID = partyID
        persistWatchParties()
        watchPartyDetail = nil
        libraryDetail = nil
        presentWatch(.library(itemID: media.id))
        publishTopShelf()
    }

    func resumeWatchPartyPlayback(partyID: String) {
        guard let party = watchParty(id: partyID), party.isActive else { return }
        guard libraryItem(id: party.itemID) != nil else {
            openLibraryDetail(itemID: party.itemID)
            return
        }
        activeWatchPartyID = partyID
        if let index = watchParties.firstIndex(where: { $0.id == partyID }) {
            if watchParties[index].phase == .lobby {
                watchParties[index].phase = .playing
            }
            watchParties[index].isPlaying = true
            if watchParties[index].phase == .paused {
                watchParties[index].phase = .playing
            }
            watchParties[index].updatedAt = .now
            persistWatchParties()
        }
        watchPartyDetail = nil
        presentWatch(.library(itemID: party.itemID))
        publishTopShelf()
    }

    func toggleWatchPartyPlayPause(partyID: String) {
        guard let index = watchParties.firstIndex(where: { $0.id == partyID }) else { return }
        guard watchParties[index].isHost else { return }
        guard watchParties[index].phase == .playing || watchParties[index].phase == .paused else { return }
        let willPlay = !watchParties[index].isPlaying
        watchParties[index].isPlaying = willPlay
        watchParties[index].phase = willPlay ? .playing : .paused
        watchParties[index].updatedAt = .now
        persistWatchParties()
        if playback != nil {
            if willPlay {
                if !player.isPlaying { player.togglePlayPause() }
            } else if player.isPlaying {
                player.togglePlayPause()
            }
        }
        publishTopShelf()
    }

    func leaveWatchParty(id: String) {
        guard let index = watchParties.firstIndex(where: { $0.id == id }) else { return }
        if watchParties[index].isHost {
            endWatchParty(id: id, keepHistory: true)
            return
        }
        watchParties[index].participants.removeAll(where: \.isLocal)
        watchParties[index].phase = .ended
        watchParties[index].isPlaying = false
        watchParties[index].updatedAt = .now
        if activeWatchPartyID == id {
            activeWatchPartyID = nil
        }
        if watchPartyDetail?.id == id {
            watchPartyDetail = nil
        }
        persistWatchParties()
        publishTopShelf()
    }

    func endWatchParty(id: String, keepHistory: Bool) {
        guard let index = watchParties.firstIndex(where: { $0.id == id }) else { return }
        watchParties[index].phase = .ended
        watchParties[index].isPlaying = false
        watchParties[index].updatedAt = .now
        if !keepHistory {
            watchParties.remove(at: index)
        }
        if activeWatchPartyID == id {
            activeWatchPartyID = nil
        }
        if watchPartyDetail?.id == id {
            watchPartyDetail = nil
        }
        persistWatchParties()
        publishTopShelf()
    }

    func mediaRequest(id: String) -> HayReelMediaRequest? {
        mediaRequests.first { $0.id == id }
    }

    func mediaRequest(catalogID: String) -> HayReelMediaRequest? {
        mediaRequests.first { $0.catalogID == catalogID && $0.status != .cancelled }
    }

    @discardableResult
    func submitMediaRequest(_ title: HayReelRequestableTitle) -> HayReelMediaRequest? {
        if let existing = mediaRequest(catalogID: title.id) {
            switch existing.status {
            case .denied, .cancelled:
                return retryMediaRequest(id: existing.id)
            case .pending, .approved, .processing, .available:
                selectedTab = .requests
                return existing
            }
        }
        let next = HayReelMediaRequest.make(from: title)
        mediaRequests.insert(next, at: 0)
        trimMediaRequests()
        persistMediaRequests()
        selectedTab = .requests
        ensureRequestPumpRunning()
        publishTopShelf()
        return mediaRequest(id: next.id)
    }

    @discardableResult
    func retryMediaRequest(id: String) -> HayReelMediaRequest? {
        guard let index = mediaRequests.firstIndex(where: { $0.id == id }) else { return nil }
        guard mediaRequests[index].status == .denied || mediaRequests[index].status == .cancelled else {
            return mediaRequests[index]
        }
        mediaRequests[index].status = .pending
        mediaRequests[index].progress = 0.05
        mediaRequests[index].statusMessage = "Resubmitted · awaiting approval"
        mediaRequests[index].libraryItemID = nil
        mediaRequests[index].updatedAt = .now
        persistMediaRequests()
        selectedTab = .requests
        ensureRequestPumpRunning()
        publishTopShelf()
        return mediaRequests[index]
    }

    func cancelMediaRequest(id: String) {
        guard let index = mediaRequests.firstIndex(where: { $0.id == id }) else { return }
        guard mediaRequests[index].status.isOpen else { return }
        mediaRequests[index].status = .cancelled
        mediaRequests[index].statusMessage = "Cancelled"
        mediaRequests[index].updatedAt = .now
        persistMediaRequests()
        publishTopShelf()
    }

    func removeMediaRequest(id: String) {
        mediaRequests.removeAll { $0.id == id }
        persistMediaRequests()
        publishTopShelf()
        ensureRequestPumpRunning()
    }

    func openFulfilledRequest(_ request: HayReelMediaRequest) {
        selectedTab = .library
        if let libraryID = request.libraryItemID, libraryItem(id: libraryID) != nil {
            openLibraryDetail(itemID: libraryID)
            return
        }
        if let match = libraryItems.first(where: { $0.title.caseInsensitiveCompare(request.title) == .orderedSame }) {
            openLibraryDetail(itemID: match.id)
            return
        }
        selectedTab = .requests
    }

    func ensureRequestPumpRunning() {
        guard requestPumpTask == nil else { return }
        guard mediaRequests.contains(where: { $0.status.isOpen }) else { return }
        requestPumpTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let advanced = self.tickMediaRequests()
                if !advanced {
                    self.requestPumpTask = nil
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    func ensureDownloadPumpRunning() {
        promoteQueuedDownloads()
        guard downloadPumpTask == nil else { return }
        guard downloads.contains(where: { $0.status == .downloading }) else { return }
        downloadPumpTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let advanced = self.tickDownloads()
                if !advanced {
                    self.downloadPumpTask = nil
                    return
                }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
    }

    func streamURL(forLibraryItemID id: String) -> URL? {
        HayReelPreviewCatalog.streamURL(forItemID: id)
    }

    /// Opens (or re-opens) the fullscreen watch cover for a route.
    func presentWatch(_ route: HayReelPlaybackRoute, preserveFailover: Bool = false) {
        playback = route
        livePresentation = .fullscreen
        liveWatchChromeTab = .player
        if !preserveFailover, route.supportsChannelZap == false {
            liveFailoverQueue = []
            liveFailoverEnabled = false
            liveFailoverNote = nil
        }
        if route.supportsChannelZap {
            syncLiveProgramSurface()
        } else {
            updateLiveProgramSurface(nil)
        }
    }

    /// Leave fullscreen Live TV / Sports and keep the engine running for the sticky strip.
    func minimizeLivePlayback() {
        guard playback?.supportsChannelZap == true else {
            dismissPlayback()
            return
        }
        liveWatchChromeTab = .player
        livePresentation = .mini
        if selectedTab != .liveTV && selectedTab != .sports {
            selectedTab = .liveTV
        }
        publishSystemNowPlaying()
    }

    /// Return from the sticky NOW PLAYING strip into the fullscreen watch cover.
    func reopenLivePlayback() {
        guard playback?.supportsChannelZap == true else { return }
        livePresentation = .fullscreen
        clearLiveTuneNotice()
        syncLiveProgramSurface()
    }

    /// Full stop: tear down the engine and clear live / VOD session state.
    func dismissPlayback() {
        if case .audio(let id) = playback {
            markAudioPlaybackProgress(forPlayableID: id)
        }
        player.stop()
        if let activeID = activeWatchPartyID,
           let index = watchParties.firstIndex(where: { $0.id == activeID }),
           watchParties[index].phase == .playing || watchParties[index].phase == .paused {
            watchParties[index].phase = .paused
            watchParties[index].isPlaying = false
            watchParties[index].updatedAt = .now
            persistWatchParties()
            selectedTab = .together
            openWatchPartyDetail(id: activeID)
            publishTopShelf()
        }
        liveWatchChromeTab = .player
        liveFailoverQueue = []
        liveFailoverEnabled = false
        liveFailoverNote = nil
        livePresentation = .inactive
        playback = nil
        updateLiveProgramSurface(nil)
    }

    /// Menu / cover dismiss: keep a minimized live session when possible; otherwise full stop.
    func handleWatchCoverDismissed() {
        // Browse / Menu may already have moved presentation to `.mini` before SwiftUI
        // clears the cover binding — do not tear that session down a second time.
        if livePresentation == .mini {
            return
        }
        guard let playback else {
            livePresentation = .inactive
            return
        }
        if playback.supportsChannelZap,
           player.hasPlayed || player.isPlaying || player.isBusy {
            minimizeLivePlayback()
        } else {
            if playback.supportsChannelZap, case .failed(let message) = player.phase {
                recordLiveTuneFailure(message)
            }
            dismissPlayback()
        }
    }

    func setLiveWatchChromeTab(_ tab: HayReelLiveWatchChromeTab) {
        liveWatchChromeTab = tab
    }

    func channel(id: String) -> IPTVChannel? {
        channels.first { $0.id == id }
    }

    func setSelectedLeague(_ league: SportsLeague?) {
        selectedLeague = league
        Task {
            await loadStandings()
            await loadLeagueNews()
        }
    }

    func setSelectedSportsDay(_ day: Date) {
        let start = Calendar.current.startOfDay(for: day)
        guard start != selectedSportsDay else { return }
        selectedSportsDay = start
        Task { await refreshSportsFeed() }
    }

    func setSelectedSoccerKey(_ key: String) {
        guard SportsSoccerRegistry.verified.contains(where: { $0.key == key }) else { return }
        selectedSoccerKey = key
        defaults.set(key, forKey: Self.soccerKey)
        if selectedLeague == .soccer {
            Task {
                await loadStandings()
                await loadLeagueNews()
            }
        }
    }

    func toggleFavoriteLeague(_ league: SportsLeague) {
        if !favoriteLeagues.insert(league.rawValue).inserted {
            favoriteLeagues.remove(league.rawValue)
        }
        defaults.set(Array(favoriteLeagues).sorted(), forKey: Self.leaguesKey)
    }

    func isFavoriteLeague(_ league: SportsLeague) -> Bool {
        favoriteLeagues.contains(league.rawValue)
    }

    func toggleFavoriteTeam(_ name: String, league: SportsLeague) {
        let key = Self.teamKey(name, league: league)
        if !favoriteTeams.insert(key).inserted {
            favoriteTeams.remove(key)
        }
        defaults.set(Array(favoriteTeams).sorted(), forKey: Self.teamsKey)
    }

    func isFavoriteTeam(_ name: String, league: SportsLeague) -> Bool {
        favoriteTeams.contains(Self.teamKey(name, league: league))
    }

    static func teamKey(_ name: String, league: SportsLeague) -> String {
        "\(league.rawValue)|\(name)"
    }

    func refreshSportsFeed(now: Date = .now) async {
        feedGeneration += 1
        let generation = feedGeneration
        feedLoading = true
        feedError = nil
        let day = Calendar.current.startOfDay(for: selectedSportsDay)
        let listings = channels.map { SportsListing(channel: $0, programs: programs(for: $0)) }
        let leagues = selectedLeague.map { [$0] } ?? (SportsFeedMapping.paths.map(\.0) + [.soccer])
        var games: [SportsFeedGame] = []
        var failures = 0
        for league in leagues {
            if Task.isCancelled || generation != feedGeneration { break }
            do {
                let competitionKey = league == .soccer ? selectedSoccerKey : nil
                let result = try await feed.games(for: league, date: day, competitionKey: competitionKey)
                games += result.games.map {
                    $0.withStreamCandidates(SportsFeedMatcher.candidates(for: $0, listings: listings))
                }
            } catch {
                failures += 1
            }
        }
        guard generation == feedGeneration else { return }
        if usingPreviewCatalog {
            games = Self.mergePreviewLiveNowDemos(into: games, listings: listings, now: now)
        }
        if !games.isEmpty || failures == 0 {
            feedGames = games.sorted { $0.start < $1.start }
            feedStale = false
            lastSportsFeedRefreshAt = now
        } else if failures > 0 {
            // Keep prior scores on screen but mark them stale so manual Watch stays locked.
            feedStale = !feedGames.isEmpty
        }
        feedError = failures > 0 ? "Some sports feeds are unavailable." : nil
        feedLoading = false
        refreshDerivedNotifications(now: now)
        publishTopShelf()
        await loadStandings()
        await loadLeagueNews()
    }

    /// Adds preview guide-backed live rows when the network scoreboard has no matching matchup.
    /// Keeps ESPN/Sleeper rows authoritative; demos only fill gaps for the Live Now board.
    private static func mergePreviewLiveNowDemos(
        into games: [SportsFeedGame],
        listings: [SportsListing],
        now: Date
    ) -> [SportsFeedGame] {
        let demos = HayReelPreviewCatalog.liveNowDemoGames(listings: listings, now: now)
        guard !demos.isEmpty else { return games }
        var merged = games
        for demo in demos {
            let exists = merged.contains { game in
                game.league == demo.league
                    && SportsHubPresentation.teamMatches(game.away, expected: demo.away)
                    && SportsHubPresentation.teamMatches(game.home, expected: demo.home)
            } || merged.contains { game in
                game.league == demo.league
                    && SportsHubPresentation.teamMatches(game.away, expected: demo.home)
                    && SportsHubPresentation.teamMatches(game.home, expected: demo.away)
            }
            if !exists {
                merged.append(demo)
            }
        }
        return merged
    }

    func loadStandings() async {
        guard let league = selectedLeague else {
            clearStandings()
            return
        }
        guard SportsFeedMapping.supportsStandings(league) else {
            clearStandings()
            standingsError = "Standings are not available for \(league.rawValue)."
            return
        }
        let scope = "\(league.rawValue)|\(league == .soccer ? selectedSoccerKey : "default")"
        if standingsScope != scope {
            standings = nil
            standingsStale = false
            standingsScope = scope
        }
        standingsGeneration += 1
        let generation = standingsGeneration
        standingsLoading = true
        standingsError = nil
        do {
            let result = try await feed.standings(
                for: league,
                competitionKey: league == .soccer ? selectedSoccerKey : nil
            )
            guard generation == standingsGeneration else { return }
            standings = result.0
            standingsStale = result.1
        } catch {
            guard generation == standingsGeneration else { return }
            if standings == nil {
                standingsError = "Standings are unavailable from ESPN right now."
            } else {
                standingsStale = true
                standingsError = "Showing saved standings; refresh failed."
            }
        }
        standingsLoading = false
    }

    func clearStandings() {
        standingsGeneration += 1
        standings = nil
        standingsStale = false
        standingsError = nil
        standingsLoading = false
        standingsScope = nil
    }

    func loadLeagueNews() async {
        guard let league = selectedLeague else {
            clearLeagueNews()
            return
        }
        guard SportsFeedMapping.supportsLeagueNews(league) else {
            clearLeagueNews()
            leagueNewsError = "Headlines are not available for \(league.rawValue)."
            return
        }
        let scope = "\(league.rawValue)|\(league == .soccer ? selectedSoccerKey : "default")"
        if leagueNewsScope != scope {
            leagueNews = []
            leagueNewsStale = false
            leagueNewsScope = scope
        }
        leagueNewsGeneration += 1
        let generation = leagueNewsGeneration
        leagueNewsLoading = true
        leagueNewsError = nil
        do {
            let result = try await feed.leagueNews(
                for: league,
                competitionKey: league == .soccer ? selectedSoccerKey : nil
            )
            guard generation == leagueNewsGeneration else { return }
            leagueNews = result.0
            leagueNewsStale = result.1
        } catch {
            guard generation == leagueNewsGeneration else { return }
            if leagueNews.isEmpty {
                leagueNewsError = "League headlines are unavailable from ESPN right now."
            } else {
                leagueNewsStale = true
                leagueNewsError = "Showing saved headlines; refresh failed."
            }
        }
        leagueNewsLoading = false
    }

    func clearLeagueNews() {
        leagueNewsGeneration += 1
        leagueNews = []
        leagueNewsStale = false
        leagueNewsError = nil
        leagueNewsLoading = false
        leagueNewsScope = nil
    }

    @discardableResult
    func publishTopShelf(now: Date = .now) -> HayReelTopShelfSnapshot {
        let snapshot = HayReelTopShelfPublisher.publish(from: self, now: now)
        topShelfSnapshot = snapshot
        topShelfPublished = HayReelTopShelfStore.load() != nil
        return snapshot
    }

    func notification(id: String) -> HayReelNotificationItem? {
        notifications.first { $0.id == id }
    }

    func markNotificationRead(id: String) {
        guard let index = notifications.firstIndex(where: { $0.id == id }) else { return }
        guard !notifications[index].isRead else { return }
        notifications[index].isRead = true
        persistNotifications()
        publishTopShelf()
    }

    func markAllNotificationsRead() {
        var changed = false
        for index in notifications.indices where !notifications[index].isRead {
            notifications[index].isRead = true
            changed = true
        }
        guard changed else { return }
        persistNotifications()
        publishTopShelf()
    }

    func removeNotification(id: String) {
        notifications.removeAll { $0.id == id }
        persistNotifications()
        publishTopShelf()
    }

    func toggleNotificationCategory(_ category: HayReelNotificationCategory) {
        let enabled = !notificationPreferences.isEnabled(category)
        notificationPreferences.set(category, enabled: enabled)
        HayReelNotificationStore.savePreferences(notificationPreferences, to: defaults)
        if !enabled {
            // Hide future alerts for the category; keep existing history readable.
        } else {
            refreshDerivedNotifications()
        }
        publishTopShelf()
    }

    func openNotification(_ item: HayReelNotificationItem) {
        markNotificationRead(id: item.id)
        let value = item.actionValue
        switch item.action {
        case .openSportsEvent:
            selectedTab = .sports
            if let value, let event = sportsEvent(id: value) {
                openSportsDetail(event: event)
            } else if let value, let game = feedGame(id: value) {
                openSportsDetail(game: game)
            }
        case .playLiveChannel:
            selectedTab = .liveTV
            if let value, let channel = channel(id: value) {
                tune(to: channel)
            }
        case .openLiveGuide:
            selectedTab = .liveTV
            openProgrammeReminder(actionValue: value)
        case .playLibraryItem:
            selectedTab = .library
            if let value, let media = libraryItem(id: value) {
                playLibrary(item: media)
            }
        case .openLibraryItem:
            selectedTab = .library
            if let value {
                openLibraryDetail(itemID: value)
            }
        case .openDownloads:
            selectedTab = .downloads
        case .openRequest:
            selectedTab = .requests
            if let value, let request = mediaRequest(id: value), request.status == .available {
                openFulfilledRequest(request)
            }
        case .openWatchParty:
            selectedTab = .together
            if let value, watchParty(id: value) != nil {
                activeWatchPartyID = value
                persistWatchParties()
                openWatchPartyDetail(id: value)
            }
        case .playAudio:
            selectedTab = .listen
            if let value {
                if audiobooks.contains(where: { $0.chapters.contains(where: { $0.id == value }) }) {
                    presentWatch(.audio(id: value))
                } else if let episode = podcastEpisode(id: value) {
                    playPodcastEpisode(episode)
                }
            }
        case .openAudiobook:
            selectedTab = .listen
            if let value {
                openAudioDetail(audiobookID: value)
            }
        case .openPodcastShow:
            selectedTab = .listen
            if let value {
                openAudioDetail(podcastShowID: value)
            }
        case .openListen:
            selectedTab = .listen
        case .openTab:
            if let value, let tab = HayReelTab(rawValue: value) {
                selectedTab = tab
            } else {
                selectedTab = .notifications
            }
        case .none:
            selectedTab = .notifications
        }
    }

    /// Synthesises living-room alerts from current downloads, requests, sports, parties, and Listen state.
    func refreshDerivedNotifications(now: Date = .now) {
        var posted = false

        if notificationPreferences.downloads {
            for item in readyDownloads {
                posted = postNotificationIfNeeded(
                    sourceKey: "download-ready|\(item.id)",
                    category: .downloads,
                    title: "Download ready",
                    body: "\(item.title) is ready to play offline.",
                    accent: item.accent,
                    action: .playLibraryItem,
                    actionValue: item.id,
                    now: now
                ) || posted
            }
        }

        if notificationPreferences.requests {
            for item in availableMediaRequests {
                posted = postNotificationIfNeeded(
                    sourceKey: "request-available|\(item.id)",
                    category: .requests,
                    title: "Request available",
                    body: "\(item.title) is ready in your library.",
                    accent: item.accent,
                    action: .openRequest,
                    actionValue: item.id,
                    now: now
                ) || posted
            }
        }

        if notificationPreferences.together, let party = activeWatchParty {
            posted = postNotificationIfNeeded(
                sourceKey: "together-active|\(party.id)",
                category: .together,
                title: party.isHost ? "Watch Together party live" : "You're in a Watch Together party",
                body: "\(party.title) · code \(party.code) · \(party.participantCount) people",
                accent: Self.notificationAccent,
                action: .openWatchParty,
                actionValue: party.id,
                now: now
            ) || posted
        }

        if notificationPreferences.sports {
            for event in liveSportsEvents.prefix(8) {
                let isFollowed = favoriteLeagues.contains(event.league.rawValue)
                    || isFavoriteTeam(event.away, league: event.league)
                    || isFavoriteTeam(event.home, league: event.league)
                guard isFollowed || (favoriteTeams.isEmpty && favoriteLeagues.isEmpty) else { continue }
                posted = postNotificationIfNeeded(
                    sourceKey: "sports-live|\(event.id)",
                    category: .sports,
                    title: "\(event.league.rawValue) is live",
                    body: "\(event.title) is on now · \(event.channels.count) stream\(event.channels.count == 1 ? "" : "s")",
                    accent: Self.notificationAccent,
                    action: .openSportsEvent,
                    actionValue: event.id,
                    now: now
                ) || posted
            }
            for event in upcomingSportsEvents.prefix(6) {
                let minutes = event.start.timeIntervalSince(now) / 60
                guard minutes > 0, minutes <= 90 else { continue }
                let isFollowed = favoriteLeagues.contains(event.league.rawValue)
                    || isFavoriteTeam(event.away, league: event.league)
                    || isFavoriteTeam(event.home, league: event.league)
                guard isFollowed || (favoriteTeams.isEmpty && favoriteLeagues.isEmpty) else { continue }
                posted = postNotificationIfNeeded(
                    sourceKey: "sports-soon|\(event.id)",
                    category: .sports,
                    title: "Tip-off soon",
                    body: "\(event.title) starts \(event.start.formatted(date: .omitted, time: .shortened)).",
                    accent: Self.notificationAccent,
                    action: .openSportsEvent,
                    actionValue: event.id,
                    now: now
                ) || posted
            }
        }

        if notificationPreferences.liveTV, let channel = favoriteChannels.first {
            let program = currentProgram(for: channel)
            posted = postNotificationIfNeeded(
                sourceKey: "live-fav|\(channel.id)|\(program?.id ?? "now")",
                category: .liveTV,
                title: "Favorite channel on now",
                body: program.map { "\($0.title) on \(channel.name)" } ?? "\(channel.name) is ready to tune.",
                accent: Self.notificationAccent,
                action: .playLiveChannel,
                actionValue: channel.id,
                now: now
            ) || posted
        }

        if notificationPreferences.listen {
            if let book = continueListening.first(where: { $0.kind == .audiobook }) {
                posted = postNotificationIfNeeded(
                    sourceKey: "listen-resume|\(book.id)",
                    category: .listen,
                    title: "Continue listening",
                    body: "\(book.title) · \(book.subtitle)",
                    accent: book.accent,
                    action: .playAudio,
                    actionValue: {
                        switch book.source {
                        case .audiobookChapter(_, let chapterID): chapterID
                        case .podcastEpisode(let episodeID): episodeID
                        }
                    }(),
                    now: now
                ) || posted
            }
            if let episode = latestPodcastEpisodes.first {
                posted = postNotificationIfNeeded(
                    sourceKey: "podcast-new|\(episode.id)",
                    category: .listen,
                    title: "New podcast episode",
                    body: "\(episode.title) · \(episode.showTitle)",
                    accent: episode.accent,
                    action: .openPodcastShow,
                    actionValue: episode.showID,
                    now: now
                ) || posted
            }
        }

        if notificationPreferences.library, let item = continueWatching.first {
            posted = postNotificationIfNeeded(
                sourceKey: "library-resume|\(item.id)",
                category: .library,
                title: "Continue watching",
                body: item.subtitle.isEmpty ? item.title : "\(item.title) · \(item.subtitle)",
                accent: item.accent,
                action: item.kind == .series ? .openLibraryItem : .playLibraryItem,
                actionValue: item.id,
                now: now
            ) || posted
        }

        if posted {
            publishTopShelf(now: now)
        }
    }

    @discardableResult
    func postNotificationIfNeeded(
        sourceKey: String,
        category: HayReelNotificationCategory,
        title: String,
        body: String,
        accent: String,
        action: HayReelNotificationAction,
        actionValue: String?,
        now: Date = .now
    ) -> Bool {
        guard notificationPreferences.isEnabled(category) else { return false }
        if notifications.contains(where: { $0.sourceKey == sourceKey }) {
            return false
        }
        let item = HayReelNotificationItem(
            id: "note-\(UUID().uuidString.lowercased())",
            sourceKey: sourceKey,
            category: category,
            title: title,
            body: body,
            accent: accent,
            isRead: false,
            createdAt: now,
            action: action,
            actionValue: actionValue
        )
        notifications.insert(item, at: 0)
        trimNotifications()
        persistNotifications()
        return true
    }

    /// Whether a manual tip-off reminder is already in the Alerts inbox.
    func hasTipOffReminder(gameID: String) -> Bool {
        let key = SportsHubPresentation.tipOffReminderSourceKey(gameID: gameID)
        return notifications.contains { $0.sourceKey == key }
    }

    /// Remove a pinned tip-off reminder from Alerts.
    @discardableResult
    func clearTipOffReminder(gameID: String) -> Bool {
        let key = SportsHubPresentation.tipOffReminderSourceKey(gameID: gameID)
        return removeNotifications(sourceKey: key)
    }

    /// Pin a living-room tip-off reminder into Alerts (deep-links back to the matchup).
    @discardableResult
    func remindTipOff(for game: SportsFeedGame, now: Date = .now) -> Bool {
        guard SportsHubPresentation.canRemindTipOff(for: game, now: now) else { return false }
        let posted = postNotificationIfNeeded(
            sourceKey: SportsHubPresentation.tipOffReminderSourceKey(gameID: game.id),
            category: .sports,
            title: SportsHubPresentation.tipOffReminderTitle(league: game.league, title: game.title),
            body: SportsHubPresentation.tipOffReminderBody(for: game, now: now),
            accent: Self.notificationAccent,
            action: .openSportsEvent,
            actionValue: game.id,
            now: now
        )
        if posted {
            publishTopShelf(now: now)
        }
        return posted || hasTipOffReminder(gameID: game.id)
    }

    /// Guide-backed Sports event tip-off reminder (same Alerts chrome as scoreboard games).
    @discardableResult
    func remindTipOff(for event: SportsEvent, now: Date = .now) -> Bool {
        guard SportsHubPresentation.canRemindTipOff(
            eventStart: event.start,
            isLive: event.isLive(at: now),
            now: now
        ) else { return false }
        let posted = postNotificationIfNeeded(
            sourceKey: SportsHubPresentation.tipOffReminderSourceKey(gameID: event.id),
            category: .sports,
            title: SportsHubPresentation.tipOffReminderTitle(league: event.league, title: event.title),
            body: SportsHubPresentation.tipOffReminderBody(
                title: event.title,
                start: event.start,
                broadcast: nil,
                now: now
            ),
            accent: Self.notificationAccent,
            action: .openSportsEvent,
            actionValue: event.id,
            now: now
        )
        if posted {
            publishTopShelf(now: now)
        }
        return posted || hasTipOffReminder(gameID: event.id)
    }

    /// Toggle tip-off reminder: pin when missing, clear when already set.
    @discardableResult
    func toggleTipOffReminder(for game: SportsFeedGame, now: Date = .now) -> Bool {
        if hasTipOffReminder(gameID: game.id) {
            return clearTipOffReminder(gameID: game.id)
        }
        return remindTipOff(for: game, now: now)
    }

    /// Toggle tip-off reminder for a guide-backed Sports event.
    @discardableResult
    func toggleTipOffReminder(for event: SportsEvent, now: Date = .now) -> Bool {
        if hasTipOffReminder(gameID: event.id) {
            return clearTipOffReminder(gameID: event.id)
        }
        return remindTipOff(for: event, now: now)
    }

    /// Whether a manual Live TV programme reminder is already in Alerts.
    func hasProgrammeReminder(channelID: String, programID: String) -> Bool {
        let key = HayReelLiveTVPresentation.programmeReminderSourceKey(
            channelID: channelID, programID: programID)
        return notifications.contains { $0.sourceKey == key }
    }

    /// Remove a pinned Live TV programme reminder from Alerts.
    @discardableResult
    func clearProgrammeReminder(channelID: String, programID: String) -> Bool {
        let key = HayReelLiveTVPresentation.programmeReminderSourceKey(
            channelID: channelID, programID: programID)
        return removeNotifications(sourceKey: key)
    }

    /// Pin an upcoming guide listing into Alerts (deep-links back to the Live TV Guide).
    @discardableResult
    func remindProgramme(
        channel: IPTVChannel,
        program: EPGProgram,
        now: Date = .now
    ) -> Bool {
        guard HayReelLiveTVPresentation.canRemindProgramme(program, at: now) else { return false }
        let posted = postNotificationIfNeeded(
            sourceKey: HayReelLiveTVPresentation.programmeReminderSourceKey(
                channelID: channel.id, programID: program.id),
            category: .liveTV,
            title: HayReelLiveTVPresentation.programmeReminderTitle(
                channelName: channel.name, programTitle: program.title),
            body: HayReelLiveTVPresentation.programmeReminderBody(
                channel: channel, program: program, at: now),
            accent: Self.notificationAccent,
            action: .openLiveGuide,
            actionValue: HayReelLiveTVPresentation.programmeReminderActionValue(
                channelID: channel.id, programID: program.id),
            now: now
        )
        if posted {
            publishTopShelf(now: now)
        }
        return posted || hasProgrammeReminder(channelID: channel.id, programID: program.id)
    }

    /// Toggle Live TV programme reminder: pin when missing, clear when already set.
    @discardableResult
    func toggleProgrammeReminder(
        channel: IPTVChannel,
        program: EPGProgram,
        now: Date = .now
    ) -> Bool {
        if hasProgrammeReminder(channelID: channel.id, programID: program.id) {
            return clearProgrammeReminder(channelID: channel.id, programID: program.id)
        }
        return remindProgramme(channel: channel, program: program, now: now)
    }

    /// Resolved Live TV programme reminders for the Home "My Reminders" rail.
    func liveTVProgrammeReminderCards(
        now: Date = .now
    ) -> [HayReelLiveTVPresentation.ProgrammeReminderCard] {
        var cards: [HayReelLiveTVPresentation.ProgrammeReminderCard] = []
        var seen = Set<String>()
        for note in notifications {
            guard let parsed = HayReelLiveTVPresentation.parseProgrammeReminderSourceKey(
                note.sourceKey
            ) else { continue }
            guard seen.insert(note.sourceKey).inserted else { continue }
            guard let channel = channel(id: parsed.channelID),
                  let program = programs(for: channel).first(where: { $0.id == parsed.programID })
            else { continue }
            cards.append(
                HayReelLiveTVPresentation.programmeReminderCard(
                    sourceKey: note.sourceKey,
                    channel: channel,
                    program: program,
                    now: now
                )
            )
        }
        return HayReelLiveTVPresentation.sortedProgrammeReminderCards(cards)
    }

    /// Resolved Sports tip-off reminders for the Hub "Starting Soon" shelf.
    func sportsTipOffReminderCards(
        now: Date = .now
    ) -> [SportsHubPresentation.TipOffReminderCard] {
        var cards: [SportsHubPresentation.TipOffReminderCard] = []
        var seen = Set<String>()
        for note in notifications {
            guard let gameID = SportsHubPresentation.parseTipOffReminderSourceKey(note.sourceKey)
            else { continue }
            guard seen.insert(note.sourceKey).inserted else { continue }
            if let game = feedGame(id: gameID) {
                cards.append(
                    SportsHubPresentation.tipOffReminderCard(
                        sourceKey: note.sourceKey, game: game, now: now)
                )
            } else if let event = sportsEvent(id: gameID) {
                cards.append(
                    SportsHubPresentation.tipOffReminderCard(
                        sourceKey: note.sourceKey, event: event, now: now)
                )
            }
        }
        return SportsHubPresentation.sortedTipOffReminderCards(cards)
    }

    /// Open a My Reminders card: tune when ON NOW, otherwise jump Guide to that channel.
    func openProgrammeReminderCard(
        _ card: HayReelLiveTVPresentation.ProgrammeReminderCard,
        now: Date = .now
    ) {
        openProgrammeReminder(
            actionValue: HayReelLiveTVPresentation.programmeReminderActionValue(
                channelID: card.channelID, programID: card.programID),
            now: now
        )
    }

    /// Open a Starting Soon tip-off card into Sports detail.
    func openTipOffReminderCard(_ card: SportsHubPresentation.TipOffReminderCard) {
        if let game = feedGame(id: card.gameID) {
            openSportsDetail(game: game)
        } else if let event = sportsEvent(id: card.gameID) {
            openSportsDetail(event: event)
        } else {
            selectedTab = .sports
            sportsDetail = nil
        }
    }

    /// Open a programme-reminder deep link: tune when that listing is ON NOW, else Guide jump.
    private func openProgrammeReminder(actionValue: String?, now: Date = .now) {
        guard let actionValue else {
            openLiveTVGuide(jumpToNow: true)
            return
        }
        let channelID: String
        let programID: String?
        if let parsed = HayReelLiveTVPresentation.parseProgrammeReminderActionValue(actionValue) {
            channelID = parsed.channelID
            programID = parsed.programID
        } else {
            channelID = actionValue
            programID = nil
        }
        guard let channel = channel(id: channelID) else {
            openLiveTVGuide(jumpToNow: true)
            return
        }
        if let programID,
           let program = programs(for: channel).first(where: { $0.id == programID }),
           HayReelLiveTVPresentation.guideCellTunesOnSelect(program, at: now) {
            tune(to: channel)
            return
        }
        openLiveTVGuide(channelID: channel.id, jumpToNow: true)
    }

    @discardableResult
    private func removeNotifications(sourceKey: String) -> Bool {
        let before = notifications.count
        notifications.removeAll { $0.sourceKey == sourceKey }
        guard notifications.count != before else { return false }
        persistNotifications()
        publishTopShelf()
        return true
    }

    func handleDeepLink(_ url: URL) {
        guard let destination = HayReelDeepLink.parse(url) else { return }
        switch destination {
        case .tab(let tab):
            selectedTab = hayReelTab(from: tab)
            dismissPlayback()
            sportsDetail = nil
            libraryDetail = nil
            watchPartyDetail = nil
            audioDetail = nil
        case .playLibrary(let itemID):
            selectedTab = .library
            if let item = libraryItem(id: itemID), item.kind == .movie || item.kind == .episode {
                playLibrary(item: item)
            } else {
                openLibraryDetail(itemID: itemID)
            }
        case .playLive(let channelID):
            selectedTab = .liveTV
            if let channel = channel(id: channelID) {
                tune(to: channel)
            }
        case .playSports(let eventID, let channelID):
            selectedTab = .sports
            if let event = sportsEvent(id: eventID), let channel = channel(id: channelID) {
                watchSports(event: event, channel: channel)
            } else if let channel = channel(id: channelID) {
                tune(to: channel)
            }
        case .playAudio(let audioID):
            selectedTab = .listen
            if audiobooks.contains(where: { $0.chapters.contains(where: { $0.id == audioID }) }) {
                presentWatch(.audio(id: audioID))
            } else if let episode = podcastEpisode(id: audioID) {
                playPodcastEpisode(episode)
            }
        case .openSports(let eventID):
            selectedTab = .sports
            if let event = sportsEvent(id: eventID) {
                openSportsDetail(event: event)
            }
        case .openLibrary(let itemID):
            selectedTab = .library
            openLibraryDetail(itemID: itemID)
        case .openAudiobook(let bookID):
            selectedTab = .listen
            openAudioDetail(audiobookID: bookID)
        case .openPodcastShow(let showID):
            selectedTab = .listen
            openAudioDetail(podcastShowID: showID)
        case .joinWatchParty(let code):
            selectedTab = .together
            _ = joinWatchParty(code: code)
        case .openWatchParty(let partyID):
            selectedTab = .together
            if watchParty(id: partyID) != nil {
                activeWatchPartyID = partyID
                persistWatchParties()
                openWatchPartyDetail(id: partyID)
            }
        case .openRequest(let requestID):
            selectedTab = .requests
            if let request = mediaRequest(id: requestID), request.status == .available {
                openFulfilledRequest(request)
            }
        case .openNotification(let notificationID):
            selectedTab = .notifications
            if let item = notification(id: notificationID) {
                openNotification(item)
            }
        }
    }

    private func hayReelTab(from tab: HayReelDeepLinkTab) -> HayReelTab {
        switch tab {
        case .home: .home
        case .liveTV: .liveTV
        case .sports: .sports
        case .library: .library
        case .listen: .listen
        case .requests: .requests
        case .together: .together
        case .downloads: .downloads
        case .notifications: .notifications
        case .settings: .settings
        }
    }

    private static let notificationAccent = "#C7A0E8"

    private func persistAudioProgress() {
        var books: [String: HayReelAudioProgressStore.ProgressBlob] = [:]
        for book in audiobooks {
            books[book.id] = .init(
                resumeChapterID: book.resumeChapterID,
                resumePositionSeconds: book.resumePositionSeconds,
                isFinished: book.isFinished
            )
        }
        HayReelAudioProgressStore.saveBookProgress(books, to: defaults)

        var episodes: [String: HayReelAudioProgressStore.EpisodeProgressBlob] = [:]
        for episode in podcastEpisodes {
            episodes[episode.id] = .init(
                resumePositionSeconds: episode.resumePositionSeconds,
                isPlayed: episode.isPlayed
            )
        }
        HayReelAudioProgressStore.saveEpisodeProgress(episodes, to: defaults)
    }

    private func persistDownloads() {
        HayReelDownloadStore.save(downloads, to: defaults)
    }

    private func promoteQueuedDownloads() {
        var active = downloads.filter { $0.status == .downloading }.count
        for index in downloads.indices {
            guard active < Self.maxConcurrentDownloads else { break }
            guard downloads[index].status == .queued else { continue }
            downloads[index].status = .downloading
            downloads[index].updatedAt = .now
            active += 1
        }
    }

    @discardableResult
    private func tickDownloads(now: Date = .now) -> Bool {
        var changed = false
        var becameReady = false
        for index in downloads.indices where downloads[index].status == .downloading {
            // Preview pump: ~8 seconds to complete at ~5% per tick.
            let next = min(1, downloads[index].progress + 0.05)
            downloads[index].progress = next
            downloads[index].updatedAt = now
            if next >= 1 {
                downloads[index].status = .ready
                downloads[index].progress = 1
                becameReady = true
                _ = postNotificationIfNeeded(
                    sourceKey: "download-ready|\(downloads[index].id)",
                    category: .downloads,
                    title: "Download ready",
                    body: "\(downloads[index].title) is ready to play offline.",
                    accent: downloads[index].accent,
                    action: .playLibraryItem,
                    actionValue: downloads[index].id,
                    now: now
                )
            }
            changed = true
        }
        if changed {
            promoteQueuedDownloads()
            persistDownloads()
            if becameReady {
                publishTopShelf(now: now)
            }
        }
        return downloads.contains(where: { $0.status == .downloading })
    }

    /// Seed Favorites + Recents so Home Up Next / Live TV rails demonstrate without a provider.
    private func seedPreviewLiveTVRailsIfNeeded(channels: [IPTVChannel]) {
        guard usingPreviewCatalog else { return }
        if favoriteChannelIDs.isEmpty {
            let seeds = channels.filter { $0.category == "Sports" || $0.category == "News" }.prefix(6)
            favoriteChannelIDs = Set(seeds.map(\.id))
            defaults.set(Array(favoriteChannelIDs).sorted(), forKey: Self.favoritesKey)
        }
        if recentChannelIDs.isEmpty {
            recentChannelIDs = Array(channels.prefix(5).map(\.id))
            defaults.set(recentChannelIDs, forKey: Self.recentsKey)
        }
    }

    private func seedPreviewDownloadsIfNeeded() {
        guard usingPreviewCatalog, downloads.isEmpty else { return }
        guard let movie = movies.first(where: { $0.kind == .movie }) else { return }
        var ready = HayReelDownloadItem.enqueue(from: movie)
        ready.status = .ready
        ready.progress = 1
        ready.updatedAt = .now
        downloads = [ready]
        if let episode = episodes.first {
            downloads.append(HayReelDownloadItem.enqueue(from: episode))
        }
        promoteQueuedDownloads()
        persistDownloads()
    }

    private func persistWatchParties() {
        HayReelWatchTogetherStore.saveParties(watchParties, to: defaults)
        HayReelWatchTogetherStore.saveActivePartyID(activeWatchPartyID, to: defaults)
    }

    private func trimWatchParties() {
        if watchParties.count > Self.maxRecentWatchParties {
            watchParties = Array(watchParties.prefix(Self.maxRecentWatchParties))
        }
    }

    private func seedPreviewWatchPartyIfNeeded() {
        guard usingPreviewCatalog, watchParties.isEmpty else { return }
        guard let movie = movies.first(where: { $0.kind == .movie }) else { return }
        var party = HayReelWatchParty.create(from: movie)
        party.participants.append(
            HayReelWatchParticipant(
                id: "preview-alex",
                displayName: "Alex",
                isHost: false,
                isLocal: false,
                isReady: true,
                joinedAt: .now
            )
        )
        watchParties = [party]
        activeWatchPartyID = party.id
        persistWatchParties()
    }

    private func persistMediaRequests() {
        HayReelRequestStore.save(mediaRequests, to: defaults)
    }

    private func trimMediaRequests() {
        if mediaRequests.count > Self.maxMediaRequests {
            mediaRequests = Array(mediaRequests.prefix(Self.maxMediaRequests))
        }
    }

    @discardableResult
    private func tickMediaRequests(now: Date = .now) -> Bool {
        var changed = false
        var becameAvailable = false
        for index in mediaRequests.indices where mediaRequests[index].status.isOpen {
            let nextProgress = min(1, mediaRequests[index].progress + 0.08)
            mediaRequests[index].progress = nextProgress
            mediaRequests[index].updatedAt = now
            switch mediaRequests[index].status {
            case .pending where nextProgress >= 0.28:
                mediaRequests[index].status = .approved
                mediaRequests[index].statusMessage = "Approved · waiting for grab"
            case .approved where nextProgress >= 0.55:
                mediaRequests[index].status = .processing
                mediaRequests[index].statusMessage = "Downloading to your library"
            case .processing where nextProgress >= 1:
                fulfillMediaRequest(at: index, now: now)
                becameAvailable = true
                _ = postNotificationIfNeeded(
                    sourceKey: "request-available|\(mediaRequests[index].id)",
                    category: .requests,
                    title: "Request available",
                    body: "\(mediaRequests[index].title) is ready in your library.",
                    accent: mediaRequests[index].accent,
                    action: .openRequest,
                    actionValue: mediaRequests[index].id,
                    now: now
                )
            default:
                break
            }
            changed = true
        }
        if changed {
            persistMediaRequests()
            if becameAvailable {
                publishTopShelf(now: now)
            }
        }
        return mediaRequests.contains(where: { $0.status.isOpen })
    }

    private func fulfillMediaRequest(at index: Int, now: Date) {
        let request = mediaRequests[index]
        let libraryID = "preview|requested|\(request.catalogID)"
        if libraryItem(id: libraryID) == nil {
            switch request.kind {
            case .movie:
                let item = MediaItem(
                    id: libraryID,
                    title: request.title,
                    subtitle: request.subtitle,
                    kind: .movie,
                    imageURL: nil,
                    backdropURL: nil,
                    accent: request.accent,
                    overview: request.overview,
                    year: request.year,
                    genres: [],
                    runtimeMinutes: 110,
                    rating: 7.5
                )
                movies.insert(item, at: 0)
            case .series:
                let item = MediaItem(
                    id: libraryID,
                    title: request.title,
                    subtitle: "1 season",
                    kind: .series,
                    imageURL: nil,
                    backdropURL: nil,
                    accent: request.accent,
                    overview: request.overview,
                    year: request.year,
                    genres: [],
                    rating: 7.5,
                    unplayedItemCount: 8
                )
                series.insert(item, at: 0)
                episodes.insert(
                    MediaItem(
                        id: "\(libraryID)|s1e1",
                        title: "\(request.title) S1E1",
                        subtitle: "Season 1 · Episode 1",
                        kind: .episode,
                        imageURL: nil,
                        backdropURL: nil,
                        accent: request.accent,
                        overview: request.overview ?? "Episode 1 of \(request.title).",
                        year: request.year,
                        genres: [],
                        runtimeMinutes: 48,
                        rating: 7.5,
                        seriesName: request.title,
                        seriesID: libraryID,
                        seasonNumber: 1,
                        episodeNumber: 1
                    ),
                    at: 0
                )
            }
        }
        mediaRequests[index].status = .available
        mediaRequests[index].progress = 1
        mediaRequests[index].libraryItemID = libraryID
        mediaRequests[index].statusMessage = "Available in your library"
        mediaRequests[index].updatedAt = now
    }

    private func seedPreviewRequestsIfNeeded() {
        guard usingPreviewCatalog, mediaRequests.isEmpty else { return }
        guard let first = requestDiscoverCatalog.first else { return }
        var pending = HayReelMediaRequest.make(from: first)
        pending.status = .processing
        pending.progress = 0.72
        pending.statusMessage = "Downloading to your library"
        mediaRequests = [pending]
        if let second = requestDiscoverCatalog.dropFirst().first {
            var approved = HayReelMediaRequest.make(from: second)
            approved.status = .approved
            approved.progress = 0.4
            approved.statusMessage = "Approved · waiting for grab"
            mediaRequests.append(approved)
        }
        persistMediaRequests()
    }

    private func persistNotifications() {
        HayReelNotificationStore.saveItems(notifications, to: defaults)
    }

    private func trimNotifications() {
        if notifications.count > HayReelNotificationStore.maxItems {
            notifications = Array(notifications.prefix(HayReelNotificationStore.maxItems))
        }
    }

    private func seedPreviewNotificationsIfNeeded() {
        guard usingPreviewCatalog, notifications.isEmpty else { return }
        let now = Date.now
        if let ready = readyDownloads.first {
            _ = postNotificationIfNeeded(
                sourceKey: "download-ready|\(ready.id)",
                category: .downloads,
                title: "Download ready",
                body: "\(ready.title) is ready to play offline.",
                accent: ready.accent,
                action: .playLibraryItem,
                actionValue: ready.id,
                now: now.addingTimeInterval(-3600)
            )
        }
        if let party = activeWatchParty {
            _ = postNotificationIfNeeded(
                sourceKey: "together-active|\(party.id)",
                category: .together,
                title: "Watch Together party ready",
                body: "\(party.title) · code \(party.code)",
                accent: Self.notificationAccent,
                action: .openWatchParty,
                actionValue: party.id,
                now: now.addingTimeInterval(-1800)
            )
        }
        if let event = liveSportsEvents.first ?? upcomingSportsEvents.first {
            _ = postNotificationIfNeeded(
                sourceKey: "sports-seed|\(event.id)",
                category: .sports,
                title: event.isLive(at: now) ? "\(event.league.rawValue) is live" : "Upcoming matchup",
                body: event.title,
                accent: Self.notificationAccent,
                action: .openSportsEvent,
                actionValue: event.id,
                now: now.addingTimeInterval(-900)
            )
        }
        if let episode = latestPodcastEpisodes.first {
            _ = postNotificationIfNeeded(
                sourceKey: "podcast-new|\(episode.id)",
                category: .listen,
                title: "New podcast episode",
                body: "\(episode.title) · \(episode.showTitle)",
                accent: episode.accent,
                action: .openPodcastShow,
                actionValue: episode.showID,
                now: now.addingTimeInterval(-600)
            )
        }
    }
}
