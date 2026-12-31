import Foundation
import Observation

enum HayReelTab: String, CaseIterable, Identifiable {
    case home, liveTV, sports, library, downloads, settings

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "Home"
        case .liveTV: "Live TV"
        case .sports: "Sports"
        case .library: "Library"
        case .downloads: "Downloads"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house.fill"
        case .liveTV: "tv"
        case .sports: "sportscourt.fill"
        case .library: "square.stack.fill"
        case .downloads: "arrow.down.circle.fill"
        case .settings: "gearshape.fill"
        }
    }
}

enum HayReelPlaybackRoute: Equatable, Identifiable {
    case live(channelID: String)
    case sports(eventID: String, channelID: String)
    case library(itemID: String)

    var id: String {
        switch self {
        case .live(let channelID): "live|\(channelID)"
        case .sports(let eventID, let channelID): "sports|\(eventID)|\(channelID)"
        case .library(let itemID): "library|\(itemID)"
        }
    }

    var supportsChannelZap: Bool {
        switch self {
        case .live, .sports: true
        case .library: false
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

/// tvOS shell session. Owns presentation state and currently drives Live TV / Sports /
/// Library / Downloads from the shared Domain and Sports catalog types. Full provider
/// wiring lands in a later round once the adapter stack is compiled into this target.
@MainActor
@Observable
final class HayReelSession {
    var selectedTab: HayReelTab = .home
    var playback: HayReelPlaybackRoute?
    var sportsDetail: HayReelSportsDetailRoute?
    var libraryDetail: HayReelLibraryDetailRoute?

    /// Shared AetherEngine host so channel zap and library play reuse one engine.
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

    private(set) var movies: [MediaItem] = []
    private(set) var series: [MediaItem] = []
    private(set) var episodes: [MediaItem] = []
    private(set) var collections: [MediaCollection] = []
    private(set) var favoriteLibraryIDs: Set<String> = []
    private(set) var collectionMembersByID: [String: [String]] = [:]

    private(set) var downloads: [HayReelDownloadItem] = []

    private(set) var usingPreviewCatalog = true
    private(set) var lastRefreshed: Date?
    private(set) var topShelfSnapshot = HayReelTopShelfStore.loadOrEmpty()
    private(set) var topShelfPublished = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let feed = SportsFeedClient()
    @ObservationIgnored private var feedGeneration = 0
    @ObservationIgnored private var downloadPumpTask: Task<Void, Never>?

    private static let favoritesKey = "hayreel.tv.favorites"
    private static let recentsKey = "hayreel.tv.recents"
    private static let leaguesKey = "hayreel.tv.sports.leagues"
    private static let teamsKey = "hayreel.tv.sports.teams"
    private static let libraryFavoritesKey = "hayreel.tv.library.favorites"
    private static let maxConcurrentDownloads = 2

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favoriteChannelIDs = Set(defaults.stringArray(forKey: Self.favoritesKey) ?? [])
        recentChannelIDs = defaults.stringArray(forKey: Self.recentsKey) ?? []
        favoriteLeagues = Set(defaults.stringArray(forKey: Self.leaguesKey) ?? [])
        favoriteTeams = Set(defaults.stringArray(forKey: Self.teamsKey) ?? [])
        favoriteLibraryIDs = Set(defaults.stringArray(forKey: Self.libraryFavoritesKey) ?? [])
        downloads = HayReelDownloadStore.load(from: defaults)
        loadPreviewCatalog()
        seedPreviewDownloadsIfNeeded()
        publishTopShelf()
        ensureDownloadPumpRunning()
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
        publishTopShelf(now: now)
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

    func tune(to channel: IPTVChannel) {
        recordRecent(channel)
        playback = .live(channelID: channel.id)
    }

    func zap(offset: Int) {
        guard playback?.supportsChannelZap != false else { return }
        let channelID: String?
        switch playback {
        case .live(let id):
            channelID = id
        case .sports(_, let id):
            channelID = id
        case .library, nil:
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
        playback = .library(itemID: item.id)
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
        publishTopShelf()
    }

    @discardableResult
    func publishTopShelf(now: Date = .now) -> HayReelTopShelfSnapshot {
        let snapshot = HayReelTopShelfPublisher.publish(from: self, now: now)
        topShelfSnapshot = snapshot
        topShelfPublished = HayReelTopShelfStore.load() != nil
        return snapshot
    }

    func handleDeepLink(_ url: URL) {
        guard let destination = HayReelDeepLink.parse(url) else { return }
        switch destination {
        case .tab(let tab):
            selectedTab = hayReelTab(from: tab)
            playback = nil
            sportsDetail = nil
            libraryDetail = nil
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
        case .openSports(let eventID):
            selectedTab = .sports
            if let event = sportsEvent(id: eventID) {
                openSportsDetail(event: event)
            }
        case .openLibrary(let itemID):
            selectedTab = .library
            openLibraryDetail(itemID: itemID)
        }
    }

    private func hayReelTab(from tab: HayReelDeepLinkTab) -> HayReelTab {
        switch tab {
        case .home: .home
        case .liveTV: .liveTV
        case .sports: .sports
        case .library: .library
        case .downloads: .downloads
        case .settings: .settings
        }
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
}
