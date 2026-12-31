import Foundation
import Observation

// Provenance (Kyro X Live TV guide, Build 3 Worker C)
// The guide's filter/search/restore orchestration is adapted from the Kyro-original donor
// jmargocubs/Kyro @ ae62d49f (Guide/LiveTVGuideView.swift rebuildRows/updateSearch/browsing context
// and LiveTVPagedChannelModel.swift). It reads IPTVService (channels, search, favorites, recents) and
// never owns a catalog, guide cache, engine or playback session of its own.

/// A request for the grid to scroll back to where the viewer left it.
struct IPTVGuideRestoreRequest: Equatable {
    let serial: Int
    let leadingTime: Date?
    let rowIndex: Int?
}

/// What re-derives the grid rows. Anything in here changing re-runs `IPTVGuideModel.updateRows`.
struct IPTVGuideRowsKey: Hashable {
    let catalogRevision: Int
    let category: String?
    let favoritesOnly: Bool
    let favoritesRevision: Int
    let query: String
}

/// What re-builds the grouped catalog. Cheap to compute from `IPTVService`, no 40,000-row walk.
struct IPTVGuideCatalogKey: Hashable {
    let providerID: UUID?
    let channelCount: Int
    let lastRefresh: Date?
}

@MainActor
@Observable
final class IPTVGuideModel {
    static let searchLimit = 400
    static let searchDebounce: Duration = .milliseconds(250)

    private(set) var catalog = IPTVGuideCatalog.empty
    /// True until the first catalog for the selected provider has been built.
    private(set) var isBuildingCatalog = false
    /// Filtered, searched rows. The grid renders only `visibleRows`.
    private(set) var rows: [IPTVChannel] = []
    private(set) var pager = IPTVGuidePager()
    private(set) var favoriteIDs: Set<String> = []
    private(set) var favoriteChannels: [IPTVChannel] = []
    private(set) var recentChannels: [IPTVChannel] = []
    private(set) var isSearching = false
    private(set) var catalogRevision = 0
    private(set) var favoritesRevision = 0
    private(set) var restoreRequest: IPTVGuideRestoreRequest?
    /// The last channel opened from the guide; anchors the vertical position when restoring.
    private(set) var lastOpenedChannelID: String?

    var category: String?
    var favoritesOnly = false
    var query = ""

    @ObservationIgnored private var generation = IPTVSearchGenerationGate()
    @ObservationIgnored private var restoredProviderID: UUID?
    @ObservationIgnored private var pendingRestore: IPTVGuideBrowsingContext?
    @ObservationIgnored private var restoreSerial = 0
    @ObservationIgnored private let store: IPTVGuideBrowsingStore

    init(defaults: UserDefaults = .standard) {
        store = IPTVGuideBrowsingStore(defaults: defaults)
    }

    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isFiltering: Bool { category != nil || favoritesOnly || !trimmedQuery.isEmpty }
    var visibleRows: ArraySlice<IPTVChannel> { rows.prefix(pager.visibleCount(total: rows.count)) }

    var rowsKey: IPTVGuideRowsKey {
        IPTVGuideRowsKey(catalogRevision: catalogRevision, category: category, favoritesOnly: favoritesOnly,
                         favoritesRevision: favoritesOnly ? favoritesRevision : 0, query: trimmedQuery)
    }

    static func catalogKey(for service: IPTVService) -> IPTVGuideCatalogKey {
        let id = service.selectedProviderID
        let provider = service.providers.first { $0.id == id }
        return IPTVGuideCatalogKey(providerID: id, channelCount: service.channels.count,
                                   lastRefresh: provider?.lastRefresh)
    }

    // MARK: Catalog

    /// Regroups the selected provider's channels off the main actor, restores that provider's saved
    /// browsing context the first time it is shown, and bumps `catalogRevision` so rows re-derive.
    func rebuildCatalog(service: IPTVService, restoresSearch: Bool = true) async {
        let providerID = service.selectedProviderID
        let source = service.channels
        isBuildingCatalog = true
        let built = await Task.detached(priority: .userInitiated) {
            IPTVGuideCatalog(channels: source, providerID: providerID)
        }.value
        guard !Task.isCancelled else { return }
        isBuildingCatalog = false
        catalog = built
        if let category, !built.contains(category: category) { self.category = nil }
        if let providerID, restoredProviderID != providerID, !built.channels.isEmpty {
            restoredProviderID = providerID
            if let saved = store.context(for: providerID)?.reconciled(with: built) {
                category = saved.category
                favoritesOnly = saved.favoritesOnly
                query = restoresSearch ? saved.searchQuery : ""
                pendingRestore = saved
                lastOpenedChannelID = saved.channelID
            } else {
                // A provider with no saved context starts unfiltered, not with the last provider's filters.
                clearFilters()
                lastOpenedChannelID = nil
            }
        } else if providerID == nil {
            restoredProviderID = nil
        }
        refreshPersonalLists(service: service)
        catalogRevision &+= 1
    }

