// swift-tools-version: 6.0
import PackageDescription

// KyroXCore is vendored from jmargocubs/Kyro `Packages/KyroMediaCore` at
// 065c375102ccdaa001171752494bf3abc1e98b06 (Kyro-original code). See PROVENANCE.md.
// The donor's network source clients (KyroSources, KyroSourceJellyfin, KyroSourceXtream)
// are intentionally not vendored: Kyro X keeps one Jellyfin-protocol client in the app.
let modules = [
  "KyroFoundation", "KyroCredentials", "KyroIdentity", "KyroLedger", "KyroCatalog",
  "KyroMatching", "KyroPlayback", "KyroCapabilities", "KyroProviders", "KyroXProfiles",
  "KyroFeatureData",
]

let package = Package(
  name: "KyroXCore",
  platforms: [.iOS(.v18), .tvOS("26.0"), .macOS("26.0")],
  products: modules.map { .library(name: $0, targets: [$0]) },
  dependencies: [
    .package(url: "https://github.com/apple/swift-crypto", exact: "3.15.1")
  ],
  targets: [
    .systemLibrary(name: "CSQLite", pkgConfig: "sqlite3", providers: [.apt(["libsqlite3-dev"])]),
    .target(
      name: "CArgon2", exclude: ["LICENSE", "PROVENANCE.md"],
      cSettings: [.headerSearchPath("src"), .define("ARGON2_NO_THREADS")]),
    .target(name: "KyroFoundation", dependencies: ["CSQLite"]),
    .target(
      name: "KyroCredentials",
      dependencies: ["CArgon2", .product(name: "Crypto", package: "swift-crypto")]),
    .target(name: "KyroIdentity", dependencies: ["KyroFoundation", "KyroCredentials"]),
    .target(name: "KyroLedger", dependencies: ["KyroFoundation"]),
    .target(name: "KyroCatalog", dependencies: ["KyroFoundation"]),
    .target(name: "KyroMatching", dependencies: ["KyroCatalog"]),
    .target(name: "KyroPlayback", dependencies: ["KyroFoundation"]),
    .target(name: "KyroCapabilities", dependencies: ["KyroFoundation"]),
    .target(
      name: "KyroProviders",
      dependencies: [
        "KyroFoundation", "KyroCatalog", "KyroCapabilities", "KyroIdentity",
        .product(name: "Crypto", package: "swift-crypto"),
      ]),
    .target(
      name: "KyroXProfiles",
      dependencies: ["KyroFoundation", "KyroIdentity", "KyroCredentials"]),
    .target(name: "KyroFeatureData"),
    .testTarget(
      name: "KyroMediaCoreTests",
      dependencies: [
        "CArgon2", "KyroCredentials", "KyroFoundation", "KyroIdentity", "KyroLedger", "KyroCatalog",
        "KyroMatching", "KyroPlayback", "KyroCapabilities",
      ]),
  ]
    + modules.map { module in
      var dependencies: [Target.Dependency] = [.target(name: module)]
      if module != "KyroFoundation" { dependencies.append("KyroFoundation") }
      if module == "KyroMatching" { dependencies.append("KyroCatalog") }
      if module == "KyroProviders" { dependencies.append(contentsOf: ["KyroIdentity", "KyroCredentials"]) }
      if module == "KyroXProfiles" { dependencies.append(contentsOf: ["KyroIdentity", "KyroCredentials"]) }
      if module == "KyroCredentials" {
        dependencies.append(.product(name: "Crypto", package: "swift-crypto"))
      }
      return .testTarget(name: module + "Tests", dependencies: dependencies)
    },
  swiftLanguageModes: [.v6]
)
