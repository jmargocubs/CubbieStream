# Original Kyro iOS Build 111 Live TV restoration

## Exact source record

- Repository: jmargocubs/Kyro (read-only donor, not Kyro X).
- Release/tag: `kyro-ios-v1.0.111-build111-rc1`, “Kyro 1.0.111 (Build 111) Beta”.
- Tag's Git commit: `840a9406807043bf81a235b17f054ce6850efd02`.
- Commit: “feat(ios): unify movie and series detail presentation”, November 21, 2026, 20:43:16 UTC.
- Release published November 21, 2026, 21:18:13 UTC. Its original iOS asset is
  `Kyro-v1.0.111-Build111-100K-Validation-Unsigned.ipa`, 30,112,839 bytes,
  SHA-256 `cd969c5cbe19a4d2e3d1313af11344d10c372058784b2ceb825f1f7383a6a8b2`.
- Verified using GitHub's release API and Git tag-ref API, not the release's moving
  `target_commitish` branch. The separate Labs Build 111 tag was not used.
- X retains its 40,000-channel target; the original asset's filename does not change that limit.

## Direct source reuse

All donor paths below are under `iosApp/iosApp/` at the exact commit above.

| Build 111 donor | X destination / reuse |
| --- | --- |
| `LiveTV/Home/LiveTVHomeContent.swift` | `Build111LiveTVHome.swift`: actual Home component tree, quick destinations, section headers, lazy horizontal rails, Continue Watching cards (280×158), Favorites tiles (120×76), empty favorites card, recent-history split, Up Next cards/info sheet, category tiles (104×92), status states, hero and seven-second pause-aware carousel. |
| `LiveTV/Home/LiveTVHomeLayout.swift`, Home selection in `LiveTV/LiveTVModels.swift` | `Domain/Build111LiveTVHomeLayout.swift`: bounded original section/selection logic and category symbols. |
| `LiveTV/LiveTVViews.swift` | Original pinned capsule search field in `Build111LiveTVAdapter.swift`; Classic Home → pushed browser/Guide route policy in `IPTVViews.swift`. |
| `LiveTV/LiveTVBrowseModel.swift` | Channel row dimensions, body-weight title, Now/Next lines, play glyph, separate star and grouped-list presentation wired to the existing paged X catalog. |
| `LiveTV/Guide/LiveTVGuideView.swift` | Direct GuideRow/GuideProgramCell port in `IPTVGuideViews.swift`; direct embedded list row in `Build111LiveTVGuideListRow.swift`. Pinned column, leading title pinning, equatable rows, current-time line and program states retained. Added original compact metrics (100pt column, 54pt row, 28pt header). |
| `LiveTV/Guide/LiveTVGuideListSupport.swift` | Existing minute/revision-scoped 96-row LRU retained. Its Git blob is identical in the previous donor revision and exact Build 111. |
| `LiveTV/LiveTVWatchView.swift`, `LiveTVWatchScreen.swift` | Direct Details view/model and tab indicator ports in `Build111LiveTVWatchDetails*` and `Build111LiveTVWatchGuide.swift`. One pinned 16:9 player, independent Details/Guide scrolling, mounted Guide retention and no pane cross-fade. |
| `LiveTV/LiveTVInlinePlayerChrome.swift` | Original 32pt visual / 44pt hit-area action capsules, wired to X fullscreen/PiP callbacks. |

## Navigation and backend boundary

The extra Live TV floating pill is removed from both the root accessory and older-OS fallback.
Movies and TV Shows retain their approved selectors/collapse behavior. Live TV's global tab bar
stays normal/accessible. Home quick-access opens Guide, All Channels and Favorite Channels;
header Search opens channel/program search. The browser and Guide use system Back/edge swipe.

Channel selection presents a watch cover. Its guide tunes through the same `startLive` action,
not a second player. Same-channel session behavior and fullscreen/PiP mounting remain controlled
by the existing PlaybackCoordinator. Cross-provider favorites select the exact channel's provider
for the embedded guide; they never resolve by display name. Imported EPG and per-channel short
EPG still belong to IPTVService. No donor service/authentication/database/cache/player was copied.

The catalog, indexed search, provider categories, EPG mappings, favorites and history storage are
unchanged. Home reads bounded recent/favorite previews only. No eager catalog artwork/detail
requests, new image cache, collection service changes or metadata services were added.

## Explicit adaptations / remaining differences

