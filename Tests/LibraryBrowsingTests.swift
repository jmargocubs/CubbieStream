import Foundation

private final class StubURLProtocol: URLProtocol {
    static var urls: [URL] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.urls.append(request.url!)
        let body = """
        {"Items":[{"Id":"movie-1","Name":"Example Movie","Type":"Movie",
        "DateCreated":"2026-10-01T00:00:00Z","CommunityRating":8.4,
        "Genres":["Drama"],"UserData":{"Played":false,"IsFavorite":true,
        "PlaybackPositionTicks":120000000}}],"TotalRecordCount":51,"StartIndex":0}
        """
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
struct LibraryBrowsingTests {
    static func main() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let client = JellyfinAPIClient(serverURL: URL(string: "https://jellyfin.example.test")!,
                                      accessToken: "test-token", session: URLSession(configuration: configuration))
        let page = try await client.itemPage(userID: "user-1", types: "Movie", startIndex: 50,
                                             sortBy: LibrarySort.rating.serverKey,
                                             sortOrder: LibrarySort.rating.serverOrder,
                                             genre: "Science Fiction", isPlayed: false)
        precondition(page.totalCount == 51 && page.items.count == 1)
        precondition(page.items[0].communityRating == 8.4)
        precondition(page.items[0].userData?.isFavorite == true)
        precondition(page.items[0].userData?.playbackPositionTicks == 120_000_000)
        let query = URLComponents(url: StubURLProtocol.urls.last!, resolvingAgainstBaseURL: false)!.queryItems!
        func value(_ key: String) -> String? { query.first(where: { $0.name == key })?.value }
        precondition(value("StartIndex") == "50")
        precondition(value("SortBy") == "CommunityRating")
        precondition(value("SortOrder") == "Descending")
        precondition(value("Genres") == "Science Fiction")
        precondition(value("IsPlayed") == "false")
        precondition(value("EnableUserData") == "true")

        _ = try await client.itemPage(userID: "user-1", types: "Movie,Series", searchTerm: "House of the Dragon")
        let searchQuery = URLComponents(url: StubURLProtocol.urls.last!, resolvingAgainstBaseURL: false)!.queryItems!
        precondition(searchQuery.first(where: { $0.name == "SearchTerm" })?.value == "House of the Dragon")
        _ = try await client.nextUpItems(userID: "user-1", seriesID: "series-1", limit: 1)
        let nextQuery = URLComponents(url: StubURLProtocol.urls.last!, resolvingAgainstBaseURL: false)!.queryItems!
        precondition(nextQuery.first(where: { $0.name == "SeriesId" })?.value == "series-1")
        print("Library browsing tests passed")
    }
}
