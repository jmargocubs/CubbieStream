import Foundation
import Observation

enum HayReelTab: String, CaseIterable, Identifiable {
    case home, liveTV, sports, library, settings

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "Home"
        case .liveTV: "Live TV"
        case .sports: "Sports"
        case .library: "Library"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house.fill"
        case .liveTV: "tv"
        case .sports: "sportscourt.fill"
        case .library: "square.stack.fill"
        case .settings: "gearshape.fill"
        }
    }
}

enum HayReelPlaybackRoute: Equatable, Identifiable {
    case live(channelID: String)
    case sports(eventID: String, channelID: String)

    var id: String {
        switch self {
        case .live(let channelID): "live|\(channelID)"
        case .sports(let eventID, let channelID): "sports|\(eventID)|\(channelID)"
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

/// tvOS shell session. Owns presentation state and currently drives Live TV / Sports
/// from the shared Domain and Sports catalog types. Full `IPTVService` wiring lands
/// in a later round once the provider stack is compiled into this target.
@MainActor
@Observable
final class HayReelSession {
    var selectedTab: HayReelTab = .home
    var playback: HayReelPlaybackRoute?
    var sportsDetail: HayReelSportsDetailRoute?

    /// Shared AetherEngine host so channel zap reuses one engine across tunes.
    let player = HayReelPlayerController()

    private(set) var channels: [IPTVChannel] = []
    private(set) var programsByChannelID: [String: [EPGProgram]] = [:]
    private(set) var favoriteChannelIDs: Set<String> = []
    private(set) var recentChannelIDs: [String] = []
    private(set) var guideCategory: String?
    private(set) var guideFavoritesOnly = false
    private(set) var sportsEvents: [SportsEvent] = []
    private(set) var feedGames: [SportsFeedGame] = []
    private(set) var feedLoading = false
    private(set) var feedError: String?
    private(set) var selectedLeague: SportsLeague?
    private(set) var favoriteLeagues: Set<String> = []
    private(set) var favoriteTeams: Set<String> = []
    private(set) var usingPreviewCatalog = true
    private(set) var lastRefreshed: Date?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let feed = SportsFeedClient()
    @ObservationIgnored private var feedGeneration = 0

    private static let favoritesKey = "hayreel.tv.favorites"
    private static let recentsKey = "hayreel.tv.recents"
    private static let leaguesKey = "hayreel.tv.sports.leagues"
    private static let teamsKey = "hayreel.tv.sports.teams"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favoriteChannelIDs = Set(defaults.stringArray(forKey: Self.favoritesKey) ?? [])
        recentChannelIDs = defaults.stringArray(forKey: Self.recentsKey) ?? []
        favoriteLeagues = Set(defaults.stringArray(forKey: Self.leaguesKey) ?? [])
        favoriteTeams = Set(defaults.stringArray(forKey: Self.teamsKey) ?? [])
        loadPreviewCatalog()
    }

    var categories: [IPTVCategory] {
        IPTVGuideCatalog(channels: channels, providerID: channels.first?.providerID).categories
    }

    var visibleChannels: [IPTVChannel] {
        IPTVGuideCatalog(channels: channels, providerID: channels.first?.providerID)
            .rows(
                category: guideCategory,
                favoritesOnly: guideFavoritesOnly,
                favoriteIDs: favoriteChannelIDs
            )
    }

    var favoriteChannels: [IPTVChannel] {
        IPTVGuideCatalog(channels: channels, providerID: channels.first?.providerID)
            .favorites(for: favoriteChannelIDs)
    }

    var recentChannels: [IPTVChannel] {
        let catalog = IPTVGuideCatalog(channels: channels, providerID: channels.first?.providerID)
        return catalog.channels(for: recentChannelIDs)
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

    func sportsEvent(id: String) -> SportsEvent? {
        sportsEvents.first { $0.id == id }
    }

    func feedGame(id: String) -> SportsFeedGame? {
        feedGames.first { $0.id == id }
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
        usingPreviewCatalog = preview
        lastRefreshed = now
        let listings = channels.map {
            SportsListing(channel: $0, programs: self.programs(for: $0))
        }
        sportsEvents = SportsHubCatalog.events(from: listings, now: now)
    }

    func setGuideCategory(_ category: String?) {
        guideCategory = category
        if category != nil {
            guideFavoritesOnly = false
        }
    }

    func setGuideFavoritesOnly(_ favoritesOnly: Bool) {
        guideFavoritesOnly = favoritesOnly
        if favoritesOnly {
            guideCategory = nil
        }
    }

    func toggleFavorite(_ channel: IPTVChannel) {
        if !favoriteChannelIDs.insert(channel.id).inserted {
            favoriteChannelIDs.remove(channel.id)
        }
        defaults.set(Array(favoriteChannelIDs).sorted(), forKey: Self.favoritesKey)
    }

    func isFavorite(_ channel: IPTVChannel) -> Bool {
        favoriteChannelIDs.contains(channel.id)
    }

    func recordRecent(_ channel: IPTVChannel) {
        var next = recentChannelIDs.filter { $0 != channel.id }
        next.insert(channel.id, at: 0)
        recentChannelIDs = Array(next.prefix(20))
        defaults.set(recentChannelIDs, forKey: Self.recentsKey)
    }

    func tune(to channel: IPTVChannel) {
        recordRecent(channel)
        playback = .live(channelID: channel.id)
    }

    func zap(offset: Int) {
        let channelID: String?
        switch playback {
        case .live(let id):
            channelID = id
        case .sports(_, let id):
            channelID = id
        case nil:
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
        tune(to: zapList[next])
    }

    func openSportsDetail(event: SportsEvent) {
        sportsDetail = .guide(eventID: event.id)
    }

    func openSportsDetail(game: SportsFeedGame) {
        sportsDetail = .feed(gameID: game.id)
    }

    func dismissSportsDetail() {
        sportsDetail = nil
    }

    /// Live matchups use the sports playback route; otherwise tune the channel as Live TV.
    func watchSports(event: SportsEvent, channel: IPTVChannel) {
        recordRecent(channel)
        sportsDetail = nil
        if SportsWatchPlan(channel: channel, event: event) != nil {
            playback = .sports(eventID: event.id, channelID: channel.id)
        } else {
            playback = .live(channelID: channel.id)
        }
    }

    func watchSports(game: SportsFeedGame, channel: IPTVChannel) {
        if let event = game.watchEvent() {
            watchSports(event: event, channel: channel)
            return
        }
        recordRecent(channel)
        sportsDetail = nil
        playback = .live(channelID: channel.id)
    }

    func dismissPlayback() {
        player.stop()
        playback = nil
    }

    func channel(id: String) -> IPTVChannel? {
        channels.first { $0.id == id }
    }

    func setSelectedLeague(_ league: SportsLeague?) {
        selectedLeague = league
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
        let listings = channels.map { SportsListing(channel: $0, programs: programs(for: $0)) }
        let leagues = selectedLeague.map { [$0] } ?? (SportsFeedMapping.paths.map(\.0) + [.soccer])
        var games: [SportsFeedGame] = []
        var failures = 0
        for league in leagues {
            if Task.isCancelled || generation != feedGeneration { break }
            do {
                let result = try await feed.games(for: league, date: now)
                games += result.games.map {
                    $0.withChannels(SportsFeedMatcher.channels(for: $0, listings: listings))
                }
            } catch {
                failures += 1
            }
        }
        guard generation == feedGeneration else { return }
        if !games.isEmpty || failures == 0 {
            feedGames = games.sorted { $0.start < $1.start }
        }
        feedError = failures > 0 ? "Some sports feeds are unavailable." : nil
        feedLoading = false
    }
}
