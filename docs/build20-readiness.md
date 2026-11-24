# Build 20 readiness

## Preserved baseline

- Build 19 (`f44aeb5`) and the on-demand Xtream probe (`07ed229`) remain intact.
- No Home redesign, provider architecture change, playback-control change, collection
  membership change, Simulator run, IPA packaging, push, or publication.

## Evidence and fixes

- Supplied Build 19 diagnostics show snapshot restoration at 33 ms and first usable
  Home at 164 ms. Later recreated Home views mislabeled application uptime (77153 and
  80150 ms) as first-use latency. First-use measurements now live on the app model;
  subsequent recreated views report separately labeled visit latency.
- Request `7D481CE8` appears four times from t=76574144 through t=76580763.
  Native artwork-detail reads now share bounded in-flight work and 30-second results
  scoped to server/account/profile. Failed reads and near-expiry artwork URLs are not
  cached. Playback detail/version/resume reads remain fresh.
- Keep decoded artwork visible during same-media, same-scope metadata replacement.
  A bounded map remembers decoded-cache keys across cell recreation without storing
  duplicate bitmaps or bypassing cache eviction. Current decoded primary artwork wins;
  a changed URL alone does not discard the last valid paint. Progress and refresh
  readiness no longer alter Home artwork task identity.
- Home activity/latest reads coalesce across short-lived views. Explicit refresh and
  playback completion advance a shared revision; multi-provider catalog refresh
  publishes one catalog generation instead of one per provider. Cached snapshot
  presentation remains ahead of network work.
- Streaming-service sheets independently page regional movie and TV discover feeds,
  including canonical provider aliases and subscription-only availability. Each batch
  is bounded to four sequential page requests. Exact TMDB IDs intersect an indexed
  active unified library; browsing has no 32-title or 40-title match cap. Remote pages
  persist for six hours and are re-intersected with the current library. More matches
  and more remote pages are explicitly pageable. Date partitions recover dated results
  beyond the remote 500-page cap; the UI discloses potentially incomplete coverage.
  There is no per-library-item TMDB lookup or title-only identity inference here.

## Verification

Generic iOS Release compilation succeeded with `CODE_SIGNING_ALLOWED=NO`, `-jobs 2`,
the shared default DerivedData, and no Simulator. Build log: `/private/tmp/kyrox-build20-release.log`.
Warnings remain in unchanged `LibraryService.swift` for actor-isolated logging from
nonisolated code, plus the App Intents metadata extraction warning. No compile errors.

Seven focused host programs passed: Build20RegressionTests, HomeMetadataIndexTests,
ArtworkRequestKeyTests, ArtworkPaintTests, SiloNativeCollectionsClientTests,
UniversalHomeTests, and HomeDiscoverTests. Coverage includes 100 indexed service
matches, pagination continuation/partitioning, persistent regional isolation, request
coalescing/reuse/profile separation, uncached failures, fresh playback detail, artwork
retention boundaries, and startup-versus-visit timing.

The initial validation exposed an obsolete source-wiring assertion, updated to require
the new coalesced provider-neutral activity path. A test file edited while its compiler
was reading it also required a stable rerun; the final seven-test run passed cleanly.

Physical-iPhone behavior and performance remain unverified for Build 20. Acceptance
should cover service paging/search, offline reuse, artwork refresh/tab return, profile
switching, native playback/Next Up, Live TV, Movies and TV Shows. The original recording
was reviewed earlier in this thread; reopening it in this continuation was blocked by
the installed ffprobe's missing libx265 dependency. No tool installation was attempted.
