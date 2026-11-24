import Foundation

struct PlexServerChoice: Identifiable {
    let accountID: Int
    let resource: PlexResource
    let url: URL
    let isRelay: Bool
    var id: String { "plex:\(accountID):\(resource.clientIdentifier)" }
    var label: String { resource.name }
}

/// Account token is stored once; server records contain only an account reference.
final class PlexConnectionService {
    private let storage: any SessionStorage
    private let client: PlexAPIClient
    private let defaults: UserDefaults
    private let accountIDKey = "plex.account-id"
    private let clientIDKey = "plex.client-id"

    init(storage: any SessionStorage = KeychainStore(), session: URLSession = .shared,
         defaults: UserDefaults = .standard) {
        self.storage = storage; self.defaults = defaults
        let id: String
        if let saved = defaults.string(forKey: clientIDKey), !saved.isEmpty { id = saved }
        else { id = UUID().uuidString; defaults.set(id, forKey: clientIDKey) }
        client = PlexAPIClient(session: session, clientIdentifier: id)
    }

    func beginSignIn() async throws -> (pin: PlexPIN, url: URL) {
        let pin = try await client.pin()
        return (pin, client.authorizationURL(code: pin.code))
    }

    /// Call from UI while presented; cancellation exits immediately, expiry is explicit.
    func completeSignIn(pin: PlexPIN) async throws -> PlexAccount {
        while true {
            try Task.checkCancellation()
            if let expiry = pin.expiresAt, Date() >= expiry { throw PlexError.expired }
            let current = try await client.checkPIN(pin.id)
            if let token = current.authToken, !token.isEmpty {
                let account = try await client.account(token: token)
                try storage.save(token, account: tokenKey(account.id))
                defaults.set(account.id, forKey: accountIDKey)
                return account
            }
            try await Task.sleep(for: .seconds(1))
        }
    }

    func restoredAccount() async throws -> PlexAccount? {
        guard let id = defaults.object(forKey: accountIDKey) as? Int,
              let token = storage.read(account: tokenKey(id)) else { return nil }
        return try await client.account(token: token)
    }

    func discoverServers() async throws -> [PlexServerChoice] {
        guard let account = try await restoredAccount(), let token = storage.read(account: tokenKey(account.id)) else {
            throw PlexError.unauthorized
        }
        return try await client.resources(token: token).filter { $0.provides?.split(separator: ",").contains("server") == true }
            .compactMap { resource in
                // Relay is not used for the initial catalog milestone. No silent HTTP downgrade.
                guard let connection = resource.connections.first(where: {
                    guard let url = URL(string: $0.uri) else { return false }
                    return url.scheme == "https" && $0.relay != true
                }), let url = URL(string: connection.uri) else { return nil }
                return PlexServerChoice(accountID: account.id, resource: resource, url: url, isRelay: false)
            }
    }

    func session(for choice: PlexServerChoice) throws -> MediaServerSession {
        guard let token = choice.resource.accessToken ?? storage.read(account: tokenKey(choice.accountID)) else {
            throw PlexError.unauthorized
        }
        return MediaServerSession(serverURL: choice.url, userID: String(choice.accountID),
                                  userName: choice.resource.name, credential: token)
    }

    func disconnectAccount() {
        if let id = defaults.object(forKey: accountIDKey) as? Int { storage.delete(account: tokenKey(id)) }
        defaults.removeObject(forKey: accountIDKey)
    }

    private func tokenKey(_ id: Int) -> String { "plex.account.\(id).token" }
}
