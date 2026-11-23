import Foundation

/// Fixture Silo: one movie whose list entry lacks ProviderIds, and two episodes' markers.
private final class DiscoveryProtocol: URLProtocol {
    static let lock = NSLock()
    static var requests: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        Self.lock.lock()
        Self.requests.append(url.path)
        if url.path == "/Users/u1/Items" { Self.catalogQueries.append(url.query ?? "") }
        Self.lock.unlock()
        var status = 200
        let body: String
        switch url.path {
        case "/System/Info":
            body = "{\"ServerName\":\"Fixture\",\"Version\":\"1\",\"Id\":\"s1\"}"
        case "/Users/u1/Items/m1":
            body = "{\"Id\":\"m1\",\"Name\":\"Movie\",\"Type\":\"Movie\",\"ProviderIds\":{\"Tmdb\":\"603\"}}"
        case "/MediaSegments/abcd1234":
            body = "{\"Items\":[{\"Id\":\"s\",\"ItemId\":\"ABCD-1234\",\"Type\":\"Intro\",\"StartTicks\":100000000,\"EndTicks\":500000000},{\"ItemId\":\"other\",\"Type\":\"Outro\",\"StartTicks\":0,\"EndTicks\":10000000}]}"
        case "/MediaSegments/missing":
            status = 404
            body = "{}"
        default:
            body = "{\"Items\":[],\"TotalRecordCount\":0}"
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func count(_ path: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return requests.filter { $0 == path }.count
    }

    static var catalogQueries: [String] = []

    /// Full provider-index catalog page reads (500-item ProviderIds pages), as opposed to the
    /// small title-search candidate lookup that shares the `/Users/u1/Items` path.
    static func catalogReads() -> Int {
        lock.lock(); defer { lock.unlock() }
        return catalogQueries.filter { $0.contains("Limit=500") && !$0.contains("SearchTerm=") }.count
    }
}

private final class DiscoveryStore: SessionStorage {
    var value: String? = "{\"serverURL\":\"https://fixture.invalid\",\"token\":\"t\",\"userID\":\"u1\",\"userName\":\"U\"}"
    func save(_ value: String, account: String) throws { self.value = value }
    func read(account: String) -> String? { value }
    func delete(account: String) { value = nil }
}

@main
struct PlaybackDiscoveryServiceTests {
    @MainActor static func main() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DiscoveryProtocol.self]
        let service = LibraryService(keychain: DiscoveryStore(), session: URLSession(configuration: configuration))
        await service.restoreSavedSessionIfNeeded()
        precondition(service.isAuthenticated)

        // A list item without ProviderIds still gets its exact TMDB ID from one item read, so
        // Similar titles and movie Next Up do not depend on indexing the whole library.
        let listed = MediaItem(id: "m1", title: "Movie", subtitle: "", kind: .movie, imageURL: nil, accent: "purple")
        let catalogReadsBefore = DiscoveryProtocol.count("/Users/u1/Items")
        let identity = await service.tmdbID(for: listed)
        precondition(identity == 603)
        precondition(DiscoveryProtocol.count("/Users/u1/Items") == catalogReadsBefore,
                     "The exact item read answers without a catalog scan")

        let trending = TrendingTitle(kind: .movie, tmdbID: 700, title: "Absent", year: 2024,
                                     overview: nil, posterPath: "/poster.jpg", backdropPath: nil)
        let concurrentReadsBefore = DiscoveryProtocol.catalogReads()
        async let firstAvailability = service.trendingAvailability(
            for: trending, origin: AvailabilityCheckOrigin.presentedTitle)
        async let secondAvailability = service.trendingAvailability(
            for: trending, origin: AvailabilityCheckOrigin.presentedTitle)
        let (firstAnswer, secondAnswer) = await (firstAvailability, secondAvailability)
        precondition(firstAnswer == .unavailable && secondAnswer == .unavailable)
        precondition(DiscoveryProtocol.catalogReads() - concurrentReadsBefore == 1,
                     "Concurrent availability requests share one provider-index catalog read")

        // Markers: GUID formatting differences match; another item's marker is dropped; the
        // populated answer is cached for the session.
        let first = await service.mediaSegments(itemID: "abcd1234")
        precondition(first.failure == nil)
        precondition(first.segments == [MediaSegment(kind: .intro, startSeconds: 10, endSeconds: 50)])
        _ = await service.mediaSegments(itemID: "abcd1234")
        precondition(DiscoveryProtocol.count("/MediaSegments/abcd1234") == 1, "Populated markers are cached")

        // A failed request is reported as a failure, not as "no markers", and is not cached.
        let failed = await service.mediaSegments(itemID: "missing")
        precondition(failed.failure != nil && failed.segments.isEmpty)
        _ = await service.mediaSegments(itemID: "missing")
        precondition(DiscoveryProtocol.count("/MediaSegments/missing") == 2, "Failures are never cached")

        // A session change isolates markers: the next request goes back to the server.
        service.logout()
        let afterLogout = await service.mediaSegments(itemID: "abcd1234")
        precondition(afterLogout.failure != nil && afterLogout.segments.isEmpty,
                     "No markers are served without the active session")
        print("Playback discovery service tests passed")
    }
}
