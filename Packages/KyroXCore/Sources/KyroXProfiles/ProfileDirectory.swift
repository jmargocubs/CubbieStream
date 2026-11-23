import Foundation
import KyroFoundation
import KyroIdentity

/// One local Kyro X profile as the app presents it. Profiles never depend on a media server.
public struct ProfileSummary: Sendable, Equatable, Identifiable {
  public let id: KyroProfileID
  public let name: String
  public let isChild: Bool
  public let avatar: String?
  public let hasPIN: Bool
  public init(id: KyroProfileID, name: String, isChild: Bool, avatar: String?, hasPIN: Bool) {
    self.id = id
    self.name = name
    self.isChild = isChild
    self.avatar = avatar
    self.hasPIN = hasPIN
  }
}

public enum ProfileValidationError: Error, Equatable, Sendable {
  case emptyName, nameTooLong, duplicateName, invalidPIN
}

/// Input rules applied before anything reaches storage. Kyro Labs passed raw input to the
/// identity store and surfaced a generic storage error; Kyro X rejects bad input up front.
public enum ProfileValidation {
  public static let maximumNameLength = 30
  public static let pinLengths = 4...8

  /// Returns the trimmed name and the PIN to store (nil when no PIN was entered).
  public static func validate(name: String, pin: String?) throws -> (name: String, pin: String?) {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw ProfileValidationError.emptyName }
    guard trimmed.count <= maximumNameLength else { throw ProfileValidationError.nameTooLong }
    let pin = pin?.trimmingCharacters(in: .whitespaces)
    guard let pin, !pin.isEmpty else { return (trimmed, nil) }
    guard pinLengths.contains(pin.count), pin.allSatisfy({ $0.isASCII && $0.isNumber }) else {
      throw ProfileValidationError.invalidPIN
    }
    return (trimmed, pin)
  }
}

/// The device's household: its profiles, PINs, provider account records and profile links.
///
/// Kyro Labs kept the household ID only in UserDefaults; losing that key silently started an
/// empty household beside the old one. Here the household ID and the active profile live in the
/// same SQLite database as the profiles, so they are restored together or not at all.
public actor ProfileDirectory {
  private struct HouseholdRecord: Codable, Sendable { let id: HouseholdID }
  private struct ActiveRecord: Codable, Sendable { let profile: KyroProfileID? }
  private static let householdKey = "kyrox:household:v1"
  private static let activeKey = "kyrox:active-profile:v1"

  public let household: HouseholdID
  private let database: SQLiteDatabase
  private let identity: IdentityStore

  public init(database: SQLiteDatabase) async throws {
    let household = try await database.transaction { db -> HouseholdID in
      if let existing = try db.load(HouseholdRecord.self, key: Self.householdKey) { return existing.id }
      let created = HouseholdRecord(id: HouseholdID())
      try db.save(created, key: Self.householdKey)
      return created.id
    }
    self.database = database
    self.household = household
    identity = IdentityStore(database: database, household: household)
  }

  public static func open(at url: URL) async throws -> ProfileDirectory {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    return try await ProfileDirectory(database: SQLiteDatabase(path: url))
  }

  public func profiles() async throws -> [ProfileSummary] {
    var result: [ProfileSummary] = []
    for profile in try await identity.profiles() {
      result.append(try await summary(profile))
    }
    return result
  }

  /// Creates and returns exactly the new profile (Labs returned `profiles().first`).
  /// A PIN failure removes the half-created profile so no unprotected profile is left behind.
  public func create(name: String, isChild: Bool, avatar: String?, pin: String?) async throws
    -> ProfileSummary
  {
    let input = try ProfileValidation.validate(name: name, pin: pin)
    let existing = try await identity.profiles()
    guard !existing.contains(where: { $0.name.caseInsensitiveCompare(input.name) == .orderedSame })
    else { throw ProfileValidationError.duplicateName }
    let profile = KyroProfile(name: input.name, kind: isChild ? .kids : .standard, avatarEmoji: avatar)
    try await identity.create(profile)
    if let pin = input.pin {
      do { try await identity.setPIN(pin, for: profile.id) } catch {
        try? await identity.delete(profile.id)
        throw error
      }
    }
    return ProfileSummary(
      id: profile.id, name: profile.name, isChild: isChild, avatar: avatar, hasPIN: input.pin != nil)
  }

  /// `newPIN == nil` keeps the PIN; an empty string removes it.
  public func edit(
    _ id: KyroProfileID, name: String, isChild: Bool, avatar: String?, currentPIN: String?,
    newPIN: String?
  ) async throws {
    let input = try ProfileValidation.validate(name: name, pin: newPIN?.isEmpty == true ? nil : newPIN)
    try await identity.edit(
      id, name: input.name, kind: isChild ? .kids : .standard, avatarEmoji: avatar,
      currentPIN: currentPIN, newPIN: newPIN?.isEmpty == true ? "" : input.pin)
  }

  public func delete(_ id: KyroProfileID) async throws {
    try await identity.delete(id)
    if try await activeProfileID() == id { try await setActiveProfile(nil) }
  }

  public func verifyPIN(_ pin: String, for id: KyroProfileID) async throws -> Bool {
    try await identity.verifyPIN(pin, for: id)
  }

  public func activeProfileID() async throws -> KyroProfileID? {
    guard let id = try await database.load(ActiveRecord.self, key: Self.activeKey)?.profile else {
      return nil
    }
    // A deleted profile is never restored as active.
    return try await identity.profiles().contains(where: { $0.id == id }) ? id : nil
  }

  public func setActiveProfile(_ id: KyroProfileID?) async throws {
    if let id {
      guard try await identity.profiles().contains(where: { $0.id == id }) else {
        throw IdentityStore.IdentityError.missing
      }
    }
    try await database.transaction { db in try db.save(ActiveRecord(profile: id), key: Self.activeKey) }
  }

  // MARK: Provider connections

  /// Records a saved server connection so profiles can link to it. Secrets never come here.
  public func registerConnection(
    _ account: ProviderAccountID, provider: String, label: String, endpoint: String?
  ) async throws {
    guard try await !identity.accounts().contains(where: { $0.id == account }) else { return }
    try await identity.register(
      ProviderAccount(id: account, provider: provider, label: label, endpoint: endpoint))
  }

  /// Links a profile to the remote user it signed in as on one connection.
  public func link(
    profile: KyroProfileID, account: ProviderAccountID, provider: String, remoteUserID: String
  ) async throws {
    try await identity.link(
      ProviderUserLink(profile: profile, account: account, provider: provider,
                       remoteUserID: remoteUserID))
  }

  public func links(for profile: KyroProfileID) async throws -> [ProviderUserLink] {
    try await identity.links(for: profile)
  }

  /// Removing a connection removes its links. Profiles and PINs are never touched.
  public func removeConnection(_ account: ProviderAccountID) async throws {
    guard try await identity.accounts().contains(where: { $0.id == account }) else { return }
    try await identity.removeAccount(account)
  }

  private func summary(_ profile: KyroProfile) async throws -> ProfileSummary {
    ProfileSummary(
      id: profile.id, name: profile.name, isChild: profile.kind == .kids,
      avatar: profile.avatarEmoji, hasPIN: try await identity.hasPIN(for: profile.id))
  }
}
