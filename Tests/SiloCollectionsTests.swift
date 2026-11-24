import Foundation

private final class CollectionFixture: URLProtocol {
    static let lock = NSLock()
    static var requests: [URLRequest] = []
    static var failSecondPage = false
    static var repeatFirstPage = false
    static var manyCollections = false
    static var omitTotal = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        let parameters = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") },
                                    uniquingKeysWith: { first, _ in first })
        let requestedOffset = Int(parameters["StartIndex"] ?? "0") ?? 0
        Self.lock.lock()
        Self.requests.append(request)
        let failed = Self.failSecondPage && requestedOffset == 100
        let offset = Self.repeatFirstPage ? 0 : requestedOffset
        let manyCollections = Self.manyCollections
        let omitTotal = Self.omitTotal
        Self.lock.unlock()
        let body: String
        if parameters["IncludeItemTypes"] == "BoxSet" {
            if manyCollections {
                let entries = (requestedOffset..<min(requestedOffset + 100, 205)).map {
                    "{\"Id\":\"c\($0)\",\"Name\":\"Collection \($0)\",\"Type\":\"BoxSet\"}"
                }
                body = "{\"Items\":[\(entries.joined(separator: ","))]\(omitTotal ? "" : ",\"TotalRecordCount\":205") }"
            } else { body = """
                {"Items":[{"Id":"manual","Name":"Handpicked","Type":"BoxSet"},
                            {"Id":"franchise","Name":"Franchise","Type":"BoxSet"}],"TotalRecordCount":2}
                """
            }
        } else {
            let rows = (offset..<min(offset + 100, 205)).map { i in
                "{\"Id\":\"\(i)\",\"Name\":\"Item \(i)\",\"Type\":\"\(i.isMultiple(of: 2) ? "Movie" : "Series")\"}"
            }
            body = "{\"Items\":[\(rows.joined(separator: ","))]\(omitTotal ? "" : ",\"TotalRecordCount\":205") }"
        }
        let response = HTTPURLResponse(url: url, statusCode: failed ? 503 : 200,
                                       httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct SiloCollectionsTests {
    static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CollectionFixture.self]
        let adapter = SiloMediaServerAdapter(session: URLSession(configuration: config))
        let session = MediaServerSession(serverURL: URL(string: "https://fixture.invalid")!, userID: "profile",
                                         userName: "Fixture", credential: "fixture-token")
        let collections = try await adapter.collections(session: session, startIndex: 0)
        precondition(collections.map(\.id) == ["manual", "franchise"])
        CollectionFixture.manyCollections = true
        let second = try await adapter.collectionPage(session: session, startIndex: 100)
        let last = try await adapter.collectionPage(session: session, startIndex: 200)
        precondition(second.items.count == 100 && last.items.count == 5 && last.totalCount == 205)
        CollectionFixture.omitTotal = true
        let uncounted = try await adapter.collectionPage(session: session, startIndex: 0)
        precondition(uncounted.totalCount == nil && uncounted.items.count == 100)
        CollectionFixture.omitTotal = false
        CollectionFixture.manyCollections = false
        let rows = try await adapter.collectionItems(session: session, collectionID: "manual")
        precondition(rows.count == 205)
        precondition(rows.filter { $0.kind == .movie }.count == 103)
        precondition(rows.filter { $0.kind == .series }.count == 102)
        CollectionFixture.omitTotal = true
        let noTotal = try await adapter.collectionItems(session: session, collectionID: "manual")
        precondition(noTotal.count == 205, "missing TotalRecordCount still advances until the short final page")
        CollectionFixture.omitTotal = false
        let movies = try await adapter.movieCollectionItemIDs(session: session, collectionID: "franchise")
        let shows = try await adapter.seriesCollectionItemIDs(session: session, collectionID: "franchise")
        precondition(movies.count == 103 && shows.count == 102)
        CollectionFixture.lock.lock()
        let requests = CollectionFixture.requests
        CollectionFixture.lock.unlock()
        let pages = requests.filter { $0.url?.absoluteString.contains("ParentId=manual") == true }
        precondition(pages.count == 6)
        precondition(pages.allSatisfy { $0.value(forHTTPHeaderField: "X-Emby-Authorization")?.contains("fixture-token") == true })

        CollectionFixture.failSecondPage = true
        do {
            _ = try await adapter.collectionItems(session: session, collectionID: "manual")
            preconditionFailure("failure after page one is not a successfully empty collection")
        } catch { }
        CollectionFixture.failSecondPage = false
        CollectionFixture.repeatFirstPage = true
        do {
            _ = try await adapter.collectionItems(session: session, collectionID: "manual")
            preconditionFailure("repeating page must not succeed")
        } catch CollectionPageError.incomplete { }
        print("Silo compatibility collection requests, mixed membership and failure recovery passed")
    }
}
