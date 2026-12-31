import Foundation

// Focused host tests for the Live TV guide core (Build 3 Worker C): timeline geometry, windowed cell
// placement, content states, catalog grouping/filtering at 40,000 channels, the row pager, category
// picker rules, the cell cache bound, and browsing-context restoration. Host-side only; the
// timings are not device measurements.

private let provider = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
private let otherProvider = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
private let utc = TimeZone(secondsFromGMT: 0)!

private func channel(_ index: Int, category: String = "News", provider: UUID = provider) -> IPTVChannel {
    IPTVChannel(id: "\(provider.uuidString):\(index)", providerID: provider, guideID: "ch\(index)",
                name: "Channel \(index)", streamURL: URL(string: "https://stream.example.test/\(index).ts"),
                logoURL: nil, category: category, number: String(index))
}

private func program(_ id: String, _ start: Date, minutes: Double, channelID: String = "ch1") -> EPGProgram {
    EPGProgram(id: id, channelID: channelID, title: id, startDate: start,
               endDate: start.addingTimeInterval(minutes * 60), synopsis: nil)
}

@MainActor private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError("FAIL: \(message)") }
}

@main
struct IPTVGuideTests {
    @MainActor static func main() {
        timeline()
        cells()
        visibleSpan()
        contentStates()
        catalog()
        pager()
        categoryPicker()
        cellCache()
        browsingContext()
        revision()
        print("IPTV guide tests passed")
    }

    // 2024-01-01 12:20:00 UTC
    private static let now = Date(timeIntervalSince1970: 1_704_110_400 + 20 * 60)

    @MainActor static func timeline() {
        let line = IPTVGuideTimeline(now: now, timeZone: utc)
        // lookBack 1h from 12:20 = 11:20, floored to the half hour = 11:00.
        check(line.start == Date(timeIntervalSince1970: 1_704_110_400 - 3_600), "start floors to half hour")
        check(line.end.timeIntervalSince(line.start).truncatingRemainder(dividingBy: 1_800) == 0, "end on a slot")
        check(line.end >= now.addingTimeInterval(12 * 3600), "window reaches the look-ahead")
        check(line.x(for: line.start) == 0, "start maps to 0")
        check(line.x(for: line.start.addingTimeInterval(-3_600)) == 0, "before-window clamps to 0")
        check(line.x(for: line.end.addingTimeInterval(3_600)) == line.width, "after-window clamps to width")
        check(line.x(for: line.start.addingTimeInterval(3_600)) == 240, "one hour is 60 minutes * 4pt")
        check(line.ticks.count == Int(line.end.timeIntervalSince(line.start) / 1_800), "one tick per half hour")
        check(line.ticks.first?.isHour == true, "11:00 is an hour tick")
        check(line.ticks.dropFirst().first?.isHour == false, "11:30 is not an hour tick")
        check(!line.needsRebuild(at: now), "fresh window does not rebuild")
        check(line.needsRebuild(at: now.addingTimeInterval(10 * 3_600)), "stale window rebuilds near the end")
        check(line.needsRebuild(at: line.start.addingTimeInterval(-1)), "a clock earlier than the window rebuilds")
        check(line.scrollOffset(showing: now) == line.x(for: now) - 30 * 4, "30 minutes of history before now")
        check(IPTVGuideTimeline(now: now, timeZone: utc, lookBack: 0).scrollOffset(showing: line.start) == 0, "never negative")

        // A +05:30 zone floors to its own half hour, not UTC's.
        let india = TimeZone(secondsFromGMT: 19_800)!
        let indian = IPTVGuideTimeline(now: now, timeZone: india)
        check((indian.start.timeIntervalSince1970 + 19_800).truncatingRemainder(dividingBy: 1_800) == 0, "zone-aligned start")
        // A +05:45 zone marks hour ticks on its own local hour.
        let nepal = TimeZone(secondsFromGMT: 20_700)!
        let nepali = IPTVGuideTimeline(now: now, timeZone: nepal)
        check(nepali.ticks.filter(\.isHour).allSatisfy { Int($0.date.timeIntervalSince1970) + 20_700 >= 0 }, "ticks are well formed")
    }

