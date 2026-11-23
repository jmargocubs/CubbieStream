import Foundation

/// Fixture Silo sessions for the exact provider-ID capability gate. The library holds movie m1
/// (Tmdb 603) and movie m2 (Tmdb 999), so a server that ignores the filter returns two items for
/// any exact query, which the known-positive control therefore rejects.
private final class CapabilityFixtureProtocol: URLProtocol {
    enum Mode: String {
        /// Exact queries are honored: the control item comes back exactly, other IDs come back empty.
        case honorsFilter
        /// The filter is ignored: every exact query returns the whole movie page.
        case ignoresFilter
        /// Exact-filtered queries fail with a server error, so a control never answers.
        case filterUnreachable
        /// The filter is ignored and lists advertise more items than page 1 can read, so any
        /// complete-catalog read stays partial.
        case partialCatalog
        case searchHit, searchWrongID, searchWrongKind, searchDuplicate
        case searchEmpty, searchTruncated, searchUnreachable, searchTimeout
    }

    static let lock = NSLock()
    static var requests: [String] = []
    static var searchQueries: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let query = url.query ?? ""
        var status = 200
        var body = "{\"Items\":[],\"TotalRecordCount\":0}"
        Self.record(url.path)
        if url.path == "/System/Info" {
            body = "{\"ServerName\":\"Fixture\",\"Version\":\"1.0.0\",\"Id\":\"s1\"}"
        } else if url.path == "/Users/u1/Items/m1" {
            body = Self.movieJSON(id: "m1", tmdb: "603")
        } else if url.path == "/Users/u1/Items/m2" {
            body = Self.movieJSON(id: "m2", tmdb: "999")
        } else if url.path == "/Users/u1/Items/s1" {
            body = Self.seriesJSON(id: "s1", tmdb: "603")
        } else if url.path == "/Users/u1/Items/s2" {
            body = Self.seriesJSON(id: "s2", tmdb: "999")
        } else if url.path.hasPrefix("/Users/u1/Items/") {
            status = 404
        } else if url.path == "/Users/u1/Items" {
            (status, body) = Self.itemsResponse(query: query)
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json",
                                                      "Cache-Control": "no-store"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func itemsResponse(query: String) -> (status: Int, body: String) {
        if let exact = queryValue("AnyProviderIdEquals", in: query) {
            record("exact:\(exact)")
            let delay = withLock { controlDelayMilliseconds }
            if delay > 0 { Thread.sleep(forTimeInterval: Double(delay) / 1_000) }
            switch withLock({ mode }) {
            case .honorsFilter:
                if exact == "Tmdb.603" {
                    return (200, pageBody(items: "[{\"Id\":\"m1\",\"Name\":\"m1\",\"Type\":\"Movie\",\"ProviderIds\":{\"Tmdb\":\"603\"}}]", total: 1))
                } else {
                    return (200, pageBody(items: "[\n]", total: 0))
                }
            case .ignoresFilter, .partialCatalog:
                return (200, pageBody(items: rawMoviePageItems, total: 2))
            case .filterUnreachable:
                return (503, "{\"error\":\"unavailable\"}")
            default:
                return (200, pageBody(items: rawMoviePageItems, total: 2))
            }
        }
        if let searchTerm = queryValue("SearchTerm", in: query) {
            record("search:\(searchTerm)")
            lock.lock(); searchQueries.append(query); lock.unlock()
            let delay = withLock { searchDelayMilliseconds }
            if delay > 0 { Thread.sleep(forTimeInterval: Double(delay) / 1_000) }
            switch withLock({ mode }) {
            case .searchHit:
                let type = queryValue("IncludeItemTypes", in: query) ?? "Movie"
                let item = type == "Series" ? seriesJSON(id: "s1", tmdb: "603") : movieJSON(id: "m1", tmdb: "603")
                return (200, pageBody(items: "[\(item)]", total: 1))
            case .searchWrongID:
                return (200, pageBody(items: "[\(movieJSON(id: "m2", tmdb: "999"))]", total: 1))
            case .searchWrongKind:
                return (200, pageBody(items: "[\(seriesJSON(id: "s1", tmdb: "603"))]", total: 1))
            case .searchDuplicate:
                let a = movieJSON(id: "m1", tmdb: "603")
                let b = movieJSON(id: "m2", tmdb: "603")
                return (200, pageBody(items: "[\(a),\(b)]", total: 2))
            case .searchEmpty:
                return (200, pageBody(items: "[]", total: 0))
            case .searchTruncated:
                return (200, pageBody(items: "[\(movieJSON(id: "m1", tmdb: "603"))]", total: 2))
            case .searchUnreachable:
                return (503, "{\"error\":\"unavailable\"}")
            case .searchTimeout:
                return (200, pageBody(items: "[\(movieJSON(id: "m1", tmdb: "603"))]", total: 1))
            default:
                return (200, pageBody(items: "[]", total: 0))
            }
        }
        if query.contains("Fields=ProviderIds") {
            let start = Int(queryValue("StartIndex", in: query) ?? "0") ?? 0
            record("catalog:\(start)")
            if withLock({ mode }) == .partialCatalog, start > 0 {
                return (503, "{\"error\":\"unavailable\"}")
            }
            let total = withLock({ mode }) == .partialCatalog ? 1201 : 2
            let items = queryValue("IncludeItemTypes", in: query) == "Series" ? rawSeriesPageItems : rawMoviePageItems
            return (200, pageBody(items: items, total: total))
        }
        if queryValue("IncludeItemTypes", in: query) == "Series" {
            return (200, pageBody(items: rawSeriesListItems, total: 2))
        }
        if query.contains("IncludeItemTypes=Movie") || query.contains("IncludeItemTypes=Series")
            || query.contains("IncludeItemTypes=Movie,Series") {
            return (200, pageBody(items: rawMovieListItems, total: 2))
        }
        return (200, pageBody(items: "[\n]", total: 0))
    }

    private static let rawMoviePageItems =
        "[{\"Id\":\"m1\",\"Name\":\"m1\",\"Type\":\"Movie\",\"ProviderIds\":{\"Tmdb\":\"603\"}}," +
        "{\"Id\":\"m2\",\"Name\":\"m2\",\"Type\":\"Movie\",\"ProviderIds\":{\"Tmdb\":\"999\"}}]"
    private static let rawMovieListItems =
        "[{\"Id\":\"m1\",\"Name\":\"m1\",\"Type\":\"Movie\",\"ProviderIds\":{\"Tmdb\":\"603\"}}," +
        "{\"Id\":\"m2\",\"Name\":\"m2\",\"Type\":\"Movie\",\"ProviderIds\":{\"Tmdb\":\"999\"}}]"
    private static let rawSeriesPageItems =
        "[{\"Id\":\"s1\",\"Name\":\"s1\",\"Type\":\"Series\",\"ProviderIds\":{\"Tmdb\":\"603\"}}," +
        "{\"Id\":\"s2\",\"Name\":\"s2\",\"Type\":\"Series\",\"ProviderIds\":{\"Tmdb\":\"999\"}}]"
    private static let rawSeriesListItems = rawSeriesPageItems

    private static func movieJSON(id: String, tmdb: String) -> String {
        "{\"Id\":\"\(id)\",\"Name\":\"\(id)\",\"Type\":\"Movie\",\"ProviderIds\":{\"Tmdb\":\"\(tmdb)\"}}"
    }

    private static func seriesJSON(id: String, tmdb: String) -> String {
        "{\"Id\":\"\(id)\",\"Name\":\"\(id)\",\"Type\":\"Series\",\"ProviderIds\":{\"Tmdb\":\"\(tmdb)\"}}"
    }

    private static func pageBody(items: String, total: Int) -> String {
        "{\"Items\":\(items),\"TotalRecordCount\":\(total)}"
    }

    private static func queryValue(_ name: String, in query: String) -> String? {
        query.split(separator: "&")
            .first { $0.hasPrefix("\(name)=") }
            .map { String($0.dropFirst(name.count + 1)) }
    }

    private static func record(_ label: String) {
        lock.lock(); requests.append(label); lock.unlock()
    }

    private static func withLock<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    static var mode: Mode = .honorsFilter
    /// Milliseconds a control query blocks before answering; large enough that a concurrent
    /// lookup joins the same in-flight probe.
    static var controlDelayMilliseconds = 0
    static var searchDelayMilliseconds = 0

    static func countExact(_ value: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return requests.filter { $0 == "exact:\(value)" }.count
    }

    static func countSearches() -> Int {
        lock.lock(); defer { lock.unlock() }
        return requests.filter { $0.hasPrefix("search:") }.count
    }

    static func searchesSnapshot() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return searchQueries
    }