    /// Favorites and recents are UserDefaults-backed in the service and not observable, so the guide
    /// mirrors them: on appear, after a catalog change, and after every toggle made here.
    func refreshPersonalLists(service: IPTVService) {
        let favorites = catalog.favorites(for: service.liveFavoriteIDs)
        favoriteChannels = favorites
        let ids = Set(favorites.map(\.id))
        if ids != favoriteIDs {
            favoriteIDs = ids
            favoritesRevision &+= 1
        }
        recentChannels = catalog.channels(for: service.liveRecentIDs)
    }

    func toggleFavorite(_ channel: IPTVChannel, service: IPTVService) {
        service.toggleFavorite(channel)
        refreshPersonalLists(service: service)
    }

    // MARK: Rows

    /// Re-derives `rows` for the current filters, running a debounced search when there is a query.
    func updateRows(service: IPTVService) async {
        generation.advance()
        let token = generation.current
        let value = trimmedQuery
        guard !value.isEmpty else {
            isSearching = false
            applyRows(catalog.rows(category: category, favoritesOnly: favoritesOnly, favoriteIDs: favoriteIDs))
            return
        }
        isSearching = true
        try? await Task.sleep(for: Self.searchDebounce)
        guard !Task.isCancelled, generation.accepts(token) else { return }
        let results = await service.searchChannels(query: value, limit: Self.searchLimit)
        guard !Task.isCancelled, generation.accepts(token) else { return }
        isSearching = false
        applyRows(IPTVGuideCatalog.narrow(results, category: category, favoritesOnly: favoritesOnly,
                                          favoriteIDs: favoriteIDs))
    }

    private func applyRows(_ next: [IPTVChannel]) {
        rows = next
        pager.reset()
        guard let restore = pendingRestore, !catalog.channels.isEmpty else { return }
        pendingRestore = nil
        var index: Int?
        if let id = restore.channelID { index = next.firstIndex { $0.id == id } }
        if let index { pager.ensure(index: index) }
        guard restore.leadingTime != nil || index != nil else { return }
        restoreSerial += 1
        restoreRequest = IPTVGuideRestoreRequest(serial: restoreSerial, leadingTime: restore.leadingTime, rowIndex: index)
    }

    func rowAppeared(_ channel: IPTVChannel) {
        // Only the last page's tail can grow the window; skip the index lookup for everything else.
        let limit = pager.limit
        guard rows.count > limit else { return }
        let tail = rows.prefix(limit).suffix(IPTVGuidePager.prefetch)
        guard let offset = tail.firstIndex(where: { $0.id == channel.id }) else { return }
        pager.rowAppeared(index: offset, total: rows.count)
    }

    func consumeRestore(_ request: IPTVGuideRestoreRequest) {
        if restoreRequest == request { restoreRequest = nil }
    }

    /// Jump the grid so "now" is visible (30 minutes of history at the leading edge).
    /// When `channelID` is in the current rows, also scroll vertically to that channel.
    func requestJumpToNow(at now: Date = .now, channelID: String? = nil) {
        restoreSerial += 1
        var index: Int?
        if let channelID, let found = rows.firstIndex(where: { $0.id == channelID }) {
            index = found
            pager.ensure(index: found)
        }
        restoreRequest = IPTVGuideRestoreRequest(
            serial: restoreSerial,
            leadingTime: now.addingTimeInterval(-30 * 60),
            rowIndex: index)
    }

    func clearFilters() {
        category = nil
        favoritesOnly = false
        query = ""
    }

    // MARK: Browsing context

    func didOpen(_ channel: IPTVChannel) { lastOpenedChannelID = channel.id }

    func currentContext(leadingTime: Date?) -> IPTVGuideBrowsingContext {
        IPTVGuideBrowsingContext(category: category, favoritesOnly: favoritesOnly, searchQuery: trimmedQuery,
                                 leadingTime: leadingTime, channelID: lastOpenedChannelID)
    }

    /// Saves for the provider whose catalog is currently built; a stale provider id is ignored so a
    /// provider switch can never write one provider's filters onto another.
    func saveContext(providerID: UUID?, leadingTime: Date?) {
        guard let providerID, !catalog.channels.isEmpty, catalog.providerID == providerID else { return }
        store.save(currentContext(leadingTime: leadingTime), for: providerID)
    }

    /// The saved context is dropped with its provider.
    func forget(providerID: UUID) {
        store.remove(providerID: providerID)
        if restoredProviderID == providerID { restoredProviderID = nil }
    }
}
