import Foundation
import os

/// Deterministic checks for the anonymous TheIntroDB reader and the server-first
/// merge policy. No network: the transport answers from a recorded body.
@main
struct IntroDBMarkerTests {
    final class Transport: @unchecked Sendable {
        private let state = OSAllocatedUnfairLock<[URLRequest]>(initialState: [])
        private let status: Int
        private let body: Data

        init(status: Int = 200, body: String) {
            self.status = status
            self.body = Data(body.utf8)
        }

        var requests: [URLRequest] { state.withLock { $0 } }

        var closure: TheIntroDBClient.Transport {
            { [self] request in
                state.withLock { $0.append(request) }
                let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                               httpVersion: nil, headerFields: nil)!
                return (body, response)
            }
        }
    }

    static func identity(tvdb: Int? = 393189, tmdb: Int? = nil, imdb: String? = nil,
                         season: Int? = 1, episode: Int? = 1, episodeKind: Bool = true,
                         duration: TimeInterval = 2352) -> MarkerIdentity {
        MarkerIdentity(tvdbID: tvdb, tmdbID: tmdb, imdbID: imdb, season: season, episode: episode,
                       isEpisode: episodeKind, durationSeconds: duration)
    }

    static func main() async throws {
        let base = URL(string: "https://fixture.invalid/v4")!

        // Query building: TVDB is preferred, episode numbers and duration are sent.
        let transport = Transport(body: ##"{"tvdb_id":393189,"type":"tv","season":1,"episode":1,"credits":[{"start_ms":2142875,"end_ms":null}]}"##)
        let client = TheIntroDBClient(baseURL: base, transport: transport.closure)
        let request = client.request(for: identity(tmdb: 83867, imdb: "tt9253284"))!
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
        let values = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
        precondition(values["tvdb_id"] == "393189")
        precondition(values["tmdb_id"] == nil && values["imdb_id"] == nil, "TVDB wins over alternates")
        precondition(values["season"] == "1" && values["episode"] == "1")
        precondition(values["duration_ms"] == "2352000")
        precondition(request.value(forHTTPHeaderField: "Accept") == "application/json")

        let imdbRequest = client.request(for: identity(tvdb: nil, tmdb: nil, imdb: "tt9253284"))!
        precondition(URLComponents(url: imdbRequest.url!, resolvingAgainstBaseURL: false)!
            .queryItems!.contains { $0.name == "imdb_id" && $0.value == "tt9253284" })

        let movie = client.request(for: identity(tvdb: 169, season: nil, episode: nil,
                                                 episodeKind: false, duration: 7200))!
        let movieValues = Dictionary(uniqueKeysWithValues: URLComponents(url: movie.url!, resolvingAgainstBaseURL: false)!
            .queryItems!.map { ($0.name, $0.value ?? "") })
        precondition(movieValues["season"] == nil && movieValues["episode"] == nil)
        precondition(client.request(for: identity(tvdb: nil, tmdb: nil, imdb: nil)) == nil,
                     "No identity means no request")

        // Reading: null start becomes 0, null end becomes the known duration.
        let segments = await client.segments(for: identity())
        precondition(segments.count == 1)
        precondition(transport.requests.count == 1, "One bounded request per lookup")
        precondition(segments[0].kind == .credits)
        precondition(abs(segments[0].startSeconds - 2142.875) < 0.001)
        precondition(segments[0].endSeconds == 2352)

        // Missing arrays are empty, repeated segment types are preserved.
        let repeated = TheIntroDBClient(baseURL: base, transport: Transport(body: ##"{"intro":[{"start_ms":null,"end_ms":60000},{"start_ms":100000,"end_ms":160000}],"recap":[{"start_ms":0,"end_ms":30000}]}"##).closure)
        let repeatedSegments = await repeated.segments(for: identity(duration: 2000))
        precondition(repeatedSegments.count == 3)
        precondition(repeatedSegments[0] == MediaSegment(kind: .intro, startSeconds: 0, endSeconds: 60))
        precondition(repeatedSegments[1] == MediaSegment(kind: .intro, startSeconds: 100, endSeconds: 160))
        precondition(repeatedSegments[2].kind == .recap)

        // A null end without a duration cannot become a segment.
        let noDuration = await client.segments(for: identity(duration: 0))
        precondition(noDuration.isEmpty)

        // Every non-200 answer is an empty success, never a throw.
        for status in [404, 429, 500] {
            let failing = TheIntroDBClient(baseURL: base, transport: Transport(status: status,
                body: ##"{"error":"no submissions for this media","code":"no_submissions"}"##).closure)
            let answer = await failing.segments(for: identity())
            precondition(answer.isEmpty)
        }
        let garbage = TheIntroDBClient(baseURL: base, transport: Transport(body: "not json").closure)
        let garbageAnswer = await garbage.segments(for: identity())
        precondition(garbageAnswer.isEmpty)

        // Merge: server owns its kind, external fills only missing kinds.
        let serverIntro = MediaSegment(kind: .intro, startSeconds: 10, endSeconds: 50)
        let externalIntro = MediaSegment(kind: .intro, startSeconds: 10, endSeconds: 50)
        let externalCredits = MediaSegment(kind: .credits, startSeconds: 2142.875, endSeconds: 2352)
        let merged = MarkerMergePolicy.merged(server: [serverIntro],
                                              external: [externalIntro, externalCredits],
                                              duration: 2352)
        precondition(merged == [serverIntro, externalCredits], "Server intro wins; external credits fill the gap")

        let serverCredits = MediaSegment(kind: .credits, startSeconds: 2130, endSeconds: 2352)
        let overlapped = MarkerMergePolicy.merged(server: [serverCredits], external: [externalCredits],
                                                  duration: 2352)
        precondition(overlapped == [serverCredits], "A server segment is never replaced")

        // An invalid server segment does not claim its kind, so a valid external one is used.
        let staleServer = MediaSegment(kind: .credits, startSeconds: 3000, endSeconds: 3100)
        let recovered = MarkerMergePolicy.merged(server: [staleServer], external: [externalCredits],
                                                 duration: 2352)
        precondition(recovered == [externalCredits])

        // Out-of-range external answers are dropped, and exact duplicates are not doubled.
        let tooLong = MediaSegment(kind: .recap, startSeconds: 2400, endSeconds: 2500)
        let duplicate = MarkerMergePolicy.merged(server: [serverIntro],
                                                 external: [externalIntro, tooLong], duration: 2352)
        precondition(duplicate == [serverIntro])

        // Sorting is deterministic by start time.
        let sorted = MarkerMergePolicy.merged(server: [], external: [externalCredits, serverIntro],
                                              duration: 2352)
        precondition(sorted == [serverIntro, externalCredits])

        print("TheIntroDB marker tests passed")
    }
}
