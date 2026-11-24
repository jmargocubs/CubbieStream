import Foundation

private final class MemoryMetadata: ConnectionMetadataStorage {
    var values: [String: Data] = [:]
    var rejectKey: String?
    func read(key: String) throws -> Data? { values[key] }
    func write(_ data: Data, key: String) throws {
        if rejectKey == key { throw ConnectionStoreError.metadataVerificationFailed }
        values[key] = data
    }
}

private final class MemoryCredentials: SessionStorage {
    var values: [String: String] = [:]
    var rejectAccount: String?
    var retainLegacyOnDelete = false
    func save(_ value: String, account: String) throws {
        if rejectAccount == account { throw ConnectionStoreError.credentialVerificationFailed }
        values[account] = value
    }
    func read(account: String) -> String? { values[account] }
    func delete(account: String) {
        if retainLegacyOnDelete && account == "session" { return }
        values.removeValue(forKey: account)
    }
}

@main
struct ConnectionStoreTests {
    static func main() throws {
        precondition(MediaServerProvider.silo.newConnectionUsesNativeAPI)
        precondition(!MediaServerProvider.jellyfin.newConnectionUsesNativeAPI)
        precondition(!MediaServerProvider.emby.newConnectionUsesNativeAPI)
        let metadata = MemoryMetadata()
        let credentials = MemoryCredentials()
        let date = Date(timeIntervalSince1970: 1_000)
        let legacy = """
        {"serverURL":"https://fixture.invalid/custom/","token":"test-secret-1",\
        "userID":"user-1","userName":"Original User"}
        """
        credentials.values["session"] = legacy
        let store = try ConnectionStore(metadata: metadata, credentials: credentials, now: { date })
        try store.migrateLegacySessionIfNeeded()
        precondition(credentials.read(account: "session") == nil)
        precondition(store.activeConnectionID == ConnectionStore.legacyConnectionID)
        precondition(store.connections.count == 1)
        precondition(store.activeConnection?.serverURL == "https://fixture.invalid/custom/")
        precondition(store.activeConnection?.userID == "user-1")
        precondition(store.activeSiloSession()?.token == "test-secret-1")
        precondition(store.activeSiloSession()?.userName == "Original User")
        precondition(store.credential(for: ConnectionStore.legacyConnectionID) == legacy,
                     "Migration must preserve the exact legacy JSON")
        precondition(store.activeSiloCredential() == legacy,
                     "The adapter must receive the exact migrated Keychain value")
        precondition(!String(decoding: metadata.values[ConnectionStore.primaryKey]!, as: UTF8.self).contains("test-secret-1"))
        let restored = try ConnectionStore(metadata: metadata, credentials: credentials, now: { date })
        precondition(restored.activeSiloSession()?.token == "test-secret-1")
        try restored.migrateLegacySessionIfNeeded()
        precondition(restored.connections.count == 1, "Migration must be idempotent")

        let second = SavedConnection(id: "second", provider: .jellyfin, displayName: "Second",
                                     serverURL: "https://other.example.test", serverID: "server-2",
                                     userID: "user-2", lastUsedAt: date)
        try restored.add(second, credential: "test-secret-2")
        precondition(restored.activeConnectionID == ConnectionStore.legacyConnectionID)
        try restored.select(id: "second")
        precondition(restored.activeConnectionID == "second")
        precondition(restored.activeSiloCredential() == nil,
                     "An inactive Silo credential must not be exposed as the active session")
        precondition(restored.activeConnection?.lastUsedAt == date)
        var renamed = second
        renamed.displayName = "Renamed"
        try restored.update(renamed)
        precondition(restored.activeConnection?.displayName == "Renamed")
        try restored.delete(id: "second")
        precondition(restored.activeConnectionID == ConnectionStore.legacyConnectionID)
        precondition(credentials.read(account: "connection.second.credential") == nil)

        // A bad primary copy recovers from the verified backup without touching secrets.
        metadata.values[ConnectionStore.primaryKey] = Data("broken".utf8)
        let recovered = try ConnectionStore(metadata: metadata, credentials: credentials)
        precondition(recovered.activeSiloSession()?.token == "test-secret-1")
        metadata.values[ConnectionStore.backupKey] = Data("broken too".utf8)
        do {
            _ = try ConnectionStore(metadata: metadata, credentials: credentials)
            fatalError("Expected corrupt metadata error")
        } catch ConnectionStoreError.corruptMetadata { }
        precondition(credentials.read(account: "connection.legacy-silo.credential") == legacy,
                     "Corrupt metadata must not delete credentials")

        // A failed metadata commit must leave the working legacy account intact.
        let interruptedMetadata = MemoryMetadata()
        interruptedMetadata.rejectKey = ConnectionStore.primaryKey
        let interruptedCredentials = MemoryCredentials()
        interruptedCredentials.values["session"] = legacy
        let interrupted = try ConnectionStore(metadata: interruptedMetadata, credentials: interruptedCredentials)
        do {
            try interrupted.migrateLegacySessionIfNeeded()
            fatalError("Expected interrupted commit")
        } catch ConnectionStoreError.metadataVerificationFailed { }
        precondition(interruptedCredentials.read(account: "session") == legacy)
        interruptedMetadata.rejectKey = nil
        let retry = try ConnectionStore(metadata: interruptedMetadata, credentials: interruptedCredentials)
        try retry.migrateLegacySessionIfNeeded()
        precondition(retry.activeSiloSession()?.token == "test-secret-1")
        precondition(interruptedCredentials.read(account: "session") == nil)

        let failedCredentials = MemoryCredentials()
        failedCredentials.values["session"] = legacy
        failedCredentials.rejectAccount = "connection.legacy-silo.credential"
        let failed = try ConnectionStore(metadata: MemoryMetadata(), credentials: failedCredentials)
        do {
            try failed.migrateLegacySessionIfNeeded()
            fatalError("Expected credential write failure")
        } catch ConnectionStoreError.credentialVerificationFailed { }
        precondition(failedCredentials.read(account: "session") == legacy)

        let unsafeCredentials = MemoryCredentials()
        let unsafeLegacy = legacy.replacingOccurrences(of: "https://fixture.invalid/custom/",
                                                       with: "https://fixture.invalid/custom/?api_key=secret")
        unsafeCredentials.values["session"] = unsafeLegacy
        let unsafeStore = try ConnectionStore(metadata: MemoryMetadata(), credentials: unsafeCredentials)
        do {
            try unsafeStore.migrateLegacySessionIfNeeded()
            fatalError("Expected unsafe URL rejection")
        } catch ConnectionStoreError.invalidLegacySession { }
        precondition(unsafeCredentials.read(account: "session") == unsafeLegacy)

        let retainedCredentials = MemoryCredentials()
        retainedCredentials.retainLegacyOnDelete = true
        retainedCredentials.values["session"] = legacy
        let retainedMetadata = MemoryMetadata()
        let retained = try ConnectionStore(metadata: retainedMetadata, credentials: retainedCredentials)
        try retained.migrateLegacySessionIfNeeded()
        let newerSession = legacy.replacingOccurrences(of: "test-secret-1", with: "test-secret-new")
        try retained.saveSiloSession(newerSession)
        let restarted = try ConnectionStore(metadata: retainedMetadata, credentials: retainedCredentials)
        try restarted.migrateLegacySessionIfNeeded()
        precondition(restarted.activeSiloSession()?.token == "test-secret-new",
                     "A stale legacy item must not overwrite a newer login")

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kyro-connections-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = FileConnectionMetadataStorage(directory: directory)
        let fileCredentials = MemoryCredentials()
        let fileStore = try ConnectionStore(metadata: files, credentials: fileCredentials)
        try fileStore.add(second, credential: "test-secret-2")
        let fileRestore = try ConnectionStore(metadata: files, credentials: fileCredentials)
        precondition(fileRestore.activeConnectionID == "second")
        try Data("broken".utf8).write(to: directory.appendingPathComponent(ConnectionStore.primaryKey), options: .atomic)
        let fileRecovery = try ConnectionStore(metadata: files, credentials: fileCredentials)
        precondition(fileRecovery.activeConnectionID == "second")
        print("Connection store tests passed")
    }
}
