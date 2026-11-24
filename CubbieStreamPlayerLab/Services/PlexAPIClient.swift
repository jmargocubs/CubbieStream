import Foundation

enum PlexError: LocalizedError {
    case invalidResponse, unauthorized, expired, noSecureConnection, unsupportedPlayback
    case http(Int)
    var errorDescription: String? {
        switch self {
        case .invalidResponse: "Plex returned an invalid response."
        case .unauthorized: "Plex authorization was rejected."
        case .expired: "Plex sign-in expired. Please try again."
        case .noSecureConnection: "No verified secure Plex server connection is available."
        case .unsupportedPlayback: "Plex playback is not yet available in this milestone."
        case .http(let code): "Plex request failed (HTTP \(code))."
        }
    }
}

struct PlexAPIClient {
    let session: URLSession
    let clientIdentifier: String
    private let accountURL = URL(string: "https://plex.tv")!

    init(session: URLSession = .shared, clientIdentifier: String) {
        self.session = session; self.clientIdentifier = clientIdentifier
    }

    func request(_ url: URL, token: String? = nil, method: String = "GET") async throws -> Data {
        guard url.scheme == "https" || (url.scheme == "http" && url.host?.hasSuffix(".local") == true) else {
            throw PlexError.noSecureConnection
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Kyro X", forHTTPHeaderField: "X-Plex-Product")
        request.setValue(clientIdentifier, forHTTPHeaderField: "X-Plex-Client-Identifier")
        if let token { request.setValue(token, forHTTPHeaderField: "X-Plex-Token") }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw PlexError.invalidResponse }
        if response.statusCode == 401 { throw PlexError.unauthorized }
        guard (200..<300).contains(response.statusCode) else { throw PlexError.http(response.statusCode) }
        return data
    }

    func pin() async throws -> PlexPIN {
        let url = accountURL.appending(path: "api/v2/pins").appending(queryItems: [URLQueryItem(name: "strong", value: "true")])
        return try decoder.decode(PlexPIN.self, from: await request(url, method: "POST"))
    }

    func checkPIN(_ id: Int) async throws -> PlexPIN {
        try decoder.decode(PlexPIN.self, from: await request(accountURL.appending(path: "api/v2/pins/\(id)")))
    }

    func authorizationURL(code: String) -> URL {
        var components = URLComponents(string: "https://app.plex.tv/auth")!
        components.fragment = "?clientID=\(clientIdentifier)&code=\(code)&context%5Bdevice%5D%5Bproduct%5D=Kyro%20X"
        return components.url!
    }

    func account(token: String) async throws -> PlexAccount {
        try decoder.decode(PlexAccount.self, from: await request(accountURL.appending(path: "api/v2/user"), token: token))
    }

    func resources(token: String) async throws -> [PlexResource] {
        let url = accountURL.appending(path: "api/v2/resources").appending(queryItems: [URLQueryItem(name: "includeHttps", value: "1")])
        return try decoder.decode([PlexResource].self, from: await request(url, token: token))
    }

    func container(_ path: String, server: URL, token: String, query: [URLQueryItem] = []) async throws -> PlexContainer.Body {
        var url = server.appending(path: path)
        if !query.isEmpty { url = url.appending(queryItems: query) }
        return try decoder.decode(PlexContainer.self, from: await request(url, token: token)).MediaContainer
    }

    private var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
