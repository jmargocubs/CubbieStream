import Foundation

private final class StartupProtocol: URLProtocol {
    static let lock = NSLock()
    static var active = 0
    static var maximumActive = 0
    static var requests: [String: Int] = [:]
    private let stateLock = NSLock()
    private var finished = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        Self.lock.lock()
        Self.active += 1
        Self.maximumActive = max(Self.maximumActive, Self.active)
        Self.requests[url.absoluteString, default: 0] += 1
        Self.lock.unlock()
        let delay: Int = url.query?.contains("SortBy=DateCreated") == true &&
            url.query?.contains("IncludeItemTypes=Movie") == true ? 20 : 150
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in
            self?.deliver(url)
        }
    }

    private func deliver(_ url: URL) {
        stateLock.lock()
        let shouldDeliver = !finished
        finished = true
        stateLock.unlock()
        guard shouldDeliver else { return }
        Self.lock.lock(); Self.active -= 1; Self.lock.unlock()
        let body: String
        if url.path == "/System/Info" {
            body = "{\"ServerName\":\"Fixture\",\"Version\":\"1\",\"Id\":\"s1\"}"
        } else if url.path == "/Users/u1/Items",
                  url.query?.contains("IncludeItemTypes=Movie") == true {
            body = "{\"Items\":[{\"Id\":\"m1\",\"Name\":\"Featured\",\"Type\":\"Movie\"}],\"TotalRecordCount\":1}"
        } else {
            body = "{\"Items\":[],\"TotalRecordCount\":0}"
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        stateLock.lock()
        let wasActive = !finished
        finished = true
        stateLock.unlock()
        if wasActive { Self.lock.lock(); Self.active -= 1; Self.lock.unlock() }
    }
}

private final class StartupStore: SessionStorage {
    var value: String? = "{\"serverURL\":\"https://fixture.invalid\",\"token\":\"t\",\"userID\":\"u1\",\"userName\":\"U\"}"
    func save(_ value: String, account: String) throws { self.value = value }
    func read(account: String) -> String? { value }
    func delete(account: String) { value = nil }
}

@main
struct StartupLoadingTests {
    @MainActor static func main() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StartupProtocol.self]
        let session = URLSession(configuration: configuration)
        let service = LibraryService(keychain: StartupStore(), session: session)
        await service.loadLibraryPage(kind: .movie, sort: .title, genre: nil, watchFilter: .all, reset: true)
        precondition(StartupProtocol.requests.isEmpty,
                     "A grid appearing before session restore must not duplicate its movie request")
        let restore = Task { await service.restoreSavedSessionIfNeeded() }
        for _ in 0..<1_000 where service.featuredItems.isEmpty {
            try? await Task.sleep(for: .milliseconds(2))
        }
        precondition(service.featuredItems.map(\.title) == ["Featured"],
                     "A discovery page should publish before slow metadata finishes")
        precondition(service.isLoading && service.movies.isEmpty,
                     "First Home content must be available while other requests are in flight")
        await service.loadLibraryPage(kind: .movie, sort: .title, genre: nil, watchFilter: .all, reset: true)
        await restore.value
        precondition(service.movies.map(\.title) == ["Featured"])
        let defaultMovieRequests = StartupProtocol.requests.filter { key, _ in
            key.contains("IncludeItemTypes=Movie&") && key.contains("SortBy=SortName")
        }.values.reduce(0, +)
        precondition(defaultMovieRequests == 1, "Grid appearance must not duplicate startup's default movie page")
        precondition(StartupProtocol.maximumActive <= 4, "Startup network concurrency must stay bounded")

        let second = LibraryService(keychain: StartupStore(), session: session)
        let secondScope = second.artworkScope
        let pending = Task { await second.restoreSavedSessionIfNeeded() }
        for _ in 0..<1_000 where !second.isLoading { await Task.yield() }
        precondition(second.isLoading)
        second.logout()
        await pending.value
        precondition(second.artworkScope != secondScope)
        precondition(!second.isAuthenticated && !second.isLoading)
        precondition(second.featuredItems.isEmpty && second.movies.isEmpty && second.shows.isEmpty,
                     "Late responses must not restore data after logout")
        print("Startup loading tests passed")
    }
}