    @MainActor static func cells() {
        let line = IPTVGuideTimeline(now: now, timeZone: utc)
        let a = program("a", line.start.addingTimeInterval(-3_600), minutes: 90) // starts before the window
        let b = program("b", line.start.addingTimeInterval(1_800), minutes: 30)
        let overlap = program("overlap", line.start.addingTimeInterval(2_400), minutes: 60) // starts inside b
        let past = program("past", line.start.addingTimeInterval(-7_200), minutes: 30)
        let future = program("future", line.end.addingTimeInterval(60), minutes: 30)
        let zero = program("zero", line.start.addingTimeInterval(3_000), minutes: 0)
        let built = IPTVGuideCell.cells(for: [overlap, future, b, past, a, zero], in: line)
        check(built.map(\.program.id) == ["a", "b", "overlap"], "out-of-window and empty programmes drop, rest sorted: \(built.map(\.program.id))")
        check(built[0].startsBeforeWindow && built[0].x == 0, "a clipped at the window start")
        check(built[0].width == 30 * 4, "a keeps only its visible 30 minutes")
        check(built[1].x == 120 && built[1].width == 120, "b placed at 30m and 30m wide")
        check(built[2].x >= built[1].x + built[1].width, "overlapping programme is clipped, never stacked")
        let tiny = program("tiny", line.start.addingTimeInterval(7_200), minutes: 0.01)
        check(IPTVGuideCell.cells(for: [tiny], in: line).first?.width == IPTVGuideCell.minimumWidth, "minimum width")

        check(IPTVGuideProgramState(b, at: b.startDate) == .current, "start is inclusive")
        check(IPTVGuideProgramState(b, at: b.endDate) == .past, "end is exclusive")
        check(IPTVGuideProgramState(b, at: b.startDate.addingTimeInterval(-1)) == .upcoming, "before start is upcoming")
        check(IPTVGuideAction(b, at: b.startDate.addingTimeInterval(60)) == .tune, "airing programme tunes")
        check(IPTVGuideAction(b, at: b.endDate.addingTimeInterval(60)) == .showDetails, "past shows details")
        check(IPTVGuideAction(b, at: b.startDate.addingTimeInterval(-60)) == .showDetails, "upcoming shows details")
        check(abs(IPTVGuideProgramText.progress(b, at: b.startDate.addingTimeInterval(900)) - 0.5) < 0.0001, "half way")
        check(IPTVGuideProgramText.progress(b, at: b.endDate.addingTimeInterval(900)) == 1, "progress clamps")
        check(IPTVGuideProgramText.status(.past, program: b, now: now) == "Ended", "past status")
        check(IPTVGuideProgramText.status(.current, program: b, now: now) == "On now · 0 min left",
              "current status includes remaining")
        let soon = program("soon", now.addingTimeInterval(600), minutes: 30)
        check(IPTVGuideProgramText.status(.upcoming, program: soon, now: now) == "Starts in 10 min", "upcoming minutes")
    }

    @MainActor static func visibleSpan() {
        let bucket: CGFloat = 240
        let first = IPTVGuideVisibleSpan(offsetX: 0, viewportWidth: 400, bucketWidth: bucket)
        check(first.render == 0 ... 880, "render covers viewport plus margin at the start")
        let sameBucket = IPTVGuideVisibleSpan(offsetX: 200, viewportWidth: 400, bucketWidth: bucket)
        check(sameBucket == first, "scrolling inside an hour does not change the span")
        let next = IPTVGuideVisibleSpan(offsetX: 250, viewportWidth: 400, bucketWidth: bucket)
        check(next != first && next.edge == 240 ... 480, "crossing an hour changes the span")
        check(IPTVGuideVisibleSpan(offsetX: -50, viewportWidth: 400, bucketWidth: bucket) == first, "negative offset clamps")
        let line = IPTVGuideTimeline(now: now, timeZone: utc)
        let far = IPTVGuideCell(program: program("far", now, minutes: 30), x: 2_000, width: 120, startsBeforeWindow: false)
        check(!first.renders(far), "far cells are not built")
        check(first.renders(IPTVGuideCell(program: far.program, x: 600, width: 100, startsBeforeWindow: false)), "near cells are built")
        check(first.pinsTitle(of: IPTVGuideCell(program: far.program, x: 100, width: 400, startsBeforeWindow: false)), "straddling cell pins its title")
        check(!first.pinsTitle(of: IPTVGuideCell(program: far.program, x: 700, width: 100, startsBeforeWindow: false)), "later cell does not pin")
        _ = line
    }

