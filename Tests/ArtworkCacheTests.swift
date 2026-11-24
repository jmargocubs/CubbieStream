import Foundation

private final class ArtworkProtocol: URLProtocol {
    static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(request)
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": "image/jpeg"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
        client?.urlProtocol(self, didLoad: Data([0xFF, 0xD8, 0xFF]))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@main
struct ArtworkCacheTests {
    static func main() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ArtworkProtocol.self]
        let client = JellyfinAPIClient(
            serverURL: URL(string: "https://jellyfin.example.test")!,
            session: URLSession(configuration: configuration)
        )
        let url = URL(string: "https://jellyfin.example.test/Items/poster")!
        _ = try await client.artworkData(url: url)
        precondition(ArtworkProtocol.requests.count == 1)
        precondition(ArtworkProtocol.requests[0].cachePolicy == .reloadIgnoringLocalCacheData,
                     "The authenticated transport must not read from Foundation's URL-only cache")
        _ = try await client.artworkData(url: url)
        precondition(ArtworkProtocol.requests.count == 2,
                     "Only the account-scoped source store should serve cached artwork")
        print("Artwork transport cache isolation test passed")
    }
}
