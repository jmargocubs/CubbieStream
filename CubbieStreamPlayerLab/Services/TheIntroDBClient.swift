import Foundation

/// Anonymous TheIntroDB v4 reader. Reads need no API key; submissions and
/// episode-order mapping are deliberately out of scope.
///
/// The service is community-run and enforces per-IP and per-media limits, so the
/// client makes one bounded request, never retries, and lets `LibraryService`
/// own caching. Every failure (offline, 404, 429, malformed body) is an empty
/// answer rather than an error: markers are an enhancement, not a requirement.
struct TheIntroDBClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static let defaultBaseURL = URL(string: "https://api.theintrodb.org/v4")!

    let baseURL: URL
    let transport: Transport

    init(baseURL: URL = TheIntroDBClient.defaultBaseURL,
         transport: @escaping Transport = { request in try await URLSession.shared.data(for: request) }) {
        self.baseURL = baseURL
        self.transport = transport
    }

    func segments(for identity: MarkerIdentity) async -> [MediaSegment] {
        guard identity.hasIdentity, let request = request(for: identity) else { return [] }
        guard let (data, response) = try? await transport(request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return [] }
        return payload.segments(for: identity)
    }

    func request(for identity: MarkerIdentity) -> URLRequest? {
        guard var components = URLComponents(url: baseURL.appendingPathComponent("media"),
                                             resolvingAgainstBaseURL: false) else { return nil }
        var query: [URLQueryItem] = []
        if let tvdbID = identity.tvdbID, tvdbID > 0 {
            query.append(URLQueryItem(name: "tvdb_id", value: String(tvdbID)))
        } else if let tmdbID = identity.tmdbID, tmdbID > 0 {
            query.append(URLQueryItem(name: "tmdb_id", value: String(tmdbID)))
        } else if let imdbID = identity.imdbID, !imdbID.isEmpty {
            query.append(URLQueryItem(name: "imdb_id", value: imdbID))
        } else {
            return nil
        }
        if identity.isEpisode, let season = identity.season, let episode = identity.episode {
            query.append(URLQueryItem(name: "season", value: String(season)))
            query.append(URLQueryItem(name: "episode", value: String(episode)))
        }
        if identity.durationSeconds > 0 {
            query.append(URLQueryItem(name: "duration_ms",
                                      value: String(Int((identity.durationSeconds * 1000).rounded()))))
        }
        components.queryItems = query
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private struct Payload: Decodable {
        let intro: [Entry]?
        let recap: [Entry]?
        let credits: [Entry]?
        let preview: [Entry]?

        struct Entry: Decodable {
            let startMS: Int?
            let endMS: Int?

            enum CodingKeys: String, CodingKey {
                case startMS = "start_ms", endMS = "end_ms"
            }
        }

        func segments(for identity: MarkerIdentity) -> [MediaSegment] {
            resolve(intro, as: .intro, identity: identity)
                + resolve(recap, as: .recap, identity: identity)
                + resolve(credits, as: .credits, identity: identity)
                + resolve(preview, as: .preview, identity: identity)
        }

        private func resolve(_ entries: [Entry]?, as kind: MediaSegmentKind,
                             identity: MarkerIdentity) -> [MediaSegment] {
            (entries ?? []).compactMap { entry in
                let start = Double(entry.startMS ?? 0) / 1000
                let end: Double
                if let endMS = entry.endMS {
                    end = Double(endMS) / 1000
                } else if identity.durationSeconds > 0 {
                    // A null end means "to the end of the media".
                    end = identity.durationSeconds
                } else {
                    return nil
                }
                guard end > start else { return nil }
                return MediaSegment(kind: kind, startSeconds: start, endSeconds: end)
            }
        }
    }
}