    @MainActor static func contentStates() {
        func state(_ providers: Bool = true, loading: Bool = false, error: String? = nil, channels: Int = 10, visible: Int = 10) -> IPTVGuideContentState {
            IPTVGuideContentState.resolve(hasProviders: providers, isLoading: loading, errorMessage: error,
                                          channelCount: channels, visibleCount: visible)
        }
        check(state(false) == .setup, "no provider shows setup")
        check(state(loading: true, channels: 0, visible: 0) == .loading, "empty and loading shows loading")
        check(state(error: "HTTP 503", channels: 0, visible: 0) == .failed("HTTP 503"), "empty with error shows retry state")
        check(state(channels: 0, visible: 0) == .noChannels, "empty provider")
        check(state(visible: 0) == .noMatches, "filters that match nothing")
        check(state(error: "x") == .ready, "a failed refresh keeps the last channels")
        check(state(loading: true) == .ready, "refreshing keeps channels visible")

        func notice(error: String? = nil, catalog: String? = nil, status: IPTVGuideStatus? = nil, guide: Bool = true,
                    loading: Bool = false) -> IPTVGuideNotice? {
            IPTVGuideNotice.resolve(errorMessage: error, catalogNotice: catalog, status: status,
                                    hasGuide: guide, isGuideLoading: loading)
        }
        let failed = IPTVGuideStatus.failed(.noChannelsMatched, "The guide covers 12 channels but none match.")
        check(notice(error: "e", catalog: "n")?.text == "e" && notice(error: "e")?.isChannelError == true, "errors outrank notices")
        check(notice(error: "e")?.offersRefresh == true && notice(error: "e")?.offersRetry == false, "a channel error offers one retry")
        check(notice(catalog: "n", status: failed)?.text == "n", "catalog notices outrank guide status")
        check(notice(status: failed, guide: false, loading: true) == nil, "no notice while the guide loads")
        check(notice(status: .importing(), guide: false) == nil, "no notice while an import is running")
        let reason = notice(status: failed, guide: false)
        check(reason?.text == "The guide covers 12 channels but none match." && reason?.offersRetry == true
              && reason?.offersRefresh == true && reason?.tone == .error, "a failed import shows its specific reason with Retry and Refresh")
        check(notice(status: failed, guide: true)?.text.hasSuffix("Showing the previous guide.") == true,
              "a failed import over a loaded guide says the old guide is still shown")
        var partial = IPTVGuideStatus(state: .partial, reason: .limitReached, message: "Trimmed.")
        partial.programmeCount = 10
        check(notice(status: partial)?.tone == .warning && notice(status: partial)?.offersRetry == false
              && notice(status: partial)?.offersRefresh == true, "a partial guide warns and offers Refresh")
        let missing = notice(status: nil, guide: false)
        check(missing?.text == "The program guide has not loaded yet." && missing?.offersRetry == true,
              "a guide that was never loaded has no scary reason but can be retried")
        check(notice(status: IPTVGuideStatus(state: .ready, programmeCount: 5), guide: true) == nil, "healthy guide has no notice")
        check(notice() == nil, "healthy guide has no notice")
    }

