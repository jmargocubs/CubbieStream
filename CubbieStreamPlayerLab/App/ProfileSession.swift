import Foundation
import Observation
import KyroFoundation
import KyroIdentity
import KyroXProfiles

/// HayReel's local household. Profiles live on the device and never depend on a media server:
/// the app is usable with a profile and no server at all.
@MainActor
@Observable
final class ProfileSession {
    enum Phase: Equatable {
        case loading
        /// No profile exists yet: first-run setup creates one.
        case needsFirstProfile
        /// Profiles exist but none is selected (or the selected one needs its PIN).
        case choosingProfile
        case ready
        case storageUnavailable(String)
    }

    private(set) var phase: Phase = .loading
    private(set) var profiles: [ProfileSummary] = []
    private(set) var activeProfile: ProfileSummary?
    private(set) var errorMessage: String?
    @ObservationIgnored private var directory: ProfileDirectory?
    @ObservationIgnored private let databaseURL: URL?

    init(databaseURL: URL? = nil) { self.databaseURL = databaseURL }

    static var defaultDatabaseURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KyroX", isDirectory: true)
            .appendingPathComponent("identity.sqlite")
    }

    func load() async {
        do {
            let directory: ProfileDirectory
            if let existing = self.directory {
                directory = existing
            } else {
                directory = try await ProfileDirectory.open(at: databaseURL ?? Self.defaultDatabaseURL)
                self.directory = directory
            }
            profiles = try await directory.profiles()
            // A PIN-protected profile is never resumed silently on launch.
            if let id = try await directory.activeProfileID(),
               let profile = profiles.first(where: { $0.id == id }), !profile.hasPIN {
                activeProfile = profile
            } else {
                activeProfile = nil
            }
            phase = profiles.isEmpty ? .needsFirstProfile : (activeProfile == nil ? .choosingProfile : .ready)
        } catch {
            phase = .storageUnavailable("HayReel could not open its profile storage on this device.")
        }
    }

    /// Creates a profile and makes it active. Returns false and sets `errorMessage` on failure.
    @discardableResult
    func create(name: String, isChild: Bool, avatar: String?, pin: String?) async -> Bool {
        guard let directory else { return false }
        errorMessage = nil
        do {
            let profile = try await directory.create(name: name, isChild: isChild, avatar: avatar, pin: pin)
            try await directory.setActiveProfile(profile.id)
            profiles = try await directory.profiles()
            activeProfile = profile
            phase = .ready
            return true
        } catch {
            errorMessage = Self.message(for: error)
            return false
        }
    }

    /// Selects a profile, verifying its PIN when it has one.
    @discardableResult
    func select(_ profile: ProfileSummary, pin: String? = nil) async -> Bool {
        guard let directory else { return false }
        errorMessage = nil
        do {
            if profile.hasPIN {
                guard let pin, try await directory.verifyPIN(pin, for: profile.id) else {
                    errorMessage = "Incorrect PIN. After five wrong attempts, wait a minute and try again."
                    return false
                }
            }
            try await directory.setActiveProfile(profile.id)
            activeProfile = profile
            phase = .ready
            return true
        } catch {
            errorMessage = Self.message(for: error)
            return false
        }
    }

    func switchProfile() {
        activeProfile = nil
        errorMessage = nil
        phase = profiles.isEmpty ? .needsFirstProfile : .choosingProfile
    }

    func edit(_ profile: ProfileSummary, name: String, isChild: Bool, avatar: String?,
              currentPIN: String?, newPIN: String?) async -> Bool {
        guard let directory else { return false }
        errorMessage = nil
        do {
            try await directory.edit(profile.id, name: name, isChild: isChild, avatar: avatar,
                                     currentPIN: currentPIN, newPIN: newPIN)
            profiles = try await directory.profiles()
            if activeProfile?.id == profile.id { activeProfile = profiles.first { $0.id == profile.id } }
            return true
        } catch {
            errorMessage = Self.message(for: error)
            return false
        }
    }

    func delete(_ profile: ProfileSummary) async {
        guard let directory else { return }
        do {
            try await directory.delete(profile.id)
            profiles = try await directory.profiles()
            if activeProfile?.id == profile.id { activeProfile = nil }
            phase = profiles.isEmpty ? .needsFirstProfile : (activeProfile == nil ? .choosingProfile : .ready)
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    // MARK: Provider links

    /// Records which remote user the active profile signed in as on a saved connection.
    func linkActiveProfile(to connection: SavedConnection, remoteUserID: String) async {
        guard let directory, let profile = activeProfile else { return }
        let account = Self.accountID(for: connection.id)
        do {
            try await directory.registerConnection(account, provider: connection.provider.rawValue,
                                                   label: connection.displayName, endpoint: connection.serverURL)
            try await directory.link(profile: profile.id, account: account,
                                     provider: connection.provider.rawValue, remoteUserID: remoteUserID)
        } catch {
            // A link is informational in this milestone; sign-in already succeeded.
        }
    }

    func forgetConnection(_ connectionID: String) async {
        try? await directory?.removeConnection(Self.accountID(for: connectionID))
    }

    func linkedConnectionIDs(for profile: ProfileSummary, among connections: [SavedConnection]) async -> Set<String> {
        guard let links = try? await directory?.links(for: profile.id) else { return [] }
        let accounts = Set(links.map(\.account))
        return Set(connections.filter { accounts.contains(Self.accountID(for: $0.id)) }.map(\.id))
    }

    /// A stable provider-account ID for a saved connection. Connection IDs are UUIDs; the legacy
    /// Silo connection ID is not, so it is hashed into a deterministic UUID instead.
    nonisolated static func accountID(for connectionID: String) -> ProviderAccountID {
        if let uuid = UUID(uuidString: connectionID) { return ProviderAccountID(rawValue: uuid) }
        var hasher = StableUUID()
        return ProviderAccountID(rawValue: hasher.uuid(for: "kyrox:connection:\(connectionID)"))
    }

    nonisolated static func message(for error: Error) -> String {
        switch error as? ProfileValidationError {
        case .emptyName: return "Enter a name for this profile."
        case .nameTooLong: return "Use \(ProfileValidation.maximumNameLength) characters or fewer."
        case .duplicateName: return "A profile with this name already exists."
        case .invalidPIN: return "A PIN is 4 to 8 digits."
        case nil: return "This profile could not be saved. Try again."
        }
    }
}

/// Deterministic name-based UUID (FNV-1a, 128-bit) for non-UUID connection IDs. Not security-relevant.
private struct StableUUID {
    mutating func uuid(for text: String) -> UUID {
        var a: UInt64 = 0xcbf2_9ce4_8422_2325
        var b: UInt64 = 0x8422_2325_cbf2_9ce4
        for byte in text.utf8 {
            a = (a ^ UInt64(byte)) &* 0x0000_0100_0000_01B3
            b = (b ^ UInt64(byte)) &* 0x0000_0100_0000_01B3 &+ 1
        }
        var bytes = withUnsafeBytes(of: a.bigEndian, Array.init) + withUnsafeBytes(of: b.bigEndian, Array.init)
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