- Build 111 explicitly excludes its hero from iPhone Home (`if !isPhoneHome`). This is preserved;
  the original carousel remains available on other device layouts. Do not claim an iPhone hero
  without a screenshot/configuration showing that the reference differs from this tagged source.
- Kyro X's approved wordmark, semantic theme colors and global navigation remain. The donor's
  Silo-dependent global shell/profile/remote controls are not transplanted. Search/Guide/provider
  settings use the existing X entry points.
- Logo rendering uses the existing X artwork interface. Build 111's Nuke-backed brand sampling
  and dark-logo plate inference are not imported while the independent artwork pass is active;
  cards use the original deterministic brand-color fallback. Program artwork remains absent when
  X's EPG model supplies no image URL. Missing subtitle/episode/quality fields are not invented.
- The protected X playback engine/session, inline controls and fullscreen Nuvio controls remain;
  only watch-screen containment, tabs, Details and surrounding presentation are ported. There is
  no second player implementation or donor track-selection/session machinery.
- Build 111's pushed Guide opens Grid. Its embedded watch Guide opens List. X also keeps the
  optional List/Grid switch in the pushed Guide. Switching transfers an approximate row anchor
  and the time window; retained watch tabs keep their own scroll state.
- Channels uses native lazy grouped-list presentation over the existing prefix pager, rather than
  importing the donor's SQLite browser model. The current category is a list section/filter;
  provider/category identities are not merged. Favorites retain X's cross-provider availability.
- Experimental navigation, watch statistics and Apple TV pairing are outside this pass.
- No new reference screenshots were attached to this request. Source comparison is complete;
  screenshot-to-device visual verification is still required and is not claimed here.

## Validation

- Focused existing Live TV programs passed: `LiveTVClassicTests`, `LiveTVHomeModelTests`,
  `IPTVGuideTests`, `IPTVGuideModelTests`, `IPTVGuideImportTests`, `IPTVScaleTests`, `IPTVTests`.
- The first `Build111LiveTVTests` compile identified a missing compact-guide metric; adding the
  donor's compact metrics fixed it. The subsequent focused run passed and compiles the actual
  donor-port Home/Guide/Details views on Mac Catalyst, not stand-in views or a simulator.
- Final focused regression pass: **9 passed, 0 failed, 0 compile failures, 0 skipped**:
  `Build111LiveTVTests`, `PlaybackContractTests`, `PlaybackSurfaceTests`, `PlaybackSessionTests`,
  `HomeRankingTests`, `HomeFeedModelTests`, `HomeDiscoverTests`, `MoviesBrowseTests`, `SeriesLibraryTests`.
  Coverage includes bounded sections/actions/metrics, carousel pause policy, real/missing EPG,
  exact provider identity, removal of the Live TV dock and preservation of Movies/Shows selectors.
- 40,000-channel host fixture: catalog 85.966 ms, category/preview 0.670 ms, channel search
  93.079 ms, program search 86.513 ms. These are synthetic Mac measurements, not iPhone results.
- One generic iOS Release compilation, signing disabled, `-jobs 2`: **exit 0 / BUILD SUCCEEDED**.
  Log: `/var/folders/wt/j329q91n19zcmw650d7531fw0000gn/T/tmp.PWdfVUk8Ec/release.log`.
  Existing LibraryService actor-isolation and AVPlayerEngine deprecation warnings remain.
- Final review after that build added a small playback-context adapter guard: when the embedded
  Guide tunes outside the original Favorites/Search route, use the exact provider's channels
  for next/previous, with a selected-channel fallback if the catalog changed. Its lazy lookup,
  exact-provider matching and fallback pass the final host tests. This last guard/wiring was
  not included in the single Release invocation; no second Release build was run.
- The complete host suite was not rerun. No simulator, archive, IPA or publication was performed.

## Physical iPhone acceptance checklist

- Compare Home/header/quick actions/cards/spacing/background with the supplied Build 111 captures.
- Verify no extra Live TV pill; normal global navigation, system Back and canceled edge swipes;
  switch to approved Home/Movies/TV Shows and back without changing their layouts.
- Check both providers, exact same-name/different-ID streams, favorite persistence and recents.
- Check Grid default for full Guide, List default under the player, switching positions, pinned
  channel/time headers, Now, categories, program details and no-EPG playback.
- Check pinned portrait player, Details/Guide retention, exact-channel switching, fullscreen,
  rotation, PiP, track controls and retry without duplicate audio or session restarts.
- Check channel/category/current/upcoming search and real-device scrolling/memory at catalog scale.

Live TV remains pending physical iPhone approval. Synthetic host timings are not device results.
