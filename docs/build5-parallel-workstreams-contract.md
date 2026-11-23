# Kyro X Build 5 workstream contract

Baseline: `kyrox/universal-foundation` at Build 4 `8c6b8a2593fb7a09db2d90d8727fc3c08bc4bd76`.
This contract is established before Build 5 feature work. Workers use separate worktrees, do not
integrate one another, and must commit/test only their owned work. The lead owns final integration.

## Shared architectural contracts

- **Unified media identity:** every canonical movie, series, or episode has a stable Kyro X identity
  distinct from any provider ID. Every provider availability retains its stable provider ID and
  exact provider item ID. Never rewrite or combine provider playback references. Merge only on a
  matching external ID with compatible media kind; allow normalized title/year matches only when
  unambiguous. Episodes additionally require a safely matched parent series and season/episode
  identity. Ambiguous entries remain distinct.
- **Unified library query:** the Silo-style Home/Movies/TV UI remains the presentation. A shared
  catalog API returns bounded pages and details with provider availability; it must not expose a
  whole-catalog array to SwiftUI. IPTV VOD remains disk-backed/paged. Providers are independently
  indexed; tab changes and search must not trigger full provider re-imports. The default scope is
  all connected supported sources; source filters are optional.
- **Playback:** source candidates retain provider identity, provider item ID, exact provider-owned
  item/progress, and only reported stream metadata. Selection produces one source for the existing
  `PlaybackSource → PlaybackCoordinator → AetherEngine` path. Never start competing sessions or
  silently switch a currently playing source. Manual override is scoped to the current attempt.
- **Source settings:** stable provider identity (not a display name), mode (`ask`, `preferred`,
  `smartAuto`), Smart Auto priority (`quality`, `compatibility`, `dataSaving`), and fallback choice
  are persisted. New installs default to Smart Auto. The deterministic policy uses only known
  capabilities/stream metadata and reliability/startup history; missing evidence is neutral, never
  an invented codec, quality, bitrate, or bandwidth estimate.
- **Live TV:** preserve Build 4's `IPTVService` / `IPTVChannel` / XMLTV repair and guide models.
  Donor presentation may be adapted to these models; channel identity, guide refresh, and playback
  continue through current provider state and `PlaybackCoordinator.startLive`.
- **Sports:** event/feed state does not own credentials, stream URLs, or playback. Match events to
  current IPTV channels and ask the lead to connect any changed playback contract. Inline playback,
  fullscreen, and PiP must use the one shared playback session.
- **Cinematic loading:** the lead owns lifecycle integration. Preserve the current artwork/title
  design and policy; show it only while a real start is pending, and dismiss on first frame, failure,
  or cancellation without artificial delay.

## Ownership boundaries

1. **Unified Library + source policy:** new `Domain/UnifiedLibrary*`,
   `Services/UnifiedLibrary*`, source-selection policy/store and focused tests. Do not edit existing
   browsing screens, `IPTVService`, Sports, navigation, `PlaybackCoordinator`, cinematic overlay,
   or player controls. Supply a documented API and report required lead-owned call sites.
2. **Live TV donor migration:** `App/IPTVViews.swift`, `App/IPTVGuideViews.swift`, new
   `App/LiveTV*` presentation files and Live-TV-specific tests/docs. Keep `IPTVService`, guide
   importer/parser/models, `PlaybackCoordinator`, and Sports files untouched. Adapt the UI to the
   current Build 4 EPG status/retry/refresh contract.
3. **Sports Hub donor migration:** `Sports/**`, sports-specific tests/docs, plus any newly added
   Sports presentation files. Do not edit IPTV service/guide files, `PlaybackCoordinator`, shared
   browsing, `AppViews.swift`, or the donor. Consume current channel and coordinator APIs; send
   integration requests to the lead instead of expanding ownership.
4. **Lead integration:** owns app navigation and settings entry points, `HomeFeedViews.swift`,
   `MediaCatalogSourceView.swift`, `MediaDetailView.swift`, `SeriesDetailViews.swift`,
   `PlaybackCoordinator.swift`, `PlaybackSurfacePolicy.swift`, `CinematicLoadingOverlay.swift`,
   `AppViews.swift`, and cross-feature tests/build. Do not duplicate worker implementation.

## Required worker handoff

Report the branch/commit, exact owned files, donor-to-Kyro mapping, behavior implemented, tests,
known gaps, external integration requests, and whether live/device verification occurred. No IPA,
publishing, push, production changes, credential logging, simulator, or integration cherry-pick.

## Licensing

Direct Silo/Kyro donor reuse was authorized for Build 4. Preserve AGPL-3.0-or-later notices and
per-file provenance for additional reused material. The donor is read-only. Assess whether newly
adapted components are covered by the current compliance record; no source publication or binary
distribution is authorized in this task.
