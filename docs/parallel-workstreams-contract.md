# Kyro X parallel workstream contracts

This contract is for explicitly authorized parallel implementation only. All work stays in the
Kyro X repository; donor Kyro/CubbieStream projects are read-only. No worktree may publish, push,
package an IPA, touch production configuration, or modify protected playback UI or branding.

## Shared interfaces

- **Providers:** server providers implement `MediaServerAdapter` and return neutral
  `MediaServerInfo`, `MediaLibrary`, `MediaServerPage`, and `MediaItem` values. Provider-owned
  credentials remain in their existing secure stores; never log tokens or credential-bearing URLs.
- **Catalog:** provider-neutral title/library state is surfaced through `LibraryService` and
  `MediaItem`. Do not introduce parallel Silo/Jellyfin visual catalogs or a second media store.
- **Playback:** resolve a server item to `PlaybackSource`; send it through the existing
  `PlaybackCoordinator` (`start(source:itemID:title:item:)`) and its one AetherEngine session.
  Do not create another engine/session or replace the cinematic overlay/Nuvio controls.
- **Live TV:** the current Kyro X interface is `IPTVService` → `IPTVChannel` and
  `PlaybackCoordinator.startLive(channel:channels:inline:)`. Extend/adapt this surface rather than
  creating a competing channel catalog. Preserve provider IDs and current account storage.
- **Sports:** consume the shared IPTV channel catalog and playback coordinator. Sport data models,
  event caching, and presentation must not create provider credentials or playback ownership.

## Exclusive ownership for this coordinated batch

1. Jellyfin/Silo: `CubbieStreamPlayerLab/Services/JellyfinAPIClient.swift`,
   `SiloMediaServerAdapter.swift`, `MediaServerAdapterFactory.swift`, related playback/provider
   tests. Avoid Live TV, Sports, and Home browsing files.
2. Live TV/IPTV: `CubbieStreamPlayerLab/Services/IPTVService.swift`, `Domain/IPTVModels.swift`,
   `App/IPTVViews.swift`, IPTV tests. Do not change `PlaybackCoordinator` or its API without
   notifying the lead first.
3. Sports Hub: only new sports-owned files plus project registration and narrowly scoped sports
   tests. Consume the interfaces above; do not edit IPTV service or playback coordinator files.
4. Silo-style browsing preparation: `App/AppViews.swift`, `App/MediaDetailView.swift`, and
   browsing-only view models/tests. No AGPL-derived code or large visual imitation before license
   approval; preserve protected loading/player files and branding.

Each agent must commit focused work on its isolated branch, report commit SHA, owned files changed,
tests/builds and live/device verification, and list blockers. No agent integrates another branch.

## Shared constraints

- Donor repositories are read-only and must not be edited. Inspecting a donor is not permission to
  copy AGPL Silo code. Kyro-original provenance must be recorded for reused components.
- Do not change app name, icon, wordmark, bundle identifier, profile system, cinematic loading
  transition, or Nuvio-inspired controls.
- No iOS Simulator, IPA packaging, publishing, push, production-server changes, or concurrent
  heavy Xcode operations. Host tests and lightweight compile checks are permitted.
- Treat current dirty files as user changes. Do not reset, clean, rebase, or overwrite them.
