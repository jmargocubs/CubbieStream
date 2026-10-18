import Foundation

private final class ArtworkServiceProtocol: URLProtocol {
    static let lock = NSLock()
    static var counts: [String: Int] = [:]
    private let stateLock = NSLock()
    private var finished = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        Self.lock.lock(); Self.counts[url.path, default: 0] += 1; Self.lock.unlock()
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(80)) { [weak self] in
            self?.deliver(url)
        }
    }
    private func deliver(_ url: URL) {
        stateLock.lock(); let shouldDeliver = !finished; finished = true; stateLock.unlock()
        guard shouldDeliver else { return }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "image/jpeg"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data([0xFF, 0xD8, 0xFF]))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { stateLock.lock(); finished = true; stateLock.unlock() }
}

private final class ArtworkServiceStore: SessionStorage {
    func save(_ value: String, account: String) throws {}
    func read(account: String) -> String? {
        "{\"serverURL\":\"https://fixture.invalid\",\"token\":\"t\",\"userID\":\"u1\",\"userName\":\"U\"}"
    }
    func delete(account: String) {}
}

@main
struct ArtworkServiceTests {
    @MainActor static func main() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ArtworkServiceProtocol.self]
        let service = LibraryService(keychain: ArtworkServiceStore(),
                                     session: URLSession(configuration: configuration))
        let poster = URL(string: "https://fixture.invalid/poster")!
        let first = Task { await service.artworkData(at: poster) }
        let second = Task { await service.artworkData(at: poster) }
        try? await Task.sleep(for: .milliseconds(10))
        first.cancel()
        let data = await second.value
        precondition(data == Data([0xFF, 0xD8, 0xFF]), "One cancelled waiter cannot stop a shared download")
        _ = await first.value
        let cached = await service.artworkData(at: poster)
        precondition(cached == data)
        precondition(ArtworkServiceProtocol.counts["/poster"] == 1,
                     "Concurrent requests and subsequent reuse should make one HTTP request")

        let rapid = URL(string: "https://fixture.invalid/rapid")!
        let visibleCell = Task { await service.artworkData(at: rapid) }
        for _ in 0..<12 {
            let recycledCell = Task { await service.artworkData(at: rapid) }
            await Task.yield()
            recycledCell.cancel()
            _ = await recycledCell.value
        }
        let visibleData = await visibleCell.value
        precondition(visibleData != nil)
        precondition(ArtworkServiceProtocol.counts["/rapid"] == 1,
                     "Rapid cell recreation must share the still-visible download")

        let orphan = URL(string: "https://fixture.invalid/orphan")!
        let scrolledAway = Task { await service.artworkData(at: orphan) }
        try? await Task.sleep(for: .milliseconds(20))
        scrolledAway.cancel()
        _ = await scrolledAway.value
        try? await Task.sleep(for: .milliseconds(500))
        let scrolledBack = await service.artworkData(at: orphan)
        precondition(scrolledBack == Data([0xFF, 0xD8, 0xFF]),
                     "A scroll-away must keep a download that already started")
        precondition(ArtworkServiceProtocol.counts["/orphan"] == 1,
                     "Scrolling back uses the stored bytes instead of a second request")

        let pending = Task { await service.artworkData(at: URL(string: "https://fixture.invalid/late")!) }
        try? await Task.sleep(for: .milliseconds(10))
        service.logout()
        let stale = await pending.value
        precondition(stale == nil, "A late result cannot enter the next account's cache")
        print("Artwork service tests passed")
    }
}
