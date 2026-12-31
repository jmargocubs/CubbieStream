import Foundation

/// Transport for an Overseerr / Jellyseerr-compatible request API.
protocol HayReelRequestTransport: AnyObject, Sendable {
    func verify(endpoint: HayReelRequestEndpoint, apiKey: String) async throws -> String
    func search(endpoint: HayReelRequestEndpoint, apiKey: String, query: String) async throws -> [HayReelRequestSearchHit]
    func listRequests(endpoint: HayReelRequestEndpoint, apiKey: String) async throws -> [HayReelRequestRecord]
    func submit(endpoint: HayReelRequestEndpoint, apiKey: String, hit: HayReelRequestSearchHit,
                seasons: [Int]) async throws -> HayReelRequestRecord
    func cancel(endpoint: HayReelRequestEndpoint, apiKey: String, remoteID: Int) async throws
}

enum HayReelRequestClientError: LocalizedError, Equatable {
    case invalidURL
    case unauthorized
    case notFound
    case server(status: Int, message: String)
    case decoding
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: "Request service URL is invalid."
        case .unauthorized: "API key was rejected by the request service."
        case .notFound: "Request was not found on the service."
        case .server(_, let message): message
        case .decoding: "Unexpected response from the request service."
        case .transport(let message): message
        }
    }
}