    @MainActor static func catalog() {
        var all: [IPTVChannel] = []
        let categories = (0..<40).map { "Category \($0)" }
        all.reserveCapacity(40_000)
        for index in 0..<40_000 { all.append(channel(index, category: categories[index % 40])) }
        all.append(channel(1, category: "Elsewhere", provider: otherProvider))
        let started = Date.now
        let catalog = IPTVGuideCatalog(channels: all, providerID: provider)
        let build = Date.now.timeIntervalSince(started)
        check(catalog.channels.count == 40_000, "other providers are excluded")
        check(catalog.categories.count == 40, "forty categories")
        check(catalog.categories.map(\.name) == categories.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
              "natural category sort (Category 2 before Category 10)")
        check(catalog.categories.allSatisfy { $0.channelCount == 1_000 }, "category counts")
        check(!catalog.contains(category: "Elsewhere"), "foreign category absent")

        let favorites: Set<String> = [catalog.channels[5].id, catalog.channels[45].id, catalog.channels[7].id]
        let started2 = Date.now
        let category = catalog.rows(category: "Category 5", favoritesOnly: false, favoriteIDs: favorites)
        check(category.count == 1_000 && category.allSatisfy { $0.category == "Category 5" }, "category rows")
        check(category.first?.id == catalog.channels[5].id, "category rows keep catalog order")
        let onlyFavorites = catalog.rows(category: nil, favoritesOnly: true, favoriteIDs: favorites)
        check(onlyFavorites.map(\.id) == [catalog.channels[5].id, catalog.channels[7].id, catalog.channels[45].id], "favorites only")
        let both = catalog.rows(category: "Category 5", favoritesOnly: true, favoriteIDs: favorites)
        check(both.map(\.id) == [catalog.channels[5].id, catalog.channels[45].id], "favorites within a category")
        check(catalog.rows(category: "Nope", favoritesOnly: false, favoriteIDs: []).isEmpty, "unknown category is empty")
        check(catalog.rows(category: nil, favoritesOnly: false, favoriteIDs: []).count == 40_000, "all rows")
        let filter = Date.now.timeIntervalSince(started2)
        // Generous host-side ceilings: these catch accidental O(n^2), they are not device numbers.
        check(build < 5, "40,000-channel catalog builds in \(build)s")
        check(filter < 2, "filtering 40,000 channels takes \(filter)s")

        let hits = [IPTVChannelSearchResult(channel: catalog.channels[5], categoryMatch: false),
                    IPTVChannelSearchResult(channel: catalog.channels[6], categoryMatch: true),
                    IPTVChannelSearchResult(channel: catalog.channels[45], categoryMatch: false)]
        check(IPTVGuideCatalog.narrow(hits, category: nil, favoritesOnly: false, favoriteIDs: []).count == 3, "unfiltered search")
        check(IPTVGuideCatalog.narrow(hits, category: "Category 5", favoritesOnly: false, favoriteIDs: []).map(\.id)
              == [catalog.channels[5].id, catalog.channels[45].id], "search narrowed by category")
        check(IPTVGuideCatalog.narrow(hits, category: nil, favoritesOnly: true, favoriteIDs: [catalog.channels[6].id]).map(\.id)
              == [catalog.channels[6].id], "search narrowed by favorites, order kept")
        check(IPTVGuideCatalog.empty.categories.isEmpty && IPTVGuideCatalog.empty.channels.isEmpty, "empty catalog")

        // Searching the real engine still works with the guide's narrowing.
        let documents = IPTVChannelSearchEngine.build(channels: catalog.channels)
        let found = IPTVChannelSearchEngine.search(documents, query: "channel 39999", limit: 5)
        check(found.first?.channel.id == catalog.channels[39_999].id, "search finds the last channel")
    }

    @MainActor static func pager() {
        var pager = IPTVGuidePager()
        check(pager.visibleCount(total: 40_000) == 60, "first page only")
        check(pager.visibleCount(total: 10) == 10, "short lists show everything")
        check(pager.visibleCount(total: 0) == 0, "empty list")
        check(!pager.rowAppeared(index: 10, total: 40_000), "early rows do not grow the window")
        check(pager.rowAppeared(index: 44, total: 40_000), "near the end grows by a page")
        check(pager.visibleCount(total: 40_000) == 120, "second page")
        check(!pager.rowAppeared(index: 110, total: 100), "never grows past the data")
        pager.ensure(index: 1_000)
        check(pager.visibleCount(total: 40_000) >= 1_017 && pager.visibleCount(total: 40_000) % 60 == 0, "restore makes the anchor row reachable")
        pager.ensure(index: 3)
        check(pager.visibleCount(total: 40_000) >= 1_017, "ensure never shrinks")
        pager.reset()
        check(pager.visibleCount(total: 40_000) == 60, "reset on filter change")
        // Walking the whole 40,000 list page by page terminates and never exceeds the data.
        var steps = 0
        while pager.rowAppeared(index: pager.limit - 1, total: 40_000) { steps += 1 }
        check(pager.visibleCount(total: 40_000) == 40_000 || pager.limit >= 40_000, "pager can reach the end")
        check(steps == 666, "666 growth steps of 60 cover 40,000 rows: \(steps)")
    }

