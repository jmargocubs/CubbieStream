# Build 21 repair validation

Base: `a58666c`, including metadata probe `07ed229`. No simulator, IPA packaging,
remote push, data reset, provider redesign, or Sports Hub work.

## Confirmed production code causes

- Xtream external-ID parsing was added in `7e8592f`, but existing JSONL catalogs
  were reused without a metadata revision. Startup refreshed only missing VOD
  stores; the unified Xtream source also retained revision zero. Thus newer wire
  parsing did not repair either saved layer. `get_vod_info` was not consumed.
  Invalid primary ID aliases also masked usable alternate values.
- Native collection discovery enumerated both movie and television libraries for
  Movies. TV then serially downloaded complete unscoped memberships to decide
  visibility. The movie/series mapping was not reversed. Membership reads omitted
  the owning library except after an empty first attempt.
- IPTV VOD sources supplied no `PlaybackReportTransport`; the shared player's
  progress session therefore did not start. Native Silo progress did not provide
  local IPTV tracking.
- Artwork surfaces used different decode ladders. The shared decoder checked only
  exact-size hits even when a sufficient derivative existed. Smaller derivatives
  remained resident after larger replacements. The decoded budget was fixed at
  64 MiB without visible-item preference.

## Implemented behavior

- Metadata revision one per provider and medium triggers asynchronous normal-list
  re-import and unified re-indexing. Completed media are checkpointed independently;
  a failed medium retries on later preparation. Parsing remains stream-scanned and
  network/entry bounded. Incomplete, empty replacement, cancelled, or over-limit
  imports retain the validated catalog. No per-title migration requests.
- Numeric/string aliases are validated individually. Imports preserve existing
  valid IDs when later lists omit them. A scoped atomic overlay persists selected
  `get_vod_info` IDs and duration, survives restart, and joins normal pages. Details
  are reused for five minutes. Unified invalidation happens only when IDs change,
  avoiding a detail-load/catalog-generation loop. Series list IDs are never replaced
  by ID-less `get_series_info` responses.
- IPTV movies/episodes use the existing progress report session with provider-ID
  local persistence, independent of external IDs. Home includes local resumes and
  bounded successor reads for up to five completed series. Episode resume reporters
  can be reconstructed from saved progress after restart.
- Native discovery excludes incompatible library types and uses cached, scoped
  one-item existence queries for movie, series, and episode membership. Membership
  is loaded on navigation, coalesced, cached by provider/profile/medium/collection,
  cursor-validated and cancelled when its last waiter leaves. MediaBrowser adapters
  use bounded typed previews too; filtered discovery retains the raw paging count.
- Artwork shares one decode ladder (406 and 512 pixels both request 512), reuses
  sufficient derivatives and removes superseded smaller ones. Visible assets get
  eviction preference within the hard budget; existing view retention/disk cache
  and HTTP cache restrictions remain. Runtime available-memory measurements select
  64/128/192 MiB, with physical-memory floors and headroom requirements. Playback
  and backgrounding reduce the budget to 64 MiB; a memory warning purges decoded
  images and prevents subsequent expansion for that process. Diagnostics record
  measured headroom, budget changes and aggregate decode/cache counts.

## Evidence and test scope

The supplied 94.6-second Build 20 recording was sampled locally: Home retains its
existing shelves while grids and service browsing exhibit substantial placeholders.
The supplied probe establishes metadata availability for the inspected samples,
not all 165,813 Xtream entries.

Host fixtures exercise actual production parsers, stores, adapters, discovery,
membership, index revision handling, playback reports and artwork cache code.
They do not authenticate to the user's providers or measure an iPhone.

- New: `XtreamMetadataMigrationTests`, `Build21CollectionsTests`.
- Extended: `IPTVVODBrowsingTests`, `ArtworkPipelineTests`,
  `ArtworkMemoryBudgetTests`.
- Existing coverage: `SiloNativeCollectionsClientTests`, `CollectionPaginationTests`,
  `SiloCollectionsTests`, `HomeFeedModelTests`, `HomeMetadataIndexTests`,
  `UniversalHomeTests`, `UnifiedLibraryTests`, `UnifiedProviderPlaybackTests`,
  `PlaybackProgressSessionTests`, `KyroXJellyfinTests`, `ArtworkDiagnosticsTests`.
- Two stale test assertions were aligned with existing production behavior:
  diagnostic media IDs are hashed, and provider failures use row-specific
  `unavailable` reasons rather than the legacy aggregate failure count.

Validation results: all 17 named host programs passed across focused runs. The final
Xtream persistence run passed 2/2; the final combined repair/provider run passed
8/8. Earlier compilation and fixture failures were corrected; no known failing
check is being waived. The final signing-disabled generic iOS Release compilation
completed with exit zero and `BUILD SUCCEEDED`, using `-jobs 2`, shared default
DerivedData, and `CURRENT_PROJECT_VERSION=21`. No physical-device run was performed.

### Changed production files

Under `CubbieStreamPlayerLab/`:

- `App/MoviesTabView.swift`, `App/SiloUI/SiloArtwork.swift`
- `Domain/ArtworkMemoryBudget.swift`, `Domain/MediaModels.swift`
- `PlayerEngine/ArtworkDecoding.swift`, `PlayerEngine/PlaybackCoordinator.swift`
- `Services/IPTVService.swift`, `Services/IPTVVODCatalog.swift`,
  `Services/IPTVVODBrowsing.swift`, `Services/UnifiedLibraryRuntime.swift`
- `Services/SiloNativeCollectionsClient.swift`, `Services/MediaServerAdapter.swift`,
  `Services/SiloMediaServerAdapter.swift`, `Services/EmbyMediaServerAdapter.swift`,
  `Services/EmbyAPIClient.swift`

Changed test files are the two new tests and five extended/aligned tests listed
above: IPTV browsing, artwork pipeline/budget/diagnostics, and unified provider playback.
This report is the only changed documentation file.

## Remaining device acceptance and limitations

1. Upgrade existing Build 20 data without clearing it. Confirm migration coverage
   and persistence for each Xtream medium; interrupt/relaunch during migration and
   verify the previous catalog remains usable. Confirm IDs, local-copy service
   matching, Trending and artwork with IPTV alone and mixed providers.
2. Play/resume an IPTV movie and episode, force quit after checkpointing, then
   verify exact-copy resume and Home. Completion requires a provider duration;
   unknown-duration records remain resumable rather than being guessed completed.
   Next Up successor reads are intentionally capped at five series per Home read.
3. Check movie-only, TV-only, mixed, curated, smart and personal collections on
   the actual server. Confirm empty/error/cancelled states, exact playback sources,
   ordering and artwork. Native episode members remain playable episodes. Standalone
   season expansion is not implemented: the inspected native catalog contract does
   not establish a season collection-member scope. Servers ignoring typed probes
   can fail classification rather than silently showing a wrong-media collection.
4. Repeat the recording's scroll/tab/service navigation with diagnostics and
   playback running. Compare resident memory, cache reuse, evictions, placeholders
   and warnings. Adaptive thresholds use live headroom, but 128/192 MiB behavior
   has not yet been measured on the user's iPhone.
5. `F6A25D2E` is a truncated process-local diagnostic URL hash, not the cache key.
   Repeated components may legitimately share artwork; actual keys use scoped
   SHA-256 asset identities and decode size. That historical token alone cannot
   establish a collision or identify a particular asset across launches.
6. Recheck Build 20 Home restoration/first-use timings, shelf counts, regional
   service paging, authentication, live playback and the protected player controls.
   No new physical-device behavior is claimed by host tests or compilation.
