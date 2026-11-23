# KyroXCore provenance

Vendored from `jmargocubs/Kyro`, path `Packages/KyroMediaCore`, commit
`065c375102ccdaa001171752494bf3abc1e98b06` (tag `kyro-labs-ios-v1.0.117-build117-rc1`).
KyroMediaCore is Kyro-original code (not present in upstream Silo-Server/silo-apple), authored
in the Kyro repository by the project owner. It contains no Silo-original source.

Changes in Kyro X:
- Package renamed to `KyroXCore`.
- Not vendored: `KyroSources`, `KyroSourceJellyfin`, `KyroSourceXtream`,
  `KyroProviders/JellyfinProviderAdapter.swift` and their tests. Kyro X keeps a single
  Jellyfin-protocol client in the app (`JellyfinAPIClient`), which already serves the full
  browsing and playback surface. The donor client's MediaBrowser authorization format was
  ported into that client instead of keeping two Jellyfin implementations.
- `KyroMediaCoreTests/CoreTests.testFixtureParsers` removed (it exercised the dropped parsers).
- Added `KyroXProfiles` (local household/profile directory) and its tests.

Third-party code: `Sources/CArgon2` (Argon2 reference implementation, see its LICENSE and
PROVENANCE.md); `swift-crypto` 3.15.1 (Apache-2.0) via SwiftPM.
