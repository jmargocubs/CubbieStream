import Foundation

private final class RenewalSessionStore: SessionStorage {
    private var value: String?
    func save(_ value: String, account: String) throws { self.value = value }
    func read(account: String) -> String? { value }
    func delete(account: String) { value = nil }
}

@main
struct SiloNativeSessionRenewalTests {
    @MainActor static func main() async throws {
        let store = RenewalSessionStore()
        let original = SiloNativeSession(serverURL: "https://silo.invalid", accountID: "account",
            profileID: "profile", profileName: "Profile", profileToken: nil,
            accessToken: "old-access", refreshToken: "old-refresh",
            expiresAt: .distantPast)
        let encoded = try JSONEncoder().encode(original)
        try store.save(String(decoding: encoded, as: UTF8.self), account: SiloNativeConnection.account)

        let gate = RenewalGate()
        let connection = SiloNativeConnection(storage: store) { _ in
            await gate.wait()
            return .init(accountID: "account", accessToken: "new-access",
                         refreshToken: "new-refresh", expiresIn: 3600)
        }
        let pending = Task { try await connection.validSession() }
        await gate.started()
        connection.disconnect()
        await gate.release()
        let afterDisconnect = try await pending.value
        precondition(afterDisconnect == nil, "A late renewal must not restore a disconnected session")
        precondition(store.read(account: SiloNativeConnection.account) == nil)

        try store.save(String(decoding: encoded, as: UTF8.self), account: SiloNativeConnection.account)
        let flight = RenewalGate()
        var renewals = 0
        let connected = SiloNativeConnection(storage: store) { _ in
            renewals += 1
            if renewals == 1 { await flight.wait() }
            return .init(accountID: "account", accessToken: "current-access",
                         refreshToken: "current-refresh", expiresIn: 3600)
        }
        let first = Task { try await connected.validSession() }
        await flight.started()
        let second = Task { try await connected.validSession() }
        await Task.yield()
        await flight.release()
        let a = try await first.value
        let b = try await second.value
        let c = try await connected.refreshAfterRejection(rejectedAccessToken: "old-access")
        precondition(a?.accessToken == "current-access" && a == b && b == c && renewals == 1)
    }
}

private actor RenewalGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var startContinuation: CheckedContinuation<Void, Never>?
    func wait() async {
        startContinuation?.resume()
        startContinuation = nil
        await withCheckedContinuation { continuation = $0 }
    }
    func started() async {
        if continuation != nil { return }
        await withCheckedContinuation { startContinuation = $0 }
    }
    func release() {
        continuation?.resume()
        continuation = nil
    }
}
