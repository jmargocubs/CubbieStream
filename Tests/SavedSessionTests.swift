import Foundation

private final class MemorySessionStore: SessionStorage {
    var saved: String?
    var deleteCount = 0
    init(_ saved: String?) { self.saved = saved }
    func save(_ value: String, account: String) throws { saved = value }
    func read(account: String) -> String? { saved }
    func delete(account: String) { saved = nil; deleteCount += 1 }
}

private final class SessionURLProtocol: URLProtocol {
    static let lock = NSLock()
    static var expired = false
    static var serverInfoRequests = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let isInfo = url.path == "/System/Info"
        Self.lock.lock()
        if isInfo { Self.serverInfoRequests += 1 }
        let status = Self.expired && isInfo ? 401 : 200
        Self.lock.unlock()
        let body: String
        if isInfo { body = "{\"ServerName\":\"Silo Test\",\"Version\":\"1\",\"Id\":\"server-1\"}" }
        else if url.path.hasSuffix("/Views") { body = "{\"Items\":[],\"TotalRecordCount\":0}" }
        else if url.path.hasSuffix("/Items") && url.query?.contains("IncludeItemTypes=Movie") == true {
            body = "{\"Items\":[{\"Id\":\"movie-1\",\"Name\":\"Test Movie\",\"Type\":\"Movie\"}],\"TotalRecordCount\":1}"
        } else { body = "{\"Items\":[],\"TotalRecordCount\":0}" }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
struct SavedSessionTests {
    @MainActor static func main() async {
        let sessionJSON = """
        {"serverURL":"https://jellyfin.example.test","token":"saved-token",
         "userID":"user-1","userName":"Test User"}
        """
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SessionURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let store = MemorySessionStore(sessionJSON)
        let service = LibraryService(keychain: store, session: session)
        precondition(service.isAuthenticated)
        async let first: Void = service.restoreSavedSessionIfNeeded()
        async let second: Void = service.restoreSavedSessionIfNeeded()
        _ = await (first, second)
        precondition(service.movies.map(\.title) == ["Test Movie"])
        precondition(SessionURLProtocol.serverInfoRequests == 1, "Restore must request libraries once")
        await service.restoreSavedSessionIfNeeded()
        precondition(SessionURLProtocol.serverInfoRequests == 1)

        SessionURLProtocol.expired = true
        let expiredStore = MemorySessionStore(sessionJSON)
        let expiredService = LibraryService(keychain: expiredStore, session: session)
        await expiredService.restoreSavedSessionIfNeeded()
        precondition(!expiredService.isAuthenticated)
        precondition(expiredStore.saved == nil && expiredStore.deleteCount == 1)
        precondition(expiredService.errorMessage?.contains("expired") == true)
        print("Saved session tests passed")
    }
}
