import Foundation
import Observation

/// Presentation state only. IPTVService remains the sole catalog/guide cache and owner.
@MainActor
@Observable
final class SportsHubStore {
    private let feed = SportsFeedClient()
    private(set) var feedGames: [SportsFeedGame] = []
    private(set) var feedLoading = false
    private(set) var feedStale = false
    private(set) var feedError: String?
    private(set) var detail: SportsFeedDetail?
    private(set) var detailLoading = false
    private(set) var detailStale = false
    private(set) var detailError: String?
    private var feedGeneration = 0
    private var detailGeneration = 0
    var selectedSoccerKey = "eng.1"
    private(set) var events: [SportsEvent] = []
    private(set) var isShowingCachedGuide = false
    private var providerID: UUID?
    private var lastFreshAt: Date?
    var selectedLeague: SportsLeague?

    var visibleEvents: [SportsEvent] {
        guard let selectedLeague else { return events }
        return events.filter { $0.league == selectedLeague }
    }

    var liveEvents: [SportsEvent] { visibleEvents.filter { $0.isLive(at: .now) } }

    var visibleFeedGames: [SportsFeedGame] {
        guard let selectedLeague else { return feedGames }
        return feedGames.filter { game in
            guard game.league == selectedLeague else { return false }
            if selectedLeague == .soccer {
                return game.competition == SportsSoccerRegistry.verified.first(where: { $0.key == selectedSoccerKey })?.name
            }
            return true
        }
    }

    func loadFeed(listings: [SportsListing], now: Date = .now) async {
        feedGeneration += 1
        let generation = feedGeneration
        feedLoading = true
        feedError = nil
        let leagues = selectedLeague.map { [$0] } ?? (SportsFeedMapping.paths.map { $0.0 } + [.soccer])
        var games: [SportsFeedGame] = []
        var stale = false
        var failures = 0
        // Serial requests respect the source-wide rate floor and bound work.
        for league in leagues {
            if Task.isCancelled || generation != feedGeneration { break }
            do {
                let result = try await feed.games(for: league, date: now,
                    competitionKey: league == .soccer ? selectedSoccerKey : nil)
                games += result.games.map { $0.withChannels(SportsFeedMatcher.channels(for: $0, listings: listings, now: now)) }
                stale = stale || result.stale
            } catch { failures += 1 }
        }
        guard generation == feedGeneration, !Task.isCancelled else { return }
        if !games.isEmpty || failures == 0 {
            feedGames = games.sorted { $0.start < $1.start }
            feedStale = stale
        } else if !feedGames.isEmpty {
            feedStale = true
        }
        feedError = failures > 0 ? "Some sports feeds are unavailable; only received games are shown." : nil
        feedLoading = false
    }

    func loadDetail(for game: SportsFeedGame) async {
        detailGeneration += 1
        let generation = detailGeneration
        detail = nil
        detailError = nil
        detailLoading = true
        do {
            let result = try await feed.detail(for: game)
            guard generation == detailGeneration else { return }
            detail = result.0
            detailStale = result.1
        } catch {
            guard generation == detailGeneration else { return }
            detail = nil
            detailStale = false
            detailError = game.source == "Sleeper"
                ? "Sleeper does not provide this game's box score or news."
                : (game.league == .atp || game.league == .wta)
                    ? "ESPN does not publish a match summary for tennis. Set scores remain on the scoreboard."
                    : "Game details are unavailable from ESPN right now."
        }
        detailLoading = false
    }

    func clearDetail() {
        detailGeneration += 1
        detail = nil
        detailError = nil
        detailLoading = false
    }

    func update(providerID: UUID?, listings: [SportsListing], now: Date = .now) {
        if self.providerID != providerID {
            self.providerID = providerID
            events = []
            isShowingCachedGuide = false
            lastFreshAt = nil
        }
        guard providerID != nil else { return }
        let latest = SportsHubCatalog.events(from: listings, now: now)
        if !latest.isEmpty {
            events = latest
            isShowingCachedGuide = false
            lastFreshAt = now
        } else if !events.isEmpty && !listings.isEmpty && listings.allSatisfy({ $0.programs.isEmpty }),
                  let lastFreshAt, now.timeIntervalSince(lastFreshAt) < 3_600 {
            // A transient guide refresh can briefly empty the in-memory schedule.
            // Keep the last guide snapshot, clearly labelled, for this provider only.
            isShowingCachedGuide = true
        } else {
            events = []
            isShowingCachedGuide = false
            lastFreshAt = nil
        }
    }
}
