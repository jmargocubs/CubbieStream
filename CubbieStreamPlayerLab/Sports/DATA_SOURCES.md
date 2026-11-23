# Kyro X Sports Hub data sources

The migrated Hub currently uses **only the selected user-configured IPTV
provider's EPG** via `IPTVService.programs(for:)`. Its channel list, persisted
guide cache, provider identity, and playback remain owned by IPTVService and
PlaybackCoordinator. Sports-owned state holds only a temporary presentation
snapshot for transient guide refreshes. No scores, statistics, news, or sports
accounts are fetched. The user/provider is responsible for rights to its guide
and streams; the app should not imply an event listing is a licensed broadcast.

This is a deliberately narrower adaptation of Kyro's Sports Hub, not a copy
of its network clients or its separate LiveTV player/catalog. The feed now has
league filters, event details, multiple stream choices, and a portrait inline
watch surface. Event-named IPTV channels without guide rows join an existing
live guide matchup only on exact league, participants, and provider identity;
generic broadcasters are not inferred as matches. All scores, statistics,
player box scores, standings, and news
remain explicitly unavailable rather than showing guessed or cross-matched data.
Provenance:
`jmargocubs/Kyro` branch `kyro/branding-asset-prep`, commit
`ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca`,
`iosApp/iosApp/Kyro/Sports/` (Kyro-original code/concepts). Areas inspected:
`KyroSportsHubView.swift`, `KyroSportsHubStore.swift`, `KyroSportsFeedScroll.swift`,
`Matching/KyroSportsStreamMatcher.swift`, `Matching/KyroSportsChannelIndex.swift`,
`Playback/KyroSportsInlinePlayer.swift`, and `KyroSportsWatchingContent.swift`.
The implementation here adapts the event-first feed, strict guide-evidence
matching, inline watch, and alternate-stream concepts, not donor classes or
its independent player/service.

Source terms rechecked 2026-11-23:

- ESPN site API is undocumented; [Disney's terms](https://disneytermsofuse.com/english-canada/)
  restrict automated extraction without permission. Its event, score, summary,
  stats, and news clients are **not enabled** here.
- [Sleeper's API documentation](https://docs.sleeper.com/) allows free
  noncommercial use, no token, with guidance below 1,000 calls/minute. Its
  endpoints do not supply the requested cross-league event details, and
  distribution/licensing scope for Kyro X is not established. Not connected.
- [TheSportsDB terms](https://api.thesportsdb.com/docs_terms_of_use.php) allow
  API use for development projects but disallow publishing apps to an app store
  without a paid subscription. [Its API documentation](https://api.thesportsdb.com/documentation)
  lists a free v1 key and 30 requests/minute, with many free endpoint result
  limits; v2 is premium. Event-ID crosswalk and intended distribution need
  review. Not connected; no images imported.

A future scoreboard/box-score migration requires a suitable permitted source,
explicit distribution review, bounded caching/rate policy, and validated IDs.

## Integration boundary

The existing Live TV header already links `SportsHubView(service:)`; this
workstream does not edit that integration. The view gets the existing
`PlaybackCoordinator` from the root environment and calls
`startLive(channel:channels:inline:)` with `inline: true`. It mounts the same
session's video surface in a portrait 16:9 feed player; fullscreen, rotation,
PiP, and return remain coordinator/root-player responsibilities. When the hub
disappears during inline playback it minimizes to the shared mini player.
Neither guide-data failure nor event-detail presentation ends the session.
Host tests cover the pure watch plan and catalog; physical-device playback,
fullscreen/PiP, real guide contents, and feed freshness remain unverified.
