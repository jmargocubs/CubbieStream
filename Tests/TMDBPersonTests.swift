import Foundation

@main
struct TMDBPersonTests {
    static func main() async throws {
        titleCredits()
        personRecord()
        imdbLinks()
        filmographyRoutes()
        try await requests()
        print("TMDBPersonTests passed")
    }

    private static func titleCredits() {
        let movie = Data(#"""
        {"cast":[{"id":1,"name":"Diego Luna","character":"Cassian","profile_path":"/luna.jpg"},{"id":1,"name":"Duplicate"},{"id":0,"name":"Bad"},{"id":2,"name":"No Photo","profile_path":"https://evil.example/a.jpg"}],
         "crew":[{"id":9,"name":"Tony Gilroy","job":"Director","profile_path":"/gilroy.jpg"},{"id":9,"name":"Tony Gilroy","job":"Director"},{"id":8,"name":"Camera","job":"Director of Photography"},{"id":7,"name":"Beau Willimon","job":"Writer"},{"id":6,"name":"Helper","job":"Assistant Director"}]}
        """#.utf8)
        let credits = TMDBPersonDecoding.titleCredits(from: movie)
        precondition(credits?.cast.count == 2)
        precondition(credits?.cast[0] == TMDBCastMember(id: 1, name: "Diego Luna", role: "Cassian", profilePath: "/luna.jpg"))
        precondition(credits?.cast[1].profilePath == nil)
        precondition(credits?.directors.map(\.id) == [9])
        precondition(credits?.writers.map(\.name) == ["Beau Willimon"])
        precondition(credits?.creators.isEmpty == true)

        let show = Data(#"""
        {"created_by":[{"id":4,"name":"Tony Gilroy","profile_path":"/gilroy.jpg"},{"id":0,"name":"Nope"}],
         "credits":{"cast":[{"id":1,"name":"Diego Luna","character":"Cassian","profile_path":"/luna.jpg"}],
                    "crew":[{"id":4,"name":"Tony Gilroy","job":"Creator"},{"id":5,"name":"Episode Director","job":"Director"}]}}
        """#.utf8)
        let tv = TMDBPersonDecoding.titleCredits(from: show)
        precondition(tv?.creators.map(\.id) == [4])
        precondition(tv?.directors.map(\.name) == ["Episode Director"])
        precondition(tv?.cast.first?.name == "Diego Luna")
        precondition(TMDBPersonDecoding.titleCredits(from: Data("[]".utf8)) == nil)
    }

    private static func personRecord() {
        var movies = ""
        for index in 1...30 {
            movies += #"{"id":\#(index),"media_type":"movie","title":"Film \#(index)","release_date":"20\#(String(format: "%02d", index % 100))-01-01","poster_path":"/p\#(index).jpg","character":"Role"},"#
        }
        let body = Data("""
        {"id":287,"name":"Diego Luna","biography":"  An actor.  ","birthday":"1979-12-29","deathday":null,
         "place_of_birth":"Mexico City","known_for_department":"Acting","profile_path":"/luna.jpg","imdb_id":"nm0000001",
         "external_ids":{"imdb_id":"nm0000229"},
         "combined_credits":{"cast":[\(movies){"id":99,"media_type":"person","name":"Ignored"},{"id":50,"media_type":"movie","title":"Adult","adult":true,"release_date":"2020-01-01"},{"id":3,"media_type":"tv","name":"Andor","first_air_date":"2022-09-21","poster_path":"https://nope","character":"Cassian"},{"id":3,"media_type":"tv","name":"Andor","job":"Director","first_air_date":"2022-09-21"}],
         "crew":[{"id":8,"media_type":"movie","title":"Rogue One","job":"Director","release_date":"2016-12-16","poster_path":"/rogue.jpg"}]}}
        """.utf8)
        let record = TMDBPersonDecoding.person(from: body, expectedID: 287)
        precondition(record?.profile.name == "Diego Luna")
        precondition(record?.profile.biography == "An actor.")
        precondition(record?.profile.birthYear == "1979")
        precondition(record?.profile.deathYear == nil)
        precondition(record?.profile.placeOfBirth == "Mexico City")
        precondition(record?.profile.knownForDepartment == "Acting")
        precondition(record?.profile.profilePath == "/luna.jpg")
        precondition(record?.profile.imdbID == "nm0000229")
        precondition(record?.movies.count == 24)
        precondition(record?.movies.first?.year == 2030)
        precondition(record?.movies.contains { $0.title == "Adult" } == false)
        precondition(record?.shows == [TMDBFilmCredit(kind: .tv, tmdbID: 3, title: "Andor", year: 2022,
                                                      posterPath: nil, role: "Cassian")])
        precondition(record?.knownForTitles.isEmpty == false)
        precondition(TMDBPersonDecoding.person(from: body, expectedID: 1) == nil)

        let missing = Data(#"{"id":5,"name":"No Bio","external_ids":{"imdb_id":"https://evil.example"},"imdb_id":"nm0000008"}"#.utf8)
        let sparse = TMDBPersonDecoding.person(from: missing, expectedID: 5)
        precondition(sparse?.profile.biography == nil)
        precondition(sparse?.profile.imdbID == "nm0000008")
        precondition(sparse?.movies.isEmpty == true)
        precondition(sparse?.shows.isEmpty == true)
    }

    private static func imdbLinks() {
        precondition(TMDBIMDbLink.personURL(imdbID: " nm0000229 ")?.absoluteString == "https://www.imdb.com/name/nm0000229/")
        precondition(TMDBIMDbLink.personURL(imdbID: "nm0000229")?.host == "www.imdb.com")
        for bad in ["", "nm", "NM0000229", "tt0000229", "nm0000229/../", "https://www.imdb.com/name/nm0000229/", "nm123abc"] {
            precondition(TMDBIMDbLink.personURL(imdbID: bad) == nil, bad)
        }
    }

    private static func filmographyRoutes() {
        let credit = TMDBFilmCredit(kind: .movie, tmdbID: 11, title: "Rogue One", year: 2016,
                                    posterPath: "/rogue.jpg", role: "Cassian")
        let item = MediaItem(id: "library-11", title: "Rogue One", subtitle: "", kind: .movie, imageURL: nil,
                             accent: "", tmdbID: 11)
        let otherKind = MediaItem(id: "library-11", title: "Rogue One", subtitle: "", kind: .series, imageURL: nil,
                                  accent: "", tmdbID: 11)
        let otherID = MediaItem(id: "library-11", title: "Rogue One", subtitle: "", kind: .movie, imageURL: nil,
                                accent: "", tmdbID: 99)
        let confirmed = TrendingAvailability.available(ConfirmedLibraryTitle(item: item, scope: "session-a"))
        guard case .library(let matched, let scope) = PersonFilmographyRouting.route(
            credit: credit, availability: confirmed, currentScope: "session-a") else {
            preconditionFailure("A verified movie opens in the library")
        }
        precondition(matched.id == "library-11")
        precondition(scope == "session-a")
        guard case .browse = PersonFilmographyRouting.route(credit: credit, availability: confirmed,
                                                            currentScope: "session-b") else {
            preconditionFailure("Another session cannot open the library item")
        }
        for blocked in [
            TrendingAvailability.available(ConfirmedLibraryTitle(item: otherKind, scope: "session-a")),
            .available(ConfirmedLibraryTitle(item: otherID, scope: "session-a")),
            .unavailable, .ambiguous, .failed, .pending
        ] {
            guard case .browse(let title) = PersonFilmographyRouting.route(credit: credit, availability: blocked,
                                                                          currentScope: "session-a") else {
                preconditionFailure("Unverified titles stay on detail")
            }
            precondition(title.tmdbID == 11)
            precondition(title.kind == .movie)
        }
        guard case .browse = PersonFilmographyRouting.route(credit: credit, availability: confirmed,
                                                            currentScope: "") else {
            preconditionFailure("An empty session is not a library match")
        }
    }

    private static func requests() async throws {
        var paths: [String] = []
        let client = TMDBTrendingClient(token: "fixture-token") { request in
            paths.append(request.url?.path ?? "")
            let path = request.url?.path ?? ""
            let body = path.hasPrefix("/3/person/")
                ? #"{"id":7,"name":"Writer"}"#
                : #"{"credits":{"cast":[],"crew":[]},"created_by":[]}"#
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
        let show = try await client.titleCredits(kind: .tv, tmdbID: 83867)
        precondition(paths.last == "/3/tv/83867")
        precondition(show.cast.isEmpty)
        _ = try await client.person(id: 7)
        precondition(paths.last == "/3/person/7")
        let query = "append_to_response=combined_credits,external_ids"
        var sawQuery = false
        let querying = TMDBTrendingClient(token: "fixture-token") { request in
            sawQuery = request.url?.query?.contains(query) == true
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"id":7,"name":"Writer"}"#.utf8), response)
        }
        _ = try await querying.person(id: 7)
        precondition(sawQuery)
        let movieClient = TMDBTrendingClient(token: "fixture-token") { request in
            paths.append(request.url?.path ?? "")
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"cast":[],"crew":[]}"#.utf8), response)
        }
        _ = try await movieClient.titleCredits(kind: .movie, tmdbID: 11)
        precondition(paths.last == "/3/movie/11/credits")
    }
}