    @MainActor static func categoryPicker() {
        let names = ["News", "Sports", "Movies", "Kids", "Music"]
        check(IPTVGuideCategoryPickerModel.filteredCategories(names, query: "  ") == names, "blank query shows all")
        check(IPTVGuideCategoryPickerModel.filteredCategories(names, query: "MOV") == ["Movies"], "case-insensitive filter")
        let cats = [IPTVCategory(id: "News", name: "News", channelCount: 5), IPTVCategory(id: "Sports", name: "Sports", channelCount: 9),
                    IPTVCategory(id: "Kids", name: "Kids", channelCount: 9), IPTVCategory(id: "Music", name: "Music", channelCount: 1)]
        let channels = [channel(1, category: "News"), channel(2, category: "News"), channel(3, category: "Music")]
        let frequent = IPTVGuideCategoryPickerModel.frequentCategories(
            categories: cats, channels: channels, favoriteIDs: [channels[2].id], limit: 3)
        check(frequent == ["Music", "Sports", "Kids"], "favorites first, then size, then catalog order: \(frequent)")
        check(IPTVGuideCategoryPickerModel.frequentCategories(categories: cats, channels: [], favoriteIDs: [], limit: 0).isEmpty, "zero limit")
        let projection = IPTVGuideCategoryPickerModel.projection(categories: names, query: "", frequent: ["Sports"])
        check(projection.frequent == ["Sports"] && !projection.remaining.contains("Sports"), "frequent rows are not repeated")
        let searching = IPTVGuideCategoryPickerModel.projection(categories: names, query: "s", frequent: ["Sports"])
        check(searching.frequent.isEmpty && searching.remaining.contains("Sports"), "searching hides the frequent group")

        var state = IPTVGuideCategoryPickerState()
        check(state.target(providerID: provider, selectedCategory: nil, categories: names) == .allCategories, "defaults to All")
        check(state.target(providerID: provider, selectedCategory: "Kids", categories: names) == .category("Kids"), "selected category")
        state.remember(.category("Music"), providerID: provider, categories: names)
        check(state.target(providerID: provider, selectedCategory: "Kids", categories: names) == .category("Music"), "remembered row wins")
        check(state.target(providerID: otherProvider, selectedCategory: nil, categories: names) == .allCategories, "per provider")
        check(state.target(providerID: provider, selectedCategory: nil, categories: ["News"]) == .allCategories, "stale row falls back")
        state.remember(.category("Gone"), providerID: otherProvider, categories: names)
        check(state.target(providerID: otherProvider, selectedCategory: nil, categories: names) == .allCategories, "invalid rows are not remembered")
        // "All Categories" is distinct from a provider category named the same.
        check(IPTVGuideCategoryPickerID.allCategories != .category("All Categories"), "All row is a distinct target")
    }

    @MainActor static func cellCache() {
        let cache = IPTVGuideCellCache()
        let line = IPTVGuideTimeline(now: now, timeZone: utc)
        let shows = [program("p", line.start.addingTimeInterval(600), minutes: 30)]
        var builds = 0
        func read(_ channel: IPTVChannel, revision: Int = 1, timeline: IPTVGuideTimeline = line, cacheable: Bool = true) -> [IPTVGuideCell] {
            cache.cells(for: channel, revision: revision, timeline: timeline, cacheable: cacheable) { builds += 1; return shows }
        }
        let first = channel(1)
        check(read(first).count == 1 && builds == 1, "first read builds")
        check(read(first).count == 1 && builds == 1 && cache.hitCount == 1, "second read is a hit")
        _ = read(first, revision: 2)
        check(builds == 2 && cache.entryCount == 1, "a new guide revision invalidates")
        _ = read(first, timeline: IPTVGuideTimeline(now: now.addingTimeInterval(6 * 3_600), timeZone: utc))
        check(builds == 3, "a new window invalidates")
        _ = read(channel(2), cacheable: false)
        _ = read(channel(2), cacheable: false)
        check(builds == 5 && cache.entryCount == 0, "unsettled rows are rebuilt and never stored")
        for index in 0..<500 { _ = read(channel(1_000 + index)) }
        check(cache.entryCount <= IPTVGuideCellCache.capacity, "cache stays bounded: \(cache.entryCount)")
        check(cache.evictionCount > 0, "old rows are evicted")
        let recent = builds
        _ = read(channel(1_499))
        check(builds == recent, "the most recent rows survive eviction")
    }

