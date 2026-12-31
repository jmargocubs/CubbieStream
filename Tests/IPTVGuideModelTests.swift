import Foundation

// Focused host tests for IPTVGuideModel (Build 3 Worker C) against a real IPTVService holding a
// 40,000-channel M3U catalog: catalog grouping off the main actor, category / favorites / search rows,
// the paging window, stale-search cancellation, per-provider browsing-context restoration and
// provider switching. Host-side only; timings are ceilings, not device measurements.

private final class MemoryStore: SessionStorage {
    var values: [String: String] = [:]
    func save(_ value: String, account: String) throws { values[account] = value }
    func read(account: String) -> String? { values[account] }
    func delete(account: String) { values[account] = nil }
}

private func playlist(count: Int, categories: Int) -> Data {
    var text = "#EXTM3U\n"
    text.reserveCapacity(count * 110)
    for index in 0..<count {
        text += "#EXTINF:-1 tvg-id=\"ch\(index)\" group-title=\"Category \(index % categories)\",Channel \(index)\n"
        text += "https://stream.example.test/\(index).ts\n"
    }
    return Data(text.utf8)
}

@MainActor private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError("FAIL: \(message)") }
}

@main
struct IPTVGuideModelTests {
    @MainActor static func main() async throws {
        let suite = "IPTVGuideModelTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: cache) }
        let service = IPTVService(keychain: MemoryStore(), defaults: defaults, cacheDirectory: cache)

        try await service.addM3UFile(name: "Big", data: playlist(count: 40_000, categories: 40))
        let big = service.selectedProviderID!
        try await service.addM3UFile(name: "Small", data: playlist(count: 3, categories: 1))
        let small = service.selectedProviderID!
        check(big != small && service.channels.count == 40_003, "two providers imported")
        service.selectProvider(id: big)

        // Catalog grouping.
        let model = IPTVGuideModel(defaults: defaults)
        check(model.catalog.channels.isEmpty && model.rows.isEmpty, "starts empty")
        let started = Date.now
        await model.rebuildCatalog(service: service)
        let built = Date.now.timeIntervalSince(started)
        check(model.catalog.providerID == big && model.catalog.channels.count == 40_000, "catalog is the selected provider only")
        check(model.catalog.categories.count == 40 && !model.isBuildingCatalog, "forty categories")
        check(built < 5, "catalog build took \(built)s")
        check(model.catalogRevision == 1, "revision bumps once per build")
        let key = IPTVGuideModel.catalogKey(for: service)
        check(key == IPTVGuideModel.catalogKey(for: service) && key.providerID == big, "catalog key is stable")
        service.selectProvider(id: small)
        check(IPTVGuideModel.catalogKey(for: service) != key, "switching provider changes the catalog key")
        service.selectProvider(id: big)

        // Rows and paging.
        await model.updateRows(service: service)
        check(model.rows.count == 40_000 && !model.isSearching, "all rows")
        check(model.visibleRows.count == IPTVGuidePager.pageSize, "only the first page is handed to the grid")
        model.rowAppeared(model.rows[0])
        check(model.visibleRows.count == IPTVGuidePager.pageSize, "an early row does not grow the window")
        model.rowAppeared(model.rows[IPTVGuidePager.pageSize - 4])
        check(model.visibleRows.count == IPTVGuidePager.pageSize * 2, "a row near the end of the window grows it")
        model.rowAppeared(model.rows[10_000])
        check(model.visibleRows.count == IPTVGuidePager.pageSize * 2, "a row outside the window is ignored")

        // Category filter resets paging.
        model.category = "Category 3"
        await model.updateRows(service: service)
        check(model.rows.count == 1_000 && model.rows.allSatisfy { $0.category == "Category 3" }, "category rows")
        check(model.visibleRows.count == IPTVGuidePager.pageSize, "paging resets on a filter change")
        check(model.isFiltering, "isFiltering")
        let rowsKey = model.rowsKey

        // Favorites mirror the service and re-derive rows.
        let favorite = model.rows[0]
        model.toggleFavorite(favorite, service: service)
        check(service.isFavorite(favorite) && model.favoriteIDs == [favorite.id], "toggle writes through and mirrors")
        check(model.favoriteChannels.map(\.id) == [favorite.id], "favorite shelf")
        check(model.rowsKey == rowsKey, "favorites do not re-derive rows unless favorites-only")
        model.favoritesOnly = true
        check(model.rowsKey != rowsKey, "favorites-only changes the rows key")
        await model.updateRows(service: service)
        check(model.rows.map(\.id) == [favorite.id], "favorites only within a category")
        let revisionBefore = model.rowsKey
        model.toggleFavorite(favorite, service: service)
        check(model.favoriteIDs.isEmpty && model.rowsKey != revisionBefore, "removing a favorite re-derives favorites-only rows")
        await model.updateRows(service: service)
        check(model.rows.isEmpty && model.favoritesOnly, "no favorites left")
        service.markWatched(model.catalog.channels[7])
        model.refreshPersonalLists(service: service)
        check(model.recentChannels.map(\.id) == [model.catalog.channels[7].id], "recents mirror the service")

        // Search.
        model.clearFilters()
        check(!model.isFiltering && model.category == nil && !model.favoritesOnly && model.query.isEmpty, "clearFilters")
        model.query = "  channel 39999  "
        let searchStart = Date.now
        await model.updateRows(service: service)
        let searched = Date.now.timeIntervalSince(searchStart)
        check(model.rows.first?.name == "Channel 39999" && !model.isSearching, "search finds the channel")
        check(model.rows.count <= IPTVGuideModel.searchLimit, "search is bounded")
        check(searched < 5, "searching 40,000 channels took \(searched)s")
        model.query = "channel 1"
        model.category = "Category 1"
        await model.updateRows(service: service)
        check(!model.rows.isEmpty && model.rows.allSatisfy { $0.category == "Category 1" }, "search is narrowed by the category")

        // A cancelled search never publishes.
        model.category = nil
        model.query = "channel 1"
        let stale = Task { @MainActor in await model.updateRows(service: service) }
        await Task.yield()
        model.query = "channel 39998"
        stale.cancel()
        await stale.value
        await model.updateRows(service: service)
        check(model.rows.first?.name == "Channel 39998", "the newest search wins")
        model.query = "zzzz no such channel"
        await model.updateRows(service: service)
        check(model.rows.isEmpty && !model.isSearching, "a search with no matches ends with no rows")

        // Reconcile: a category the refreshed catalog lacks is dropped.
        model.clearFilters()
        model.category = "Vanished"
        await model.rebuildCatalog(service: service)
        check(model.category == nil, "stale category dropped on rebuild")

        // Browsing-context restoration across model instances (a relaunch) and providers.
        model.category = "Category 7"
        await model.updateRows(service: service)
        let opened = model.rows[500]
        model.didOpen(opened)
        let leading = Date.now.addingTimeInterval(2 * 3_600)
        model.saveContext(providerID: big, leadingTime: leading)
        model.saveContext(providerID: small, leadingTime: leading) // stale provider: must be ignored
        let store = IPTVGuideBrowsingStore(defaults: defaults)
        check(store.context(for: small) == nil, "a stale provider id never writes")
        check(store.context(for: big)?.channelID == opened.id && store.context(for: big)?.category == "Category 7", "context saved")

        let relaunched = IPTVGuideModel(defaults: defaults)
        await relaunched.rebuildCatalog(service: service)
        check(relaunched.category == "Category 7" && relaunched.lastOpenedChannelID == opened.id, "filters restored")
        check(relaunched.restoreRequest == nil, "rows are not derived yet, so no restore request")
        await relaunched.updateRows(service: service)
        check(relaunched.rows.count == 1_000, "restored category rows")
        let request = relaunched.restoreRequest
        check(request?.rowIndex == 500 && request?.leadingTime == leading, "restore targets the opened channel and the time")
        check(relaunched.visibleRows.count > 500 + IPTVGuidePager.prefetch, "the pager covers the restored row")
        check(relaunched.visibleRows.count < 1_000, "but not the whole category")
        relaunched.consumeRestore(IPTVGuideRestoreRequest(serial: 99, leadingTime: nil, rowIndex: nil))
        check(relaunched.restoreRequest == request, "a stale consume does not clear a newer request")
        relaunched.consumeRestore(request!)
        check(relaunched.restoreRequest == nil, "consume clears the request")
        await relaunched.updateRows(service: service)
        check(relaunched.restoreRequest == nil && relaunched.visibleRows.count == IPTVGuidePager.pageSize,
              "a restore is applied once")

        let jumpAt = Date(timeIntervalSince1970: 1_800_000_000)
        relaunched.requestJumpToNow(at: jumpAt)
        check(relaunched.restoreRequest?.leadingTime == jumpAt.addingTimeInterval(-30 * 60),
              "jump-to-now places thirty minutes of history at the leading edge")
        check(relaunched.restoreRequest?.rowIndex == nil, "jump-to-now without a channel stays on the time axis only")
        relaunched.consumeRestore(relaunched.restoreRequest!)
        check(relaunched.restoreRequest == nil, "jump-to-now request is consumable")

        let deepChannel = relaunched.rows[120]
        relaunched.requestJumpToNow(at: jumpAt, channelID: deepChannel.id)
        check(relaunched.restoreRequest?.rowIndex == 120,
              "jump-to-now with a playing channel scrolls that row into the pager window")
        check(relaunched.visibleRows.count > 120 + IPTVGuidePager.prefetch,
              "pager widens to cover the playing channel")
        relaunched.consumeRestore(relaunched.restoreRequest!)

        // Switching to a provider with no saved context starts unfiltered.
        service.selectProvider(id: small)
        await relaunched.rebuildCatalog(service: service)
        await relaunched.updateRows(service: service)
        check(relaunched.catalog.providerID == small && relaunched.rows.count == 3, "small provider catalog")
        check(relaunched.category == nil && !relaunched.favoritesOnly && relaunched.query.isEmpty, "filters cleared for a new provider")
        check(relaunched.restoreRequest == nil, "nothing to restore")
        // Switching back restores the first provider's context.
        service.selectProvider(id: big)
        await relaunched.rebuildCatalog(service: service)
        check(relaunched.category == "Category 7", "the first provider's context returns")

        // The Classic Favorites destination includes both providers, even
        // when both have a identically named channel with the same EPG ID.
        let pair = service.channels.filter { $0.name == "Channel 0" }
        check(pair.count == 2 && pair[0].id != pair[1].id, "provider channel identities are distinct")
        for channel in pair where !service.isFavorite(channel) { service.toggleFavorite(channel) }
        let globalFavorites = await service.liveFavoritesAcrossProviders()
        check(Set(pair.map(\.id)).isSubset(of: Set(globalFavorites.map(\.id))), "all-provider favorites")
        let newService = IPTVService(keychain: MemoryStore(), defaults: defaults, cacheDirectory: cache)
        check(pair.allSatisfy { newService.isFavorite($0) }, "favorites survive service recreation")

        relaunched.forget(providerID: big)
        check(store.context(for: big) == nil, "forget drops the saved context")

        // A provider with no channels yet.
        let empty = IPTVGuideModel(defaults: defaults)
        service.removeProvider(id: big)
        service.removeProvider(id: small)
        await empty.rebuildCatalog(service: service)
        await empty.updateRows(service: service)
        check(empty.catalog.channels.isEmpty && empty.rows.isEmpty && empty.visibleRows.isEmpty, "no providers, no rows")
        check(IPTVGuideContentState.resolve(hasProviders: false, isLoading: false, errorMessage: nil,
                                            channelCount: 0, visibleCount: 0) == .setup, "setup state")
        print("IPTV guide model tests passed")
    }
}
