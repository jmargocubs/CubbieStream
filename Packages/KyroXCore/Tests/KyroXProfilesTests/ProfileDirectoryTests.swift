import Foundation
import KyroFoundation
import KyroIdentity
import KyroXProfiles
import XCTest

final class ProfileDirectoryTests: XCTestCase {
  private func tempURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("kyrox-\(UUID().uuidString)/identity.sqlite")
  }

  func testFirstLaunchHasNoProfilesAndNoActiveProfile() async throws {
    let directory = try await ProfileDirectory.open(at: tempURL())
    let profiles = try await directory.profiles()
    let active = try await directory.activeProfileID()
    XCTAssertTrue(profiles.isEmpty)
    XCTAssertNil(active)
  }

  func testCreateReturnsTheCreatedProfileNotTheFirst() async throws {
    let directory = try await ProfileDirectory.open(at: tempURL())
    _ = try await directory.create(name: "Home", isChild: false, avatar: "🏠", pin: nil)
    let second = try await directory.create(name: "  Jon  ", isChild: false, avatar: "🎬", pin: "2468")
    XCTAssertEqual(second.name, "Jon")
    XCTAssertTrue(second.hasPIN)
    let all = try await directory.profiles()
    XCTAssertEqual(all.map(\.name), ["Home", "Jon"])
  }

  func testValidationRejectsBadInputBeforeStorage() async throws {
    let directory = try await ProfileDirectory.open(at: tempURL())
    for (name, pin, expected) in [
      ("   ", nil, ProfileValidationError.emptyName),
      (String(repeating: "a", count: 31), nil, .nameTooLong),
      ("Kid", "12", .invalidPIN), ("Kid", "12ab", .invalidPIN), ("Kid", "123456789", .invalidPIN),
    ] as [(String, String?, ProfileValidationError)] {
      do {
        _ = try await directory.create(name: name, isChild: true, avatar: nil, pin: pin)
        XCTFail("Expected \(expected)")
      } catch let error as ProfileValidationError { XCTAssertEqual(error, expected) }
    }
    _ = try await directory.create(name: "Kid", isChild: true, avatar: nil, pin: nil)
    do {
      _ = try await directory.create(name: "kid", isChild: false, avatar: nil, pin: nil)
      XCTFail("Duplicate names must be rejected")
    } catch let error as ProfileValidationError { XCTAssertEqual(error, .duplicateName) }
    let count = try await directory.profiles().count
    XCTAssertEqual(count, 1)
  }

  func testHouseholdProfilesAndActiveProfileSurviveReopen() async throws {
    let url = tempURL()
    var household: HouseholdID
    var created: KyroProfileID
    do {
      let directory = try await ProfileDirectory.open(at: url)
      household = await directory.household
      created = try await directory.create(name: "Jon", isChild: false, avatar: nil, pin: "1357").id
      try await directory.setActiveProfile(created)
    }
    let reopened = try await ProfileDirectory.open(at: url)
    let reopenedHousehold = await reopened.household
    XCTAssertEqual(reopenedHousehold, household)
    let active = try await reopened.activeProfileID()
    XCTAssertEqual(active, created)
    let verified = try await reopened.verifyPIN("1357", for: created)
    let rejected = try await reopened.verifyPIN("0000", for: created)
    XCTAssertTrue(verified)
    XCTAssertFalse(rejected)
  }

  func testDeletingActiveProfileClearsSelectionAndConnectionsNeverDeleteProfiles() async throws {
    let directory = try await ProfileDirectory.open(at: tempURL())
    let jon = try await directory.create(name: "Jon", isChild: false, avatar: nil, pin: nil)
    let account = ProviderAccountID()
    try await directory.registerConnection(account, provider: "jellyfin", label: "Home Jellyfin",
                                           endpoint: "https://media.example.test/jellyfin")
    try await directory.registerConnection(account, provider: "jellyfin", label: "dup", endpoint: nil)
    try await directory.link(profile: jon.id, account: account, provider: "jellyfin", remoteUserID: "u1")
    var links = try await directory.links(for: jon.id)
    XCTAssertEqual(links.map(\.remoteUserID), ["u1"])
    try await directory.removeConnection(account)
    links = try await directory.links(for: jon.id)
    XCTAssertTrue(links.isEmpty)
    var profiles = try await directory.profiles()
    XCTAssertEqual(profiles.count, 1)
    try await directory.setActiveProfile(jon.id)
    try await directory.delete(jon.id)
    profiles = try await directory.profiles()
    let active = try await directory.activeProfileID()
    XCTAssertTrue(profiles.isEmpty)
    XCTAssertNil(active)
  }
}
