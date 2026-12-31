import Foundation

enum EmbyConnectError: LocalizedError {
    case invalidCredentials
    case requestFailed(Int)
    case noServersFound
    case serverUnreachable
    case exchangeFailed(String)
    case decodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidCredentials: "The Emby Connect username or password was not accepted."
        case .requestFailed(let status): "Emby Connect returned HTTP \(status)."
        case .noServersFound: "No Emby servers are linked to this Emby Connect account."
        case .serverUnreachable: "Could not reach the selected Emby server on either its local or remote address."
        case .exchangeFailed(let msg): "Failed to exchange Emby Connect token on server: \(msg)"
        case .decodingFailed(let msg): "Could not decode Emby Connect response: \(msg)"
        }
    }
}

struct EmbyConnectServer: Identifiable, Codable, Equatable, Sendable {
    let accessKey: String
    let systemId: String
    let name: String
    let url: String?
    let localAddress: String?

    var id: String { systemId }

    enum CodingKeys: String, CodingKey {
        case accessKey = "AccessKey"
        case systemId = "SystemId"
        case name = "Name"
        case url = "Url"
        case localAddress = "LocalAddress"
    }
}

struct EmbyConnectAuthResult: Sendable {
    let connectUserId: String
    let connectAccessToken: String
    let servers: [EmbyConnectServer]
}

struct EmbyConnectExchangeResponse: Decodable {
    let accessToken: String
    let userId: String
    enum CodingKeys: String, CodingKey {
        case accessToken = "AccessToken"
        case userId = "UserId"
    }
}

/// Service handling authentication against Emby Connect (https://connect.emby.media)
/// and exchanging connect tokens for local server session credentials.
struct EmbyConnectService: Sendable {
    private let httpSession: URLSession
    private let connectBaseURL: URL
    private let clientIdentity: MediaBrowserClientIdentity

    init(session: URLSession = .shared,
         baseURL: URL = URL(string: "https://connect.emby.media")!,
         identity: MediaBrowserClientIdentity = KyroXClientIdentity.current()) {
        self.httpSession = session
        self.connectBaseURL = baseURL
        self.clientIdentity = identity
    }

    /// Authenticates with Emby Connect and retrieves the user's accessible servers.
    func authenticate(nameOrEmail: String, rawPassword: String) async throws -> EmbyConnectAuthResult {
        var req = URLRequest(url: connectBaseURL.appendingPathComponent("service/user/authenticate"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("HayReel/1.0", forHTTPHeaderField: "X-Application")
        req.httpBody = try JSONEncoder().encode(["nameOrEmail": nameOrEmail, "rawpw": rawPassword])

        let (data, response) = try await httpSession.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw EmbyConnectError.requestFailed(0)
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 400 {
                throw EmbyConnectError.invalidCredentials
            }
            throw EmbyConnectError.requestFailed(http.statusCode)
        }

        struct ConnectLoginResponse: Decodable {
            let connectAccessToken: String?
            let connectUserId: String?
            let accessToken: String?
            let id: String?
            enum CodingKeys: String, CodingKey {
                case connectAccessToken = "ConnectAccessToken"
                case connectUserId = "ConnectUserId"
                case accessToken = "AccessToken"
                case id = "Id"
            }
        }

        let login: ConnectLoginResponse
        do {
            login = try JSONDecoder().decode(ConnectLoginResponse.self, from: data)
        } catch {
            throw EmbyConnectError.decodingFailed(error.localizedDescription)
        }

        let token = login.connectAccessToken ?? login.accessToken
        let userId = login.connectUserId ?? login.id
        guard let token, let userId, !token.isEmpty, !userId.isEmpty else {
            throw EmbyConnectError.decodingFailed("Missing token or user ID in Connect response.")
        }

        let servers = try await fetchServers(userId: userId, token: token)
        return EmbyConnectAuthResult(connectUserId: userId, connectAccessToken: token, servers: servers)
    }

    /// Fetches all Emby servers registered under the Connect user.
    func fetchServers(userId: String, token: String) async throws -> [EmbyConnectServer] {
        var components = URLComponents(url: connectBaseURL.appendingPathComponent("service/servers"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "userId", value: userId)]
        var req = URLRequest(url: components.url!)
        req.httpMethod = "GET"
        req.setValue("HayReel/1.0", forHTTPHeaderField: "X-Application")
        req.setValue(token, forHTTPHeaderField: "X-Connect-UserToken")

        let (data, response) = try await httpSession.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw EmbyConnectError.requestFailed((response as? HTTPURLResponse)?.statusCode ?? 0)
        }

        let servers = try JSONDecoder().decode([EmbyConnectServer].self, from: data)
        return servers
    }

    /// Resolves the optimal endpoint (LAN LocalAddress vs WAN Remote URL) and exchanges the
    /// Connect access key on the target server for a local server AccessToken.
    func exchangeServerToken(server: EmbyConnectServer, connectUserId: String) async throws
        -> (serverURL: URL, accessToken: String, userID: String) {
        // 1. Try local address first if available (faster and avoids hairpin NAT)
        if let localStr = server.localAddress, let localURL = MediaServerAdapterFactory.normalizedServerURL(localStr) {
            if let result = try? await performExchange(on: localURL, server: server, connectUserId: connectUserId, timeout: 3.0) {
                return (localURL, result.accessToken, result.userId)
            }
        }

        // 2. Fall back to remote WAN URL
        if let remoteStr = server.url, let remoteURL = MediaServerAdapterFactory.normalizedServerURL(remoteStr) {
            let result = try await performExchange(on: remoteURL, server: server, connectUserId: connectUserId, timeout: 10.0)
            return (remoteURL, result.accessToken, result.userId)
        }

        throw EmbyConnectError.serverUnreachable
    }

    private func performExchange(on serverURL: URL, server: EmbyConnectServer, connectUserId: String, timeout: TimeInterval) async throws -> EmbyConnectExchangeResponse {
        var components = URLComponents(url: serverURL.appendingPathComponent("Connect/Exchange"), resolvingAgainstBaseURL: false)
        if components == nil || components?.url == nil {
            components = URLComponents(url: serverURL.appendingPathComponent("emby/Connect/Exchange"), resolvingAgainstBaseURL: false)
        }
        components?.queryItems = [
            URLQueryItem(name: "ConnectUserId", value: connectUserId),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components?.url else { throw EmbyConnectError.serverUnreachable }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = timeout
        req.setValue(server.accessKey, forHTTPHeaderField: "X-Emby-Token")
        req.setValue("HayReel/1.0", forHTTPHeaderField: "X-Application")

        let (data, response) = try await httpSession.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw EmbyConnectError.exchangeFailed("Server responded with HTTP \(status)")
        }

        return try JSONDecoder().decode(EmbyConnectExchangeResponse.self, from: data)
    }
}
