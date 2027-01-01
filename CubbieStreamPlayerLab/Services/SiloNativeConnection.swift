import Foundation
import Observation

/// Native credentials are isolated from MediaBrowser compatibility connections.
struct SiloNativeSession: Codable, Hashable, Sendable {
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
    // There is one native session per app. Sharing this task makes separately
    // constructed Keychain-backed connections join the same renewal.
    private struct RenewalKey: Hashable {
        let store: UUID?
        let session: SiloNativeSession
    }
    private static var renewals: [RenewalKey: (id: UUID, task: Task<SiloNativeSession?, Error>)] = [:]
    private let isolatedStoreID: UUID?
    private let storage: any SessionStorage
    private let renew: (SiloNativeSession) async throws -> SiloNativeCollectionsClient.Login
    private(set) var session: SiloNativeSession?

    init(
        storage: any SessionStorage = KeychainStore(),
        renew: @escaping (SiloNativeSession) async throws -> SiloNativeCollectionsClient.Login = { current in
            guard let url = URL(string: current.serverURL) else {
                throw SiloNativeCollectionsError.invalidEndpoint
            }
            return try await SiloNativeCollectionsClient(serverURL: url).refresh(
                refreshToken: current.refreshToken)
        }
    ) {
        self.storage = storage
        isolatedStoreID = storage is KeychainStore ? nil : UUID()
        self.renew = renew
        session = Self.read(storage)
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
        guard let current = Self.read(storage) else { session = nil; return nil }
        session = current
        if current.expiresAt > Date().addingTimeInterval(60) { return current }
        return try await renewSession(current)
    }

    func refreshAfterRejection(rejectedAccessToken: String? = nil) async throws -> SiloNativeSession? {
        guard let current = Self.read(storage) else { session = nil; return nil }
        session = current
        if let rejectedAccessToken, current.accessToken != rejectedAccessToken { return current }
        return try await renewSession(current)
    }

    private func renewSession(_ current: SiloNativeSession) async throws -> SiloNativeSession? {
        // A different connection may have renewed, selected a profile, or
        // disconnected since this instance last read its in-memory snapshot.
        guard let raw = storage.read(account: Self.account),
              Self.decode(raw) == current else {
            session = Self.read(storage)
            return nil
        }
        let key = RenewalKey(store: isolatedStoreID, session: current)
        if let shared = Self.renewals[key] {
            let latest = try await shared.task.value
            session = Self.read(storage)
            return latest == session ? latest : nil
        }

        let id = UUID()
        let task = Task<SiloNativeSession?, Error> { [storage, renew] in
            let login = try await renew(current)
            guard login.accountID == current.accountID else {
                throw SiloNativeCollectionsError.unauthorized
            }
            let renewed = SiloNativeSession(serverURL: current.serverURL, accountID: current.accountID,
                profileID: current.profileID, profileName: current.profileName, profileToken: current.profileToken,
                accessToken: login.accessToken, refreshToken: login.refreshToken,
                expiresAt: Date().addingTimeInterval(TimeInterval(login.expiresIn)))

            // Never let a late response resurrect a disconnected session or
            // overwrite a newer login/profile selection.
            guard storage.read(account: Self.account) == raw else { return nil }
            let data = try JSONEncoder().encode(renewed)
            try storage.save(String(decoding: data, as: UTF8.self), account: Self.account)
            return renewed
        }
        Self.renewals[key] = (id, task)
        defer {
            if Self.renewals[key]?.id == id { Self.renewals[key] = nil }
        }
        let result = try await task.value
        session = Self.read(storage)
        return result == session ? result : nil
    }

    private static func decode(_ raw: String) -> SiloNativeSession? {
        guard let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(SiloNativeSession.self, from: data)
    }

    private static func read(_ storage: any SessionStorage) -> SiloNativeSession? {
        guard let raw = storage.read(account: account) else { return nil }
        return decode(raw)
    }

    func disconnect() {
        storage.delete(account: Self.account)
        session = nil
    }
}
