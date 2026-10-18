import Foundation

enum MediaServerProvider: String, Codable, CaseIterable {
    case silo, jellyfin, emby, plex
}

struct SavedConnection: Codable, Equatable, Identifiable {
    let id: String
    let provider: MediaServerProvider
    var displayName: String
    var serverURL: String
    var serverID: String?
    var userID: String?
    var lastUsedAt: Date
}

/// The existing Silo session format is intentionally unchanged in Keychain.
struct SiloSessionCredential: Codable, Equatable {
    let serverURL: String
    let token: String
    let userID: String
    let userName: String
}

protocol ConnectionMetadataStorage {
    func read(key: String) throws -> Data?
    func write(_ data: Data, key: String) throws
}

struct FileConnectionMetadataStorage: ConnectionMetadataStorage {
    private let directory: URL
    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KyroConnections", isDirectory: true)
    }
    func read(key: String) throws -> Data? {
        let path = directory.appendingPathComponent(key)
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        return try Data(contentsOf: path)
    }
    func write(_ data: Data, key: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent(key), options: .atomic)
    }
}

enum ConnectionStoreError: Error {
    case corruptMetadata
    case invalidConnection
    case duplicateConnection
    case connectionNotFound
    case credentialVerificationFailed
    case metadataVerificationFailed
    case invalidLegacySession
}

/// A single metadata snapshot contains both the saved list and active ID.
/// The second copy permits recovery if one metadata file is corrupted.
final class ConnectionStore {
    static let legacyConnectionID = "legacy-silo"
    static let primaryKey = "mediaConnections.v1"
    static let backupKey = "mediaConnections.v1.backup"

    private struct Snapshot: Codable {
        let version: Int
        let revision: UInt64
        let connections: [SavedConnection]
        let activeID: String?
    }

    private let metadata: any ConnectionMetadataStorage
    private let credentials: any SessionStorage
    private let now: () -> Date
    private var snapshot: Snapshot

    var connections: [SavedConnection] { snapshot.connections }
    var activeConnectionID: String? { snapshot.activeID }
    var activeConnection: SavedConnection? { connections.first { $0.id == activeConnectionID } }

    init(metadata: any ConnectionMetadataStorage = FileConnectionMetadataStorage(),
         credentials: any SessionStorage = KeychainStore(), now: @escaping () -> Date = Date.init) throws {
        self.metadata = metadata
        self.credentials = credentials
        self.now = now
        let primary = try metadata.read(key: Self.primaryKey)
        let backup = try metadata.read(key: Self.backupKey)
        let valid = [primary, backup].compactMap { $0 }.compactMap(Self.decode)
        guard let latest = valid.max(by: { $0.revision < $1.revision }) else {
            guard primary == nil && backup == nil else { throw ConnectionStoreError.corruptMetadata }
            snapshot = Snapshot(version: 1, revision: 0, connections: [], activeID: nil)
            return
        }
        snapshot = latest
    }

    func add(_ connection: SavedConnection, credential: String) throws {
        guard !connections.contains(where: { $0.id == connection.id }) else { throw ConnectionStoreError.duplicateConnection }
        try Self.validate(connection)
        try writeCredential(credential, id: connection.id)
        try commit(connections + [connection], activeID: activeConnectionID ?? connection.id)
    }

    func update(_ connection: SavedConnection) throws {
        guard let index = connections.firstIndex(where: { $0.id == connection.id }) else { throw ConnectionStoreError.connectionNotFound }
        try Self.validate(connection)
        var updated = connections
        updated[index] = connection
        try commit(updated, activeID: activeConnectionID)
    }

    func select(id: String) throws {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { throw ConnectionStoreError.connectionNotFound }
        var updated = connections
        updated[index].lastUsedAt = now()
        try commit(updated, activeID: id)
    }

    func delete(id: String) throws {
        guard connections.contains(where: { $0.id == id }) else { throw ConnectionStoreError.connectionNotFound }
        let remaining = connections.filter { $0.id != id }
        let nextActive = activeConnectionID == id ? remaining.first?.id : activeConnectionID
        try commit(remaining, activeID: nextActive)
        credentials.delete(account: Self.credentialAccount(id))
    }

    func credential(for id: String) -> String? {
        guard connections.contains(where: { $0.id == id }) else { return nil }
        return credentials.read(account: Self.credentialAccount(id))
    }

    func replaceCredential(_ value: String, for id: String) throws {
        guard connections.contains(where: { $0.id == id }) else { throw ConnectionStoreError.connectionNotFound }
        try writeCredential(value, id: id)
    }

    func clearSiloCredential() {
        credentials.delete(account: Self.credentialAccount(Self.legacyConnectionID))
    }

