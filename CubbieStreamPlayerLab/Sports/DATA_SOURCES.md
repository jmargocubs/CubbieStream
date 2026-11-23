# Kyro X Sports Hub data sources

The migrated Hub currently uses **only the selected user-configured IPTV
provider's EPG** via `IPTVService.programs(for:)`. Its channel list, persisted
guide cache, provider identity, and playback remain owned by IPTVService and
PlaybackCoordinator. Sports-owned state holds only a temporary presentation
snapshot for transient guide refreshes. No scores, statistics, news, or sports
accounts are fetched. The user/provider is responsible for rights to its guide
and streams; the app should not imply an event listing is a licensed broadcast.

This is a deliberately narrower adaptation of Kyro's Sports Hub, not a copy
of its network clients or its separate LiveTV player/catalog. Provenance:
`jmargocubs/Kyro` branch `kyro/branding-asset-prep`, commit
`ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca`,
`iosApp/iosApp/Kyro/Sports/` (Kyro-original code/concepts).

The donor's `DATA_SOURCES.md` (checked 2026-11-10) says ESPN's site API is
undocumented and current Disney terms restrict automated extraction without
permission. **Do not enable that client or redistribute its cached data**
without a licensing decision. Sleeper's documented API allows noncommercial
use with rate guidance below 1,000 calls/minute; that does not establish
permission for a distributed Kyro X app. Sleeper is not connected here. The
donor's other candidate feeds are also not implicitly approved. A future
scoreboard/box-score migration requires a suitable source and explicit review.

## Integration boundary

`SportsHubView(service:)` is intentionally not inserted into shared app tab or
Live TV files in this workstream. The lead can add a navigation entry using the
root view's existing `IPTVService` instance after integration review. The view
gets the existing `PlaybackCoordinator` from the root environment and calls
`startLive(channel:channels:inline:)` with `inline: false`, so the established
full-screen player handles presentation. No independent session or catalog is
created.
