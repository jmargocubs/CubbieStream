# HayReel build-input provenance

## Upstream engine migration (2027-01-01)

The inventory below records the **pre-migration** baseline. Both app projects
now select [`superuser404notfound/AetherEngine` 8.0.0](https://github.com/superuser404notfound/AetherEngine/releases/tag/8.0.0)
at `ce54e63fe1f8ac9b57044c18e47682ed03d74140`, not the modified fork. The tag's
manifest supports iOS and tvOS 17.4+. Its public HLS bypass, `videoRoute`, playback
backend and software/native PiP APIs remain available; no separate player or
downstream engine patches are added. Default traits remain off, so optional
object-audio and Dolby Vision trait features are not claimed. 8.0.0 adds FFmpeg
software VVC and updates its video, audio and subtitle stack; the codec list is
not evidence of playback on a particular device or a performance result.

- [FFmpegBuild-SPM 4.5.0](https://github.com/superuser404notfound/FFmpegBuild-SPM/tree/804de5f59c7eb51a49aeb2e1188919974cbc7b05)
  replaces FFmpegBuild 3.12.1 as the binary package. It supplies LGPL dynamic
  FFmpeg n9.1 with the accompanying dav1d, zimg, and trimmed libzvbi. Its pinned
  `BUILD-INFO.txt` records configure lines, patch hashes and per-slice hashes.
- [LibDovi 2.4.0](https://github.com/superuser404notfound/LibDovi/tree/3d77238a9be6d07d1a27c1b6bc8080e10bb3cbf7)
  supplies the static library under the MIT option. Its license and the engine's
  LGPL-3.0 license with exception match the existing bundled license texts.
- No `AetherEngineSMB` product or optional decoder trait is selected. A transitive
  package being listed or resolved does not make it a linked component.
- iOS config excludes the two app-owned debug fixture MP4s from Release. The
  upstream engine declares a separate silent Atmos activation fixture. A new
  cache identity implementation strips rotating signature fields only for the
  recognized versioned native API route; unrecognized CDN URLs remain opaque.
- The historical Build 111 ports, artwork behaviors, assets, and previous-build
  obligations still require review. Updated notices and upstream pins are not
  release clearance: verify exact linked inputs, complete third-party notices,
  corresponding source, asset rights and relinking terms before public release.

The IPTV scale failure below was a stale test: it expected a capped catalog
to replace the index, whereas the current importer deliberately rejects a
capped or truncated refresh to protect the last complete catalog. The updated
host suite passed the 200,000-title and 26,000-channel tests and verifies that
both rejected refreshes leave the complete index intact. No IPTV production
limit or queue behavior was changed.

iOS Release build 25 was built unsigned with artwork diagnostics enabled and
the optional TMDB credential build setting explicitly empty. The IPA payload
was verified as `com.cubbiestream.hayreel`, arm64, iOS 18.0 minimum. The main
executable's nine Aether dynamic load commands and embedded framework binaries
match the nine device slices from the checksum-verified FFmpegBuild-SPM
archives. The payload includes `Legal/`, both package privacy manifests, the
upstream silent Atmos activation fixture, the app icon catalog and Sports'
`DATA_SOURCES.md`; it excludes both app debug fixture clips. The executable
contains the redacted Playback Route Report UI label; this is a compile and
bundle check, not an on-device UI or playback test.

The tvOS Release build also passed. `com.cubbiestream.hayreel.tvos` and its
Top Shelf extension are arm64, with tvOS 26.0 minimum for the app. The nine
embedded dynamic framework binaries match the tvOS package slices; the app
also embeds the pinned engine's privacy manifest and silent activation fixture
and the updated `Legal/` notices. The tvOS AppIcon placeholder still emits an
asset-catalog warning. Neither product was launched on a device or simulator.

Engineering inventory, not legal clearance (2027-01-01). Scope: iOS Build 24 baseline
`0d81b18`, working base `d1205a4` and this iOS workstream; tvOS `bcdac99` baseline plus
the lead's notice-resource follow-up `60c971c`. Evidence is target membership, checked-out
package manifests, resolved pins, local Git ancestry and the lead's baseline tvOS Release
bundle inspection. Target inputs are not a claim that every symbol survives dead stripping,
that an app runs on hardware, or that a final release archive was inspected.

## Target membership: active vs checked in

| Target | Active input set | Excluded / not carried across |
| --- | --- | --- |
| iOS `CubbieStreamPlayerLab` (`com.cubbiestream.hayreel`, iOS 18+) | Filesystem-synchronized `CubbieStreamPlayerLab/` with no membership exceptions: root app entry, `App`, `Domain`, `PlayerEngine`, `PlayerLab`, `Services`, `Sports` Swift sources. Empty explicit Sources list does **not** exclude these. Resources include `Assets.xcassets` and the explicit `Legal/` folder. The two root `kyro-fixture-*.mp4` are also within the synchronized resource root with no exclusion; the `#if DEBUG` in `KyroFixtureMode.swift` gates code, not the resources. Verify actual Release bundle contents before shipping. | `Tests/`, `docs/`, and the separate `CubbieStreamPlayerLabUITests` target are not production app source. Removed `App/SiloUI/` files and removed Swift typealiases are not inputs. UI entry points hidden by Build 24 (story captions) are not proof a source file was removed. |
| tvOS `HayReelTV` (`com.cubbiestream.hayreel.tvos`, tvOS 26+) | Synchronized `TV/HayReel/`: App, root/theme/session, Home, Library, Live TV, Sports, playback, Settings, Top Shelf publisher and feature screens/models. Exceptions for `Info.plist` and the entitlements file remove ordinary membership, not their role as build settings. Also explicitly compiles 14 files from `CubbieStreamPlayerLab` (listed below) and shared `HayReelTopShelfSnapshot.swift`. | The fallback iOS target in the sibling tree still has its own synchronized `CubbieStreamPlayerLab/`; the tvOS app does **not** pick that directory up wholesale. That excludes iOS views, player/coordinator, Silo/Jellyfin/Emby app adapters, fixture clips, and iOS artwork key source unless separately registered. Checked-in iOS assets on that branch are not the tvOS asset catalog. |
| tvOS `HayReelTopShelf` (`com.cubbiestream.hayreel.tvos.topshelf`) | Synchronized `TV/HayReelTopShelf/` and explicitly shared snapshot model, system `TVServices.framework`. Embedded as an extension in `HayReelTV`. | No package products, Live TV UI, or engine frameworks of its own. Its plist and entitlements are build settings, not ordinary sources/resources. |

The 14 tvOS shared-source registrations in the baseline `PBXSourcesBuildPhase` are
`IPTVModels`, `IPTVGuideLayout`, `IPTVGuideBrowsing`, `HayReelLiveTVPresentation`,
`Build111LiveTVWatchDetails`, `LiveTVHomeModel`, `LiveTVClassicNavigation`,
`Build111LiveTVHomeLayout`, `PlaybackSessionState`, `SportsHubCatalog`,
`SportsNetworkFeed`, `SportsHubPresentation`, `SportsSoccerRegistry` and `MediaModels`.
The lead verified the baseline Release build is arm64, tvOS 26.0 minimum, embeds Top Shelf
and nine Aether-named dynamic frameworks, and did **not** include `Legal/`. In `60c971c`
the lead wired in the existing notices explicitly and verified their presence. This corrects
the resource omission, not the stale notice contents or corresponding-source gaps.
Read-only inspection after that correction confirmed arm64 main and extension executables,
all nine Aether dynamic load commands, system SQLite, both AetherEngine and Crypto privacy
manifest bundles, and the engine's declared silent fixture.

iOS asset catalog inputs are `AccentColor` and `AppIcon` with `HayReelAppIcon.png` added
in `99f7f37`; the tracked root fixture clips first appear in `59ed2fe`. Git insertion is not
proof of authorship/redistribution rights. Identify the asset creation and fixture-generation
inputs or exclude unneeded fixtures from Release, then confirm the archive. The tvOS
`TV/HayReel/Assets.xcassets` contains AccentColor and a filename-free AppIcon placeholder;
the fallback iOS target's older Kyro X artwork does not supply a release tvOS icon.

## Current donor lineage

- **Direct original Kyro Build 111 presentation ports:** local donor
  `jmargocubs/Kyro@840a9406807043bf81a235b17f054ce6850efd02`, tag
  `kyro-ios-v1.0.111-build111-rc1`, files under `iosApp/iosApp/LiveTV/`. This is
  documented Kyro-original material in an AGPL-licensed donor tree, distinct from code
  attributed to upstream Silo. Donor `LICENSE` and `APPSTORE-EXCEPTION.md` Git blobs are
  `2b20c86d4706997380d14b48740f46420baf9818` and
  `db6b5d1befebc54e06f68dfcb30b66435464a7fc`, matching the two retained iOS Silo texts.
  That match does not establish permission coverage for the combined work.
- **iOS replaced in this pass:** `Build111LiveTVAdapter.swift` search field from donor
  `LiveTVViews.swift`, and `Build111LiveTVGuideListRow.swift` embedded list presentation
  from donor `Guide/LiveTVGuideView.swift`. The new views use SwiftUI's rounded search
  text field and linear progress view with existing channel artwork and HayReel EPG captions.
  No donor source/assets were copied for these replacements. Provider paging/tuning, search
  text/focus binding, clear/cancel, guide row identity, selected/loading states and accessibility
  identifiers stay on the existing contracts. File/type names were retained to avoid touching callers.
- **iOS still compiled:** `Build111LiveTVHome.swift`, `Build111LiveTVWatchDetailsView.swift`,
  `Build111LiveTVWatchGuide.swift`, remaining branding/inline capsule pieces of
  `Build111LiveTVAdapter.swift`, grid row/program cells in `IPTVGuideViews.swift`, list
  support in `IPTVGuideListView.swift`, and original navigation/browse-row wiring in
  `IPTVViews.swift`. Domain files including `Build111LiveTVHomeLayout.swift`,
  `Build111LiveTVWatchDetails.swift`, `LiveTVClassicNavigation.swift` and embedded guide
  geometry in `IPTVGuideLayout.swift` were not replaced. See
  [the restoration mapping](live-tv-restoration.md). Retained watch/player-adjacent code
  needs separate scope and focused acceptance checks; no protected player work was undertaken.
- **Silo-derived code still in iOS:** `Domain/ArtworkRequestKey.swift` explicitly attributes
  the revisioned artwork identity function to Build 111's Silo `ArtworkCacheKey.swift` (AGPL).
  `PlayerEngine/ArtworkDecoding.swift` also references Build 111 artwork cache behaviors.
  `UnifiedSeriesDetailView.swift` still has a Silo-derived presentation header even after
  the shared component replacements; check its surviving implementation against the donor
  rather than counting comments. [Historical adaptation records](silo-agpl-compliance.md)
  are not a per-current-target clearance list.
- **tvOS:** the explicit shared Build 111 domain ports above remain compiled even though the
  iOS Build 111 view files are not. The tvOS UI source set is separate; this audit does not
  attest to the independent origin of every screen, and the AetherEngine fork lineage still applies.
- **Provider isolation, not a lineage rewrite:** new Jellyfin and Silo compatibility types
  encapsulate their own authorization/session and selection policy. Shared `MediaBrowserAdapter`
  retains the existing one HTTP client, neutral catalog and source mapping, and exact persisted JSON
  (serverURL, token, userID, userName). Only Silo compatibility performs the native-listener probe;
  only Jellyfin exposes Quick Connect, validation and logout. The app's separate, optional
  `SiloNativeCollectionsClient` documents native v2 wire-contract implementation, not a port of the
  donor app. This refactor does not certify the entire inherited implementation as new code.

## Linked products, pin and binary lineage

Both app targets link `AetherEngine` and local `KyroXProfiles`, `KyroProviders`,
`KyroIdentity` and `KyroFoundation`. `KyroXCore` came from
`jmargocubs/Kyro@065c375102ccdaa001171752494bf3abc1e98b06:Packages/KyroMediaCore`;
see its [package provenance](../Packages/KyroXCore/PROVENANCE.md). The reachable local
products also bring `KyroCredentials`, `KyroCatalog`, `KyroCapabilities`, system SQLite,
vendored Argon2 reference C (20190702, `62358ba2123abd17fccf2a108a301d4b52c01a7c`),
and the Crypto product. The remaining local package targets (including iOS's
`KyroFeatureData` at the audited base), package tests and omitted donor clients do not
become production inputs merely by being present in local package source. Check the
release link map, including Swift Crypto's C dependencies, and ensure required
Argon2/Crypto/ASN.1 acknowledgements are present; package source licences are not automatically
app resources.

Both Xcode lockfiles matched at the baseline; each of these revisions was confirmed in the
local Xcode package checkouts, without resolving or changing dependencies:

| Package (repository) | Resolved revision | Use |
| --- | --- | --- |
| `jmargocubs/AetherEngine` | `420ceccb877aea0b8f01a62d814c5afa9af989bf` | AetherEngine Swift product; manifest specifies AVFoundation, AVKit, CoreMedia, CoreVideo, VideoToolbox and AudioToolbox, and copies `silent-atmos.mp4` and `PrivacyInfo.xcprivacy` into its package resource bundle. |
| `superuser404notfound/FFmpegBuild` 3.12.1 | `9c87af0231fd1403654c14a0e867fe8aa43c5bea` | Dynamic `AetherFFmpegBuild` payload: frameworks `AetherLibavcodec`, `AetherLibavformat`, `AetherLibavutil`, `AetherLibswresample`, `AetherLibswscale`, `AetherLibavfilter`, `AetherLibdav1d`, `AetherLibzimg`, `AetherLibzvbi`. |
| `superuser404notfound/LibDovi` 2.1.0 | `0d7cce1d6836a30d13a3a2326e50a153af53f014` | `Dovi.xcframework` each inspected device slice is static `libdovi.a`; wrapper MIT and `dolby_vision` 3.4.0 crate MIT/Apache-2.0 (MIT option; retain both copyright attributions). |
| `kishikawakatsumi/SMBClient` 0.3.1 | `e636c2b2458930770932a36d311ec9d478575b90` | Resolved, not linked through these targets: only `AetherEngineSMB` depends on it, and neither target selects that product. |
| `apple/swift-crypto` 3.15.1 | `95ba0316a9b733e92bb6b071255ff46263bbe7dc` | Reachable through local package products. |
| `apple/swift-asn1` 1.7.4 | `917b472dbe53ba699cbb0495f9a95a084bc6364d` | Resolved transitive package; selected products and link map, not this lock-file entry, determine binary attribution. |

**Engine ancestry:** `420ceccb` removes upstream workflows; `31f6ab12` carries Kyro X
audio tap, metadata-video and damage telemetry patches on parent `f470d8dc`. The branch
includes Silo fork changes (including trait defaults `10631a51` and sync merge `6ef4e564`
from upstream `a6fbf0a1`, described in Git as 7.56.0+). This is not an unchanged upstream
release, nor proof that Silo app code is linked. The engine's LGPL-3.0 + Apple Store / DRM
exception text at the pin matches iOS's retained copy byte-for-byte. The exception does not
automatically cover FFmpeg or other dependencies. The engine manifest enables **no** optional
traits by default; neither app selects any at baseline. `LibTrueHD` is trait-conditional and not
resolved or active; `LibDTSX` is no longer a dependency (the patched FFmpeg dca decoder is
not the separate LibDTSX library). Package samples/CLI/tests and the SMB product are excluded.
Ordinary TrueHD/DTS decoding in FFmpeg does not imply the optional object-audio traits are on.

**Codec build record:** FFmpegBuild's pinned `BUILD-INFO.txt` records dynamic linkage and
per-slice configure lines/hashes. The upstream source commits are FFmpeg `n8.1.3`
`1041abdc962f4cc4f394aa8de9dc5236c0c3b9e7` (patched), dav1d `1.5.4`
`54706fc6bc0cdecab7e9593974a4039cc038fca7`, zimg `release-3.0.6`
`f819b14e8f39d1282400b0d9543e8ef73c1b2bbd`, and libzvbi `v0.2.46`
`34bb6f660c5c1bacd4a66cc7b22311e4ca3c1ab5` (patched). The record says its build
tree differed from the listed build-time HEAD; retain the recorded script/patch and
slice hashes, and verify against delivered artifacts rather than assuming the Git tag alone
proves reproducibility. Pinned notices describe LGPL for the FFmpeg and stripped libzvbi
portions, MIT for libzvbi's `ure.c`, BSD-2-Clause for dav1d and WTFPL for zimg.
The five tracked FFmpegBuild notices and the LibDovi license match the pinned copies byte-for-byte.
Check exact device binaries, embedded frameworks, loader paths and notice/manifest copies
against this build record on the next authorized release verification.

## Notice correction and distribution gates

1. Both baseline notices incorrectly listed upstream AetherEngine 7.38.1 and FFmpegBuild
   3.7.1 for the actual pins, and LibTrueHD 2.3.1 / LibDTSX 2.0.0 as active.
   The updated `THIRD_PARTY_NOTICES.txt` records the fork revision, FFmpegBuild 3.12.1,
   static LibDovi and the historical LibTrueHD/LibDTSX notices. The Silo license, exception
   and historical adaptation list are retained; the updated summary identifies the active
   iOS artwork attribution separately. The tvOS Legal resource correction was verified
   in a generic Release build. These corrections are not a complete release notice or a
   corresponding-source offer.
2. Resolve rights/source attribution for the remaining Silo artwork adaptation, Build 111
   ports, AetherEngine fork modifications, images/fixtures and other inherited code. Verify
   notices, corresponding source (including exact forks, vendored binaries' producing source,
   patches and build scripts), access for recipients, and where applicable the installation /
   relinking path for exact build outputs. A private dependency checkout is evidence, not a
   recipient-accessible source offer. Keep source and notices available for previously conveyed builds.
3. Have counsel review the combined work, store/DRM exceptions and separate dependency,
   codec/patent, privacy and external data/asset obligations before any distribution, including
   private sideloading. Do not equate framework presence, passing tests or absence of a header
   with cleared rights. No release or IPA was produced.

## Recheck

Compare the synchronized roots, exception sets and explicit source/framework/resource lists
in both `project.pbxproj` files; list tracked files inside those roots with `git ls-files`.
Compare both `Package.resolved` files and the pinned `Package.swift` manifests; use
`git log`, `git ls-tree` and `git hash-object` on the specific donor and licence paths.
With an authorized unsigned app, list the top-level resources, `Frameworks/` and `PlugIns/`,
then use `otool -L`, `file`, `plutil`, and per-artifact checksums for final validation.

During integration, signing-disabled generic Release compiles passed for both
platforms. The iOS app is arm64, bundle `com.cubbiestream.hayreel`, minimum iOS 18;
the tvOS app is arm64, bundle `com.cubbiestream.hayreel.tvos`, minimum tvOS 26.
Both local app bundles contained the nine dynamic codec frameworks listed above
and the retained notices. The tvOS bundle also embeds its Top Shelf extension.
The iOS compile confirmed that both `kyro-fixture-*.mp4` are copied into the
Release bundle even though the fixture mode is DEBUG-only. Exclude them from
distribution or establish their rights before release. These local compile products
were not installed, archived, packaged or published.

Focused iOS host command (Mac Catalyst standalone programs; no Simulator or device):

```sh
scripts/run-host-tests.sh KyroXJellyfinTests KyroXConnectionTests SiloNativeAPIProbeTests \
  SiloCollectionsTests MediaServerAdapterTests KyroXEmbyTests PlaybackContractTests \
  IPTVTests IPTVGuideTests IPTVGuideModelTests Build111LiveTVTests LiveTVClassicTests \
  HayReelLiveTVPresentationTests
```

The initial run passed 12 suites, including adapter identity and legacy credential checks
and compilation of the real IPTV views. The unbundled app-model test initially aborted at
system notification center initialization. The integration pass injects in-memory
notification and credential stores for that host test; application callers retain the
system notification scheduler and Keychain-backed credential storage.

The integrated host run passed 91 suites, including `KyroXConnectionTests`, with
three runtime failures and one platform skip (`PlaybackEngineRegistryTests`
requires the device engine). Two failures were stale test expectations:
`ArtworkDiagnosticsTests` still expected the old product name, and
`HomeDiscoverTests` looked for Home in its former file. The corrected tests
both passed on rerun. The remaining `IPTVScaleTests` failure
(`IPTVError.unsupportedResponse`) also reproduced from an unchanged
`0d81b18` source-only baseline, so it is not attributed to these changes.