/// Live HTTP client for Overseerr / Jellyseerr `api/v1` endpoints.
final class HayReelRequestHTTPTransport: HayReelRequestTransport, @unchecked Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func verify(endpoint: HayReelRequestEndpoint, apiKey: String) async throws -> String {
        let data = try await get(path: "api/v1/auth/me", endpoint: endpoint, apiKey: apiKey)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let displayName = json?["displayName"] as? String, !displayName.isEmpty {
            return displayName
        }
        if let email = json?["email"] as? String, !email.isEmpty {
            return email
        }
        return endpoint.kind.title
    }

    func search(endpoint: HayReelRequestEndpoint, apiKey: String, query: String) async throws -> [HayReelRequestSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "query", value: trimmed),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "language", value: "en"),
        ]
        let data = try await get(path: "api/v1/search", endpoint: endpoint, apiKey: apiKey,
                                 query: components.percentEncodedQuery)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            throw HayReelRequestClientError.decoding
        }
        return results.compactMap(Self.decodeSearchHit)
    }

    func listRequests(endpoint: HayReelRequestEndpoint, apiKey: String) async throws -> [HayReelRequestRecord] {
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "take", value: "50"),
            URLQueryItem(name: "skip", value: "0"),
            URLQueryItem(name: "sort", value: "added"),
            URLQueryItem(name: "filter", value: "all"),
        ]
        let data = try await get(path: "api/v1/request", endpoint: endpoint, apiKey: apiKey,
                                 query: components.percentEncodedQuery)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            throw HayReelRequestClientError.decoding
        }
        return results.compactMap(Self.decodeRemoteRequest)
    }

    func submit(endpoint: HayReelRequestEndpoint, apiKey: String, hit: HayReelRequestSearchHit,
                seasons: [Int]) async throws -> HayReelRequestRecord {
        var body: [String: Any] = [
            "mediaType": hit.kind == .movie ? "movie" : "tv",
            "mediaId": hit.tmdbID,
        ]
        if hit.kind == .series {
            body["seasons"] = seasons.isEmpty ? "all" : seasons
        }
        let data = try await post(path: "api/v1/request", endpoint: endpoint, apiKey: apiKey, body: body)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let json, let record = Self.decodeRemoteRequest(json) {
            return record
        }
        // Some servers return the created request without the full media payload.
        var fallback = HayReelRequestPresentation.makeRecord(from: hit, seasons: seasons, status: .pending)
        if let id = json?["id"] as? Int {
            fallback.remoteID = id
            fallback.id = "remote-\(id)"
        }
        return fallback
    }

    func cancel(endpoint: HayReelRequestEndpoint, apiKey: String, remoteID: Int) async throws {
        try await delete(path: "api/v1/request/\(remoteID)", endpoint: endpoint, apiKey: apiKey)
    }

    // MARK: - HTTP

    private func get(path: String, endpoint: HayReelRequestEndpoint, apiKey: String,
                     query: String? = nil) async throws -> Data {
        try await send(method: "GET", path: path, endpoint: endpoint, apiKey: apiKey, query: query, body: nil)
    }

    private func post(path: String, endpoint: HayReelRequestEndpoint, apiKey: String,
                      body: [String: Any]) async throws -> Data {
        try await send(method: "POST", path: path, endpoint: endpoint, apiKey: apiKey, query: nil, body: body)
    }

    private func delete(path: String, endpoint: HayReelRequestEndpoint, apiKey: String) async throws {
        _ = try await send(method: "DELETE", path: path, endpoint: endpoint, apiKey: apiKey, query: nil, body: nil)
    }

    private func send(method: String, path: String, endpoint: HayReelRequestEndpoint, apiKey: String,
                      query: String?, body: [String: Any]?) async throws -> Data {
        guard var components = URLComponents(url: endpoint.baseURL, resolvingAgainstBaseURL: false) else {
            throw HayReelRequestClientError.invalidURL
        }
        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let joined = [basePath, path].filter { !$0.isEmpty }.joined(separator: "/")
        components.path = "/" + joined
        components.percentEncodedQuery = query
        guard let url = components.url else { throw HayReelRequestClientError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(apiKey, forHTTPHeaderField: "X-Api-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw HayReelRequestClientError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw HayReelRequestClientError.transport("Invalid response")
        }
        switch http.statusCode {
        case 200...299:
            return data
        case 401, 403:
            throw HayReelRequestClientError.unauthorized
        case 404:
            throw HayReelRequestClientError.notFound
        default:
            let message = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw HayReelRequestClientError.server(
                status: http.statusCode,
                message: (message?.isEmpty == false ? message! : "Request service error (\(http.statusCode))."))
        }
    }

    // MARK: - Decoding

    private static func decodeSearchHit(_ json: [String: Any]) -> HayReelRequestSearchHit? {
        let mediaType = (json["mediaType"] as? String)?.lowercased()
        let kind: HayReelRequestMediaKind?
        switch mediaType {
        case "movie": kind = .movie
        case "tv": kind = .series
        default: kind = nil
        }
        guard let kind,
              let tmdbID = json["id"] as? Int else { return nil }
        let title = (json["title"] as? String)
            ?? (json["name"] as? String)
            ?? "Untitled"
        let dateString = (json["releaseDate"] as? String) ?? (json["firstAirDate"] as? String)
        let year = year(from: dateString)
        return HayReelRequestSearchHit(
            tmdbID: tmdbID,
            title: title,
            year: year,
            kind: kind,
            overview: json["overview"] as? String,
            posterPath: json["posterPath"] as? String
        )
    }

    private static func decodeRemoteRequest(_ json: [String: Any]) -> HayReelRequestRecord? {
        let remoteID = json["id"] as? Int
        let requestStatus = json["status"] as? Int
        let media = json["media"] as? [String: Any]
        let mediaStatus = media?["status"] as? Int
        let mediaType = ((media?["mediaType"] as? String) ?? (json["type"] as? String))?.lowercased()
        let kind: HayReelRequestMediaKind
        switch mediaType {
        case "movie": kind = .movie
        case "tv": kind = .series
        default: kind = .movie
        }
        let tmdbID = (media?["tmdbId"] as? Int)
            ?? (json["mediaId"] as? Int)
            ?? 0
        guard tmdbID > 0 else { return nil }

        let title = (media?["title"] as? String)
            ?? (media?["name"] as? String)
            ?? (json["title"] as? String)
            ?? "Title \(tmdbID)"
        let year = year(from: (media?["releaseDate"] as? String) ?? (media?["firstAirDate"] as? String))
        let seasons: [Int]
        if let rawSeasons = json["seasons"] as? [[String: Any]] {
            seasons = rawSeasons.compactMap { $0["seasonNumber"] as? Int }.filter { $0 > 0 }
        } else if let ints = json["seasons"] as? [Int] {
            seasons = ints.filter { $0 > 0 }
        } else {
            seasons = []
        }

        let status = HayReelRequestPresentation.mapRemoteStatus(
            requestStatus: requestStatus, mediaStatus: mediaStatus)
        let id = remoteID.map { "remote-\($0)" } ?? "remote-tmdb-\(kind.rawValue)-\(tmdbID)"
        let created = date(from: json["createdAt"] as? String) ?? .now
        let updated = date(from: json["updatedAt"] as? String) ?? created

        return HayReelRequestRecord(
            id: id,
            tmdbID: tmdbID,
            title: title,
            year: year,
            kind: kind,
            status: status,
            seasons: seasons,
            mediaID: nil,
            providerScope: nil,
            overview: media?["overview"] as? String,
            posterPath: media?["posterPath"] as? String,
            remoteID: remoteID,
            failureMessage: nil,
            createdAt: created,
            updatedAt: updated
        )
    }

    private static func year(from dateString: String?) -> Int? {
        guard let dateString, dateString.count >= 4 else { return nil }
        return Int(dateString.prefix(4))
    }

    private static func date(from raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: raw) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: raw)
    }
}