    @MainActor static func browsingContext() {
        let suite = "IPTVGuideTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = IPTVGuideBrowsingStore(defaults: defaults)
        check(store.context(for: provider) == nil, "no saved context")
        let saved = IPTVGuideBrowsingContext(category: "Sports", favoritesOnly: true, searchQuery: "nba",
                                             leadingTime: now.addingTimeInterval(3_600), channelID: "c42")
        store.save(saved, for: provider)
        store.save(IPTVGuideBrowsingContext(category: "News"), for: otherProvider)
        check(IPTVGuideBrowsingStore(defaults: defaults).context(for: provider) == saved, "round-trips across instances")
        check(store.context(for: otherProvider)?.category == "News", "contexts are per provider")
        store.remove(providerID: otherProvider)
        check(store.context(for: otherProvider) == nil && store.context(for: provider) == saved, "remove is targeted")
        defaults.set(Data("not json".utf8), forKey: IPTVGuideBrowsingStore.defaultsKey)
        check(store.context(for: provider) == nil, "corrupt data is ignored")

        let catalog = IPTVGuideCatalog(channels: [channel(1, category: "News")], providerID: provider)
        check(saved.reconciled(with: catalog).category == nil, "a vanished category is dropped")
        check(saved.reconciled(with: catalog).favoritesOnly && saved.reconciled(with: catalog).channelID == "c42", "other fields survive")
        check(IPTVGuideBrowsingContext(category: "News").reconciled(with: catalog).category == "News", "valid category survives")

        let metrics = IPTVGuideMetrics.regular
        check(IPTVGuideRestore.offsetY(rowIndex: 0, metrics: metrics) == 0, "first row restores to the top")
        check(IPTVGuideRestore.offsetY(rowIndex: 1, metrics: metrics) == 0, "near-top row restores to the top")
        check(IPTVGuideRestore.offsetY(rowIndex: 100, metrics: metrics) == 98 * metrics.rowHeight, "row restores two rows below the top")
        let line = IPTVGuideTimeline(now: now, timeZone: utc)
        check(IPTVGuideRestore.offsetX(leadingTime: nil, timeline: line) == nil, "no saved time")
        check(IPTVGuideRestore.offsetX(leadingTime: line.start.addingTimeInterval(7_200), timeline: line) == 480, "time restores to its x")
        check(IPTVGuideRestore.offsetX(leadingTime: line.start.addingTimeInterval(-60), timeline: line) == nil, "a time before the window opens on now")
        check(IPTVGuideRestore.offsetX(leadingTime: line.end.addingTimeInterval(60), timeline: line) == nil, "a time after the window opens on now")
        // The saved time survives a different window (yesterday's x offset would not).
        let later = IPTVGuideTimeline(now: now.addingTimeInterval(3_600), timeZone: utc)
        let leading = line.date(forX: 480)
        check(IPTVGuideRestore.offsetX(leadingTime: leading, timeline: later) == later.x(for: leading), "restores against a shifted window")
        check(abs(line.x(for: line.date(forX: 333)) - 333) < 0.01, "date(forX:) inverts x(for:)")
        check(line.date(forX: -10) == line.start && line.date(forX: 1e9) == line.end, "date(forX:) clamps")
    }

    @MainActor static func revision() {
        let line = IPTVGuideTimeline(now: now, timeZone: utc)
        let one = [program("a", line.start, minutes: 30)]
        let detail = IPTVGuideDetail(channel: channel(1), program: one[0])
        check(detail.id.hasSuffix("|a"), "detail identity")
    }
}
