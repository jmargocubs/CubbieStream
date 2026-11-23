import Foundation
import Observation

/// Presentation state only. IPTVService remains the sole catalog/guide cache and owner.
@MainActor
@Observable
final class SportsHubStore {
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