/// In-memory transport for host tests.
final class HayReelRequestMemoryTransport: HayReelRequestTransport, @unchecked Sendable {
    var shouldFailAuth = false
    var nextRemoteID = 100
    private(set) var catalog: [HayReelRequestSearchHit]
    private(set) var requests: [HayReelRequestRecord] = []

    init(catalog: [HayReelRequestSearchHit] = []) {
        self.catalog = catalog
    }

    func verify(endpoint: HayReelRequestEndpoint, apiKey: String) async throws -> String {
        if shouldFailAuth || apiKey.isEmpty { throw HayReelRequestClientError.unauthorized }
        return "Test User"
    }

    func search(endpoint: HayReelRequestEndpoint, apiKey: String, query: String) async throws -> [HayReelRequestSearchHit] {
        _ = try await verify(endpoint: endpoint, apiKey: apiKey)
        let needle = query.lowercased()
        return catalog.filter { $0.title.lowercased().contains(needle) }
    }

    func listRequests(endpoint: HayReelRequestEndpoint, apiKey: String) async throws -> [HayReelRequestRecord] {
        _ = try await verify(endpoint: endpoint, apiKey: apiKey)
        return requests.sorted { $0.updatedAt > $1.updatedAt }
    }

    func submit(endpoint: HayReelRequestEndpoint, apiKey: String, hit: HayReelRequestSearchHit,
                seasons: [Int]) async throws -> HayReelRequestRecord {
        _ = try await verify(endpoint: endpoint, apiKey: apiKey)
        if let existing = requests.first(where: { $0.tmdbID == hit.tmdbID && $0.kind == hit.kind && $0.status.isOpen }) {
            return existing
        }
        let remoteID = nextRemoteID
        nextRemoteID += 1
        var record = HayReelRequestPresentation.makeRecord(from: hit, seasons: seasons, status: .pending)
        record.id = "remote-\(remoteID)"
        record.remoteID = remoteID
        requests.insert(record, at: 0)
        return record
    }

    func cancel(endpoint: HayReelRequestEndpoint, apiKey: String, remoteID: Int) async throws {
        _ = try await verify(endpoint: endpoint, apiKey: apiKey)
        guard let index = requests.firstIndex(where: { $0.remoteID == remoteID }) else {
            throw HayReelRequestClientError.notFound
        }
        requests[index].status = .cancelled
        requests[index].updatedAt = .now
    }
}
