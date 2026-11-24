import Foundation

private final class Build21CollectionFixture: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requests: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "collections.fixture.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        let url = request.url!
        let query = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let body: String
        if url.path.hasSuffix("/user/libraries") {
            body = #"{"items":[{"id":"movies","name":"Movies","type":"movie"},{"id":"shows","name":"Shows","type":"show"},{"id":"mixed","name":"Mixed","type":"mixed"}]}"#
        } else if url.path == "/api/v2/collections" {
            body = #"{"items":[],"page":{"has_more":false}}"#
        } else if url.path.hasSuffix("/collections") {
            let library = url.pathComponents[4]
            body = "{\"library_id\":\"\(library)\",\"collections\":[{\"id\":\"\(library)\",\"title\":\"\(library)\"}],\"groups\":[]}"
        } else {
            let collection = query["collection_id"] ?? ""
            let type = query["type"] ?? ""
            precondition(query["library_id"] == collection, "Curated membership must retain its owning library")
            let included = collection == "mixed" || collection == "movies" && type == "movie" || collection == "shows" && type == "series"
            let items = included && type != "episode" ? "[{\"content_id\":\"\(collection)-\(type)\",\"title\":\"Member\",\"type\":\"\(type)\"}]" : "[]"
            body = "{\"items\":\(items),\"page\":{\"has_more\":false}}"
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct Build21CollectionsTests {
    @MainActor static func main() async throws {
        URLProtocol.registerClass(Build21CollectionFixture.self)
        defer { URLProtocol.unregisterClass(Build21CollectionFixture.self) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let native = SiloNativeSession(serverURL: "https://collections.fixture.invalid", accountID: "account", profileID: "profile",
            profileName: "Fixture", profileToken: nil, accessToken: "fixture", refreshToken: "fixture", expiresAt: Date().addingTimeInterval(3600))
        let runtime = UnifiedLibraryRuntime(connectionStore: nil, directory: directory, nativeSessionReader: { native })
        await runtime.registerNativeSilo(native)
        let provider = nativeSiloProviderID(native)
        let movies = try await runtime.movieCollections(providerID: provider, offset: 0, kind: .movie)
        let shows = try await runtime.movieCollections(providerID: provider, offset: 0, kind: .series)
        precondition(Set(movies.items.map(\.title)) == ["movies", "mixed"])
        precondition(Set(shows.items.map(\.title)) == ["shows", "mixed"])
        for (page, kind) in [(movies, MediaKind.movie), (shows, MediaKind.series)] {
            let mixed = page.items.first { $0.title == "mixed" }!
            let content = try await runtime.collectionContents(providerID: provider, collectionID: mixed.id, kind: kind)
            precondition(content.records.count == 1)
            precondition(content.records[0].kind == (kind == .movie ? .movie : .series))
            let reads = Build21CollectionFixture.requests.count
            _ = try await runtime.collectionContents(providerID: provider, collectionID: mixed.id, kind: kind)
            precondition(Build21CollectionFixture.requests.count == reads, "Membership must reuse scoped cache")
        }
        let movieOnly = movies.items.first { $0.title == "movies" }!
        let before = Build21CollectionFixture.requests.count
        async let first = runtime.collectionContents(providerID: provider, collectionID: movieOnly.id, kind: .movie)
        async let second = runtime.collectionContents(providerID: provider, collectionID: movieOnly.id, kind: .movie)
        let pair = try await (first, second)
        precondition(pair.0 == pair.1 && Build21CollectionFixture.requests.count == before + 1, "Concurrent membership reads must coalesce")
        let cancelled = Task {
            try Task.checkCancellation()
            return try await runtime.collectionContents(providerID: provider, collectionID: movieOnly.id, kind: .movie)
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; fatalError("Cancelled membership read accepted") }
        catch is CancellationError { }
        print("Build 21 production collection discovery/membership fixtures passed")
    }
}