    /// Copy and verify the secret first. Metadata is committed second. Only then
    /// can the old account be removed. Repeating any interrupted step is safe.
    func migrateLegacySessionIfNeeded() throws {
        guard let legacy = credentials.read(account: "session") else { return }
        guard let session = try? JSONDecoder().decode(SiloSessionCredential.self, from: Data(legacy.utf8)),
              !session.token.isEmpty, !session.userID.isEmpty,
              Self.validURL(session.serverURL) else { throw ConnectionStoreError.invalidLegacySession }
        // A later login may have written a newer per-connection token while a
        // failed Keychain delete left the legacy item behind. Keep the new one.
        if let current = credential(for: Self.legacyConnectionID), current != legacy,
           activeSiloSession() != nil {
            credentials.delete(account: "session")
            return
        }
        try saveSiloSession(legacy, decoded: session)
        guard credential(for: Self.legacyConnectionID) == legacy,
              activeConnectionID == Self.legacyConnectionID,
              activeConnection?.serverURL == session.serverURL,
              activeConnection?.userID == session.userID else { throw ConnectionStoreError.credentialVerificationFailed }
        credentials.delete(account: "session")
    }

    func saveSiloSession(_ value: String) throws {
        guard let session = try? JSONDecoder().decode(SiloSessionCredential.self, from: Data(value.utf8)),
              !session.token.isEmpty, !session.userID.isEmpty,
              Self.validURL(session.serverURL) else { throw ConnectionStoreError.invalidLegacySession }
        try saveSiloSession(value, decoded: session)
    }

    func activeSiloSession() -> SiloSessionCredential? {
        guard let activeConnection, activeConnection.provider == .silo,
              let value = credential(for: activeConnection.id),
              let session = try? JSONDecoder().decode(SiloSessionCredential.self, from: Data(value.utf8)),
              session.serverURL == activeConnection.serverURL,
              session.userID == activeConnection.userID else { return nil }
        return session
    }

    /// Raw verified Keychain value for the active Silo adapter. The adapter
    /// alone interprets this credential after migration.
    func activeSiloCredential() -> String? {
        guard activeSiloSession() != nil, let activeConnectionID else { return nil }
        return credential(for: activeConnectionID)
    }

    private func saveSiloSession(_ value: String, decoded session: SiloSessionCredential) throws {
        let id = Self.legacyConnectionID
        let existing = connections.first { $0.id == id }
        let connection = SavedConnection(id: id, provider: .silo,
                                         displayName: existing?.displayName ?? "Silo",
                                         serverURL: session.serverURL,
                                         serverID: existing?.serverURL == session.serverURL ? existing?.serverID : nil,
                                         userID: session.userID,
                                         lastUsedAt: now())
        try writeCredential(value, id: id)
        var updated = connections.filter { $0.id != id }
        updated.append(connection)
        try commit(updated, activeID: id)
    }

    private func writeCredential(_ value: String, id: String) throws {
        let account = Self.credentialAccount(id)
        try credentials.save(value, account: account)
        guard credentials.read(account: account) == value else { throw ConnectionStoreError.credentialVerificationFailed }
    }

    private func commit(_ connections: [SavedConnection], activeID: String?) throws {
        let next = Snapshot(version: 1, revision: snapshot.revision + 1,
                            connections: connections, activeID: activeID)
        guard Self.isValid(next) else { throw ConnectionStoreError.invalidConnection }
        let data = try JSONEncoder().encode(next)
        try metadata.write(data, key: Self.backupKey)
        guard try metadata.read(key: Self.backupKey) == data else { throw ConnectionStoreError.metadataVerificationFailed }
        try metadata.write(data, key: Self.primaryKey)
        guard try metadata.read(key: Self.primaryKey) == data else { throw ConnectionStoreError.metadataVerificationFailed }
        snapshot = next
    }

    private static func decode(_ data: Data) -> Snapshot? {
        guard let decoded = try? JSONDecoder().decode(Snapshot.self, from: data), isValid(decoded) else { return nil }
        return decoded
    }

    private static func isValid(_ snapshot: Snapshot) -> Bool {
        guard snapshot.version == 1,
              Set(snapshot.connections.map(\.id)).count == snapshot.connections.count,
              snapshot.connections.allSatisfy({ (try? validate($0)) != nil }) else { return false }
        if snapshot.connections.isEmpty { return snapshot.activeID == nil }
        return snapshot.activeID.map { id in snapshot.connections.contains { $0.id == id } } ?? false
    }

    private static func validate(_ connection: SavedConnection) throws {
        guard !connection.id.isEmpty, !connection.displayName.isEmpty,
              validURL(connection.serverURL) else { throw ConnectionStoreError.invalidConnection }
    }

    private static func validURL(_ value: String) -> Bool {
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"), url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return false }
        return true
    }

    private static func credentialAccount(_ id: String) -> String { "connection.\(id).credential" }
}
