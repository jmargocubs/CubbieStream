import Foundation

@main
struct TMDBCreditsTests {
    static func main() async throws {
        var requestedPath = ""
        let client = TMDBTrendingClient(token: "fixture-token") { request in
            requestedPath = request.url?.path ?? ""
            let body = #"{"cast":[{"id":1,"name":"Bryan Cranston","character":"Walter White","profile_path":"/verified.jpg"},{"id":1,"name":"Duplicate","profile_path":"/duplicate.jpg"},{"id":0,"name":"Bad ID","profile_path":"/bad.jpg"},{"id":2,"name":"No Photo","profile_path":"https://wrong.example/photo.jpg"},{"id":3,"name":"   "}]}"#
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            return (Data(body.utf8), response)
        }
        let cast = try await client.credits(kind: .tv, tmdbID: 1396)
        precondition(requestedPath == "/3/tv/1396/credits")
        precondition(cast.count == 2)
        precondition(cast[0] == TMDBCastMember(id: 1, name: "Bryan Cranston", role: "Walter White",
                                               profilePath: "/verified.jpg"))
        precondition(cast[1] == TMDBCastMember(id: 2, name: "No Photo", role: nil, profilePath: nil))
        precondition(TMDBImage.url(path: cast[0].profilePath, size: .profile)?.host == TMDBImage.host)
        precondition(TMDBImage.Size.profile.rawValue == "w185")
        print("TMDBCreditsTests passed")
    }
}
