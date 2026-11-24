import Foundation
import Observation

/// Native credentials are isolated from MediaBrowser compatibility connections.
struct SiloNativeSession: Codable, Sendable {
    let serverURL: String
    let accountID: String
    let profileID: String
    let profileName: String
    let profileToken: String?
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
}

@MainActor
@Observable
final class SiloNativeConnection {
    static let account = "silo.native.v2.session"
    private let storage: any SessionStorage
    private(set) var session: SiloNativeSession?

    init(storage: any SessionStorage = KeychainStore()) {
        self.storage = storage
        if let raw = storage.read(account: Self.account), let data = raw.data(using: .utf8) {
            session = try? JSONDecoder().decode(SiloNativeSession.self, from: data)
        }
    }

    func signIn(url: URL, username: String, password: String) async throws -> (SiloNativeCollectionsClient.Login, [SiloNativeCollectionsClient.Profile]) {
        guard await SiloNativeAPIProbe.detect(serverURL: url) != nil else {
            throw SiloNativeCollectionsError.incompatibleServer
        }
        let client = try SiloNativeCollectionsClient(serverURL: url)
        let login = try await client.login(username: username, password: password)
        return (login, try await client.profiles(bearer: login.accessToken))
    }

    func select(url: URL, login: SiloNativeCollectionsClient.Login,
                profile: SiloNativeCollectionsClient.Profile, pin: String?) async throws {
        let client = try SiloNativeCollectionsClient(serverURL: url)
        let identity = try await client.selectProfile(profile, pin: pin, bearer: login.accessToken,
                                                      accountID: login.accountID)
        _ = try await client.libraries(bearer: login.accessToken, identity: identity)
        let saved = SiloNativeSession(serverURL: url.absoluteString, accountID: login.accountID,
            profileID: profile.id, profileName: profile.name, profileToken: identity.profileToken,
            accessToken: login.accessToken, refreshToken: login.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(login.expiresIn)))
        let data = try JSONEncoder().encode(saved)
        try storage.save(String(decoding: data, as: UTF8.self), account: Self.account)
        session = saved
    }

    func validSession() async throws -> SiloNativeSession? {
        guard let current = session, let url = URL(string: current.serverURL) else { return nil }
        if current.expiresAt > Date().addingTimeInterval(60) { return current }
        let login = try await SiloNativeCollectionsClient(serverURL: url).refresh(refreshToken: current.refreshToken)
        guard login.accountID == current.accountID else { throw SiloNativeCollectionsError.unauthorized }
        let renewed = SiloNativeSession(serverURL: current.serverURL, accountID: current.accountID,
            profileID: current.profileID, profileName: current.profileName, profileToken: current.profileToken,
            accessToken: login.accessToken, refreshToken: login.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(login.expiresIn)))
        let data = try JSONEncoder().encode(renewed)
        try storage.save(String(decoding: data, as: UTF8.self), account: Self.account)
        session = renewed
        return renewed
    }

    func refreshAfterRejection() async throws -> SiloNativeSession? {
        guard let current = session, let url = URL(string: current.serverURL) else { return nil }
        let login = try await SiloNativeCollectionsClient(serverURL: url).refresh(refreshToken: current.refreshToken)
        guard login.accountID == current.accountID else { throw SiloNativeCollectionsError.unauthorized }
        let renewed = SiloNativeSession(serverURL: current.serverURL, accountID: current.accountID,
            profileID: current.profileID, profileName: current.profileName, profileToken: current.profileToken,
            accessToken: login.accessToken, refreshToken: login.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(login.expiresIn)))
        let data = try JSONEncoder().encode(renewed)
        try storage.save(String(decoding: data, as: UTF8.self), account: Self.account)
        session = renewed
        return renewed
    }

    func disconnect() {
        storage.delete(account: Self.account)
        session = nil
    }
}