    static func setSearchDelay(_ milliseconds: Int) {
        lock.lock(); searchDelayMilliseconds = milliseconds; lock.unlock()
    }

    static func setMode(_ newMode: Mode, controlDelay: Int = 0) {
        lock.lock()
        mode = newMode
        controlDelayMilliseconds = controlDelay
        searchDelayMilliseconds = newMode == .searchTimeout ? 2_800 : 0
        requests.removeAll()
        searchQueries.removeAll()
        lock.unlock()
    }
}

private final class CapabilitySessionStore: SessionStorage {
    var value: String? = "{\"serverURL\":\"https://fixture.invalid\",\"token\":\"t1\",\"userID\":\"u1\",\"userName\":\"U\"}"
    func save(_ value: String, account: String) throws { self.value = value }
    func read(account: String) -> String? { value }
    func delete(account: String) { value = nil }
}

@main
struct ExactProviderFilterTests {
    @MainActor static func makeService() -> LibraryService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CapabilityFixtureProtocol.self]
        configuration.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 0, diskPath: nil)
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return LibraryService(keychain: CapabilitySessionStore(), session: URLSession(configuration: configuration))
    }

    @MainActor static func title(_ tmdbID: Int, _ name: String, kind: TrendingKind = .movie) -> TrendingTitle {
        TrendingTitle(kind: kind, tmdbID: tmdbID, title: name, year: 2024,
                      overview: nil, posterPath: "/poster.jpg", backdropPath: nil)
    }

    @MainActor static func main() async {
        await honoredFilterTests()
        await unsupportedCachingTests()
        await concurrentProbeTests()
        await transientFailureTests()
        await incompleteCatalogTests()
        await refreshResetTests()
        await searchMovieHitTests()
        await searchSeriesHitTests()
        await searchMismatchAndAmbiguityTests()
        await searchFallbackTests()
        await searchDeduplicationTests()
        await searchTimeoutTests()
        await searchSessionInvalidationTests()
        print("ExactProviderFilterTests passed")
    }

    /// A server that honors the filter behaves as before: the control runs once, then empty exact
    /// answers settle absence without the catalog fallback, and a cached supported verdict skips
    /// every later control.
    @MainActor static func honoredFilterTests() async {
        CapabilityFixtureProtocol.setMode(.honorsFilter)
        AvailabilityDiagnostics.clear()
        let service = makeService()
        await service.restoreSavedSessionIfNeeded()
        precondition(service.isAuthenticated)
        CapabilityFixtureProtocol.setMode(.honorsFilter)
        let absentOne = await service.trendingAvailability(for: title(700, "Honored Absent"), origin: AvailabilityCheckOrigin.presentedTitle)
        precondition(absentOne == .unavailable, "An empty exact answer settles absence without the catalog")
        let absentTwo = await service.trendingAvailability(for: title(805, "Honored Absent Two"), origin: AvailabilityCheckOrigin.presentedTitle)
        precondition(absentTwo == .unavailable)
        precondition(CapabilityFixtureProtocol.countExact("Tmdb.603") == 1,
                     "The control query runs exactly once for a supported server")
        precondition(CapabilityFixtureProtocol.countExact("Tmdb.700") == 1)
        precondition(CapabilityFixtureProtocol.countExact("Tmdb.805") == 1)
        let checks = AvailabilityDiagnostics.snapshot(origin: .detail)
        precondition(checks.count == 2)
        precondition(checks[0].path == .exact && checks[0].capability == .controlVerified,
                     "The first exact answer is decided by a live control")
        precondition(checks[1].capability == .supportedCached,
                     "A supported verdict is settled from cache on later lookups")
        AvailabilityDiagnostics.clear()
    }

    /// A server that ignores the filter is probed once: no later lookup repeats the control, no
    /// later lookup runs the exact query, and absence and presence still come from the catalog
    /// fallback with strict ID matching.
    @MainActor static func unsupportedCachingTests() async {
        CapabilityFixtureProtocol.setMode(.ignoresFilter)
        AvailabilityDiagnostics.clear()
        let service = makeService()
        await service.restoreSavedSessionIfNeeded()
        CapabilityFixtureProtocol.setMode(.ignoresFilter)
        let known = await service.trendingAvailability(for: title(603, "Ignored Known"), origin: AvailabilityCheckOrigin.presentedTitle)
        guard case .available(let confirmed) = known, confirmed.item.id == "m1",
              confirmed.item.tmdbID == 603, confirmed.item.kind == .movie else {
            preconditionFailure("An ignored filter still finds m1 through the catalog fallback: got \(known)")
        }
        let absentOne = await service.trendingAvailability(for: title(700, "Ignored Absent"), origin: AvailabilityCheckOrigin.presentedTitle)
        precondition(absentOne == .unavailable, "Absence comes from the complete catalog fallback: got \(absentOne)")
        let absentTwo = await service.trendingAvailability(for: title(801, "Ignored Absent Two"), origin: AvailabilityCheckOrigin.prewarm)
        precondition(absentTwo == .unavailable)
        precondition(CapabilityFixtureProtocol.countExact("Tmdb.603") == 1,
                     "An unverified filter probes the control exactly once")
        precondition(CapabilityFixtureProtocol.countExact("Tmdb.700") == 0
                     && CapabilityFixtureProtocol.countExact("Tmdb.801") == 0,
                     "Cached unsupported skips every exact query")
        let background = AvailabilityDiagnostics.snapshot(origin: .background)
        precondition(background.contains { $0.capability == .unsupportedCached },
                     "A cached-unsupported lookup is recorded as such")
        let detail = AvailabilityDiagnostics.snapshot(origin: .detail)
        precondition(detail.contains { $0.capability == .controlRejected },
                     "The live rejected control is recorded as rejected, not as unreachable")
        precondition(detail.contains { $0.capability == .unsupportedCached },
                     "A scope keeps reusing its cached unsupported verdict")
        AvailabilityDiagnostics.clear()
    }

    /// Concurrent lookups for different titles share one in-flight capability probe.
    @MainActor static func concurrentProbeTests() async {
        CapabilityFixtureProtocol.setMode(.ignoresFilter, controlDelay: 250)
        AvailabilityDiagnostics.clear()
        let service = makeService()
        await service.restoreSavedSessionIfNeeded()
        CapabilityFixtureProtocol.setMode(.ignoresFilter, controlDelay: 250)
        async let lookupOne = service.trendingAvailability(for: title(700, "Shared Absent"), origin: AvailabilityCheckOrigin.presentedTitle)
        async let lookupTwo = service.trendingAvailability(for: title(801, "Shared Absent Two"), origin: AvailabilityCheckOrigin.presentedTitle)
        let (first, second) = await (lookupOne, lookupTwo)
        precondition(first == .unavailable && second == .unavailable)
        precondition(CapabilityFixtureProtocol.countExact("Tmdb.603") == 1,
                     "Concurrent lookups join one capability probe instead of repeating the control")
        AvailabilityDiagnostics.clear()
    }

    /// A control that never answers stays unknown: no verdict is cached as unsupported, so each
    /// later lookup retries it, and a complete catalog still answers absence without lying.
    @MainActor static func transientFailureTests() async {
        CapabilityFixtureProtocol.setMode(.filterUnreachable)
        AvailabilityDiagnostics.clear()
        let service = makeService()
        await service.restoreSavedSessionIfNeeded()
        CapabilityFixtureProtocol.setMode(.filterUnreachable)
        let first = await service.trendingAvailability(for: title(700, "Unreachable Absent"), origin: AvailabilityCheckOrigin.presentedTitle)
        precondition(first == .unavailable, "A complete catalog fallback still answers after an unresolved probe: got \(first)")
        let second = await service.trendingAvailability(for: title(801, "Unreachable Absent Two"), origin: AvailabilityCheckOrigin.presentedTitle)
        precondition(second == .unavailable)
        precondition(CapabilityFixtureProtocol.countExact("Tmdb.603") == 2,
                     "An unanswered control is retried, never cached as unsupported")
        let checks = AvailabilityDiagnostics.snapshot(origin: .detail)
        precondition(checks.contains { $0.capability == .controlUnreachable },
                     "An attempted but unanswered control is recorded as unresolved, not unsupported")
        precondition(checks.allSatisfy { $0.capability != .unsupportedCached && $0.capability != .controlRejected },
                     "A transient failure is never reported as a settled unsupported verdict")
        AvailabilityDiagnostics.clear()
    }

    /// A partly readable catalog can never produce "not in library": the answer stays failed.
    @MainActor static func incompleteCatalogTests() async {
        CapabilityFixtureProtocol.setMode(.partialCatalog)
        AvailabilityDiagnostics.clear()
        let service = makeService()
        await service.restoreSavedSessionIfNeeded()
        CapabilityFixtureProtocol.setMode(.partialCatalog)
        let result = await service.trendingAvailability(for: title(700, "Incomplete Absent"), origin: AvailabilityCheckOrigin.presentedTitle)
        precondition(result == .failed, "An incomplete catalog answer stays failed: got \(result)")
        AvailabilityDiagnostics.clear()
    }

    /// A library refresh revalidates the capability, so a filter that appears or disappears is
    /// noticed within the refresh instead of being remembered across it.
    @MainActor static func refreshResetTests() async {
        CapabilityFixtureProtocol.setMode(.ignoresFilter)
        AvailabilityDiagnostics.clear()
        let service = makeService()
        await service.restoreSavedSessionIfNeeded()
        CapabilityFixtureProtocol.setMode(.ignoresFilter)
        _ = await service.trendingAvailability(for: title(700, "Refreshed Absent"), origin: AvailabilityCheckOrigin.presentedTitle)
        precondition(CapabilityFixtureProtocol.countExact("Tmdb.603") == 1)
        await service.refreshLibraries()
        CapabilityFixtureProtocol.setMode(.honorsFilter)
        let refreshed = await service.trendingAvailability(for: title(603, "Refreshed Present"), origin: AvailabilityCheckOrigin.presentedTitle)
        guard case .available(let confirmed) = refreshed, confirmed.item.id == "m1" else {
            preconditionFailure("After refresh, the changed filter behavior is recognized: got \(refreshed)")
        }
        let checks = AvailabilityDiagnostics.snapshot(origin: .detail)
        precondition(checks.contains { $0.title == "Refreshed Present" && $0.capability == .controlVerified },
                     "The post-refresh lookup performs a fresh, successful capability evaluation")
        precondition(!checks.contains { $0.title == "Refreshed Present" && $0.capability == .unsupportedCached },
                     "The pre-refresh unsupported verdict is not reused")
        AvailabilityDiagnostics.clear()
    }

    @MainActor static func searchMovieHitTests() async {
        CapabilityFixtureProtocol.setMode(.searchHit)
        AvailabilityDiagnostics.clear()
        let service = makeService()
        await service.restoreSavedSessionIfNeeded()
        CapabilityFixtureProtocol.setMode(.searchHit)
        let result = await service.trendingAvailability(for: title(603, "Search Movie"), origin: AvailabilityCheckOrigin.presentedTitle)
        guard case .available(let found) = result, found.item.id == "m1",
              found.item.tmdbID == 603, found.item.kind == .movie else {
            preconditionFailure("Unique exact-ID movie candidate should be freshly confirmed: \(result)")
        }
        precondition(CapabilityFixtureProtocol.countSearches() == 1)
        precondition(!CapabilityFixtureProtocol.requests.contains { $0.hasPrefix("catalog:") },
                     "A confirmed search match bypasses the full catalog")
        let query = CapabilityFixtureProtocol.searchesSnapshot().first ?? ""
        precondition(query.contains("SearchTerm=Search%20Movie") || query.contains("SearchTerm=Search+Movie"))
        precondition(query.contains("Fields=ProviderIds") && query.contains("EnableImages=false")
                     && query.contains("EnableUserData=false") && query.contains("Limit=10"),
                     "Candidate search requests only small provider-ID payloads")
        precondition(AvailabilityDiagnostics.snapshot(origin: .detail).last?.path == .search)
        AvailabilityDiagnostics.clear()
    }

    @MainActor static func searchSeriesHitTests() async {
        CapabilityFixtureProtocol.setMode(.searchHit)
        AvailabilityDiagnostics.clear()
        let service = makeService()
        await service.restoreSavedSessionIfNeeded()
        CapabilityFixtureProtocol.setMode(.searchHit)
        let result = await service.trendingAvailability(for: title(603, "Search Series", kind: .tv), origin: AvailabilityCheckOrigin.presentedTitle)
        guard case .available(let found) = result, found.item.id == "s1",
              found.item.tmdbID == 603, found.item.kind == .series else {
            preconditionFailure("Unique exact-ID series candidate should be freshly confirmed: \(result)")
        }
        precondition(CapabilityFixtureProtocol.searchesSnapshot().first?.contains("IncludeItemTypes=Series") == true)
        precondition(AvailabilityDiagnostics.snapshot(origin: .detail).last?.path == .search)
        AvailabilityDiagnostics.clear()
    }

    @MainActor static func searchMismatchAndAmbiguityTests() async {
        CapabilityFixtureProtocol.setMode(.searchWrongID)
        AvailabilityDiagnostics.clear()
        let wrongIDService = makeService()
        await wrongIDService.restoreSavedSessionIfNeeded()
        CapabilityFixtureProtocol.setMode(.searchWrongID)
        let wrongID = await wrongIDService.trendingAvailability(for: title(1200, "Same Title"), origin: AvailabilityCheckOrigin.presentedTitle)
        precondition(wrongID == .unavailable,
                     "A same-title candidate with a different TMDB ID cannot establish availability")
        precondition(AvailabilityDiagnostics.snapshot(origin: .detail).last?.path == .catalog)

        CapabilityFixtureProtocol.setMode(.searchWrongKind)
        let wrongKindService = makeService()
        await wrongKindService.restoreSavedSessionIfNeeded()
        CapabilityFixtureProtocol.setMode(.searchWrongKind)
        let wrongKind = await wrongKindService.trendingAvailability(for: title(603, "Wrong Kind"), origin: AvailabilityCheckOrigin.presentedTitle)
        guard case .available(let rightKind) = wrongKind, rightKind.item.kind == .movie,
              rightKind.item.id == "m1" else { preconditionFailure("Catalog fallback should confirm the movie") }
        precondition(AvailabilityDiagnostics.snapshot(origin: .detail).last?.path == .catalog,
                     "A series candidate cannot be accepted for a movie")

        CapabilityFixtureProtocol.setMode(.searchDuplicate)
        let duplicateService = makeService()
        await duplicateService.restoreSavedSessionIfNeeded()
        CapabilityFixtureProtocol.setMode(.searchDuplicate)
        let duplicate = await duplicateService.trendingAvailability(for: title(603, "Duplicate"), origin: AvailabilityCheckOrigin.presentedTitle)
        guard case .available(let catalogConfirmed) = duplicate, catalogConfirmed.item.id == "m1" else {
            preconditionFailure("Duplicate search candidates must be rejected, then the catalog can confirm its unique ID: \(duplicate)")
        }
        precondition(AvailabilityDiagnostics.snapshot(origin: .detail).last?.path == .catalog)
        AvailabilityDiagnostics.clear()
    }

    @MainActor static func searchFallbackTests() async {
        for mode in [CapabilityFixtureProtocol.Mode.searchEmpty, .searchTruncated, .searchUnreachable] {
            CapabilityFixtureProtocol.setMode(mode)
            let service = makeService()
            await service.restoreSavedSessionIfNeeded()
            CapabilityFixtureProtocol.setMode(mode)
            let result = await service.trendingAvailability(for: title(603, "Fallback \(mode.rawValue)"), origin: AvailabilityCheckOrigin.presentedTitle)
            guard case .available(let found) = result, found.item.id == "m1" else {
                preconditionFailure("\(mode) must fall back to the catalog, not produce a false absence: \(result)")
            }
            precondition(AvailabilityDiagnostics.snapshot(origin: .detail).last?.path == .catalog)
            AvailabilityDiagnostics.clear()
        }
    }

    @MainActor static func searchDeduplicationTests() async {
        CapabilityFixtureProtocol.setMode(.searchHit)
        let service = makeService()
        await service.restoreSavedSessionIfNeeded()
        CapabilityFixtureProtocol.setMode(.searchHit)
        CapabilityFixtureProtocol.setSearchDelay(300)
        async let first = service.trendingAvailability(for: title(603, "Same In Flight"), origin: AvailabilityCheckOrigin.presentedTitle)
        async let second = service.trendingAvailability(for: title(603, "Same In Flight"), origin: AvailabilityCheckOrigin.presentedTitle)
        let (a, b) = await (first, second)
        guard case .available = a, case .available = b else { preconditionFailure("Shared search should confirm both callers") }
        precondition(CapabilityFixtureProtocol.countSearches() == 1,
                     "Identical in-flight searches are deduplicated")
        AvailabilityDiagnostics.clear()
    }

    @MainActor static func searchTimeoutTests() async {
        CapabilityFixtureProtocol.setMode(.searchTimeout)
        AvailabilityDiagnostics.clear()
        let service = makeService()
        await service.restoreSavedSessionIfNeeded()
        CapabilityFixtureProtocol.setMode(.searchTimeout)
        let result = await service.trendingAvailability(for: title(603, "Slow Search"), origin: AvailabilityCheckOrigin.presentedTitle)
        guard case .available(let found) = result, found.item.id == "m1" else {
            preconditionFailure("Timed-out search must safely fall back to catalog: \(result)")
        }
        precondition(AvailabilityDiagnostics.snapshot(origin: .detail).last?.path == .catalog)
        AvailabilityDiagnostics.clear()
    }

    @MainActor static func searchSessionInvalidationTests() async {
        CapabilityFixtureProtocol.setMode(.searchHit)
        AvailabilityDiagnostics.clear()
        let service = makeService()
        await service.restoreSavedSessionIfNeeded()
        CapabilityFixtureProtocol.setMode(.searchHit)
        CapabilityFixtureProtocol.setSearchDelay(350)
        async let lookup = service.trendingAvailability(for: title(603, "Old Session"), origin: AvailabilityCheckOrigin.presentedTitle)
        try? await Task.sleep(for: .milliseconds(100))
        service.serverURL = URL(string: "https://other-fixture.invalid")!
        let result = await lookup
        precondition(result == .pending, "A result from the old server scope is not returned")
        precondition(service.knownTrendingAvailability(for: title(603, "Old Session")) == nil,
                     "An old request must not populate the current availability cache")
        AvailabilityDiagnostics.clear()
    }
}
