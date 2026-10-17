import Foundation

private final class ArtworkMappingProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let body: String
        if url.path == "/System/Info" {
            body = "{\"ServerName\":\"Fixture\",\"Version\":\"1\",\"Id\":\"s1\"}"
        } else {
            body = """
            {"Items":[
              {"Id":"thumb","Name":"Thumb only","Type":"Movie","ImageTags":{"Thumb":"t1"}},
              {"Id":"bare","Name":"No art","Type":"Movie"},
              {"Id":"all","Name":"All art","Type":"Movie",
               "ImageTags":{"Primary":"p1","Thumb":"t2","Logo":"l1"},
               "BackdropImageTags":["b1"]}
            ],"TotalRecordCount":3}
            """
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class ArtworkMappingStore: SessionStorage {
    func save(_ value: String, account: String) throws {}
    func read(account: String) -> String? {
        "{\"serverURL\":\"https://fixture.invalid\",\"token\":\"t\",\"userID\":\"u1\",\"userName\":\"U\"}"
    }
    func delete(account: String) {}
}

@main
struct ArtworkURLMappingTests {
    @MainActor static func main() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ArtworkMappingProtocol.self]
        let service = LibraryService(keychain: ArtworkMappingStore(),
                                     session: URLSession(configuration: configuration))
        await service.restoreSavedSessionIfNeeded()

        let items = Dictionary(uniqueKeysWithValues: service.movies.map { ($0.id, $0) })
        precondition(items.count == 3)
        let thumb = items["thumb"]!
        precondition(thumb.imageURL == nil && thumb.logoURL == nil)
        precondition(thumb.thumbURL?.path == "/Items/thumb/Images/Thumb")
        precondition(ArtworkPriority.preferred(wide: false, for: thumb) == thumb.thumbURL)
        precondition(ArtworkPriority.preferred(wide: true, for: thumb) == thumb.thumbURL)

        let bare = items["bare"]!
        precondition(ArtworkPriority.preferred(wide: false, for: bare) == nil)
        precondition(ArtworkPriority.preferred(wide: true, for: bare) == nil)
        precondition(bare.logoURL == nil)

        let all = items["all"]!
        precondition(all.imageURL?.path == "/Items/all/Images/Primary")
        precondition(all.thumbURL?.path == "/Items/all/Images/Thumb")
        precondition(all.backdropURL?.path == "/Items/all/Images/Backdrop/0")
        precondition(all.logoURL?.path == "/Items/all/Images/Logo")
        precondition(Set([all.imageURL, all.thumbURL, all.backdropURL].compactMap { $0 }).count == 3)
        print("Artwork URL mapping tests passed")
    }
}
