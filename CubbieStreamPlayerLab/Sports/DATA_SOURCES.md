# Kyro X Sports data and provenance

This branch adds a **focused** donor adaptation, not the full Kyro Sports Hub.
The scoreboard uses the keyless ESPN site API for NFL, NBA, NHL, MLB, college
football, men's college basketball, and English Premier League soccer. NFL
may fall back to Sleeper's keyless current-week state/scores/teams endpoints if
ESPN fails. Scores, game state, venue, and listed broadcaster appear only when
present in a decoded response. A selected ESPN game requests its event summary
for available paired team statistics, player lines, and related news. No empty
or missing value is synthesized. Unsupported ATP/WTA, women's college
basketball, other soccer competitions, standings, team/player profile pages,
and Sleeper event details remain outside this focused subset.

The existing selected-provider IPTV EPG remains an independent guide-backed
fallback. No IPTV catalog, guide, or player ownership moved to Sports. Live
scoreboard games get stream choices only when an IPTV channel's own name or
currently-airing guide title spells out **both full opponent names**. A listed
broadcaster or generic sports channel is not a match. The source does not
provide streams, imply rights, or prove that a matched channel plays the game.
Selecting one calls the existing `PlaybackCoordinator.startLive` with
`inline: true`, and the Sports view mounts the existing session's surface.
No second player/session is created. Stale score payloads disable watch choices.

`SportsResponseCache` coalesces duplicate URL requests, sends ETags on refresh,
limits bodies to 4 MiB, keeps at most 48 entries/24 MiB, applies a 0.5-second
source-wide request floor, and serves only time-bounded stale responses on
failure with an explicit saved-data label. Scoreboard refresh is 60 seconds;
details are 60 seconds live or one hour otherwise. The visible hub checks the
feed every two minutes; its task cancels when the view disappears. The feed can be used
without an IPTV provider and the guide still works when network data fails.

## Donor mapping

Read-only donor: `jmargocubs/Kyro` commit
`ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca`, under
`iosApp/iosApp/Kyro/Sports/` (Kyro-original Sports code).

| Adapted Kyro X behavior | Donor source |
| --- | --- |
| ESPN league paths, defensive scoreboard mapping | `ESPN/ESPNMapping.swift`, `ESPN/ESPNWireModels.swift` |
| Keyless HTTP, ETag, bounded cache, coalescing/stale policy | `ESPN/ESPNAPIClient.swift`, `Sleeper/SleeperAPIClient.swift` |
| Event summary stats, player lines, news | `ESPN/ESPNEventDetailClient.swift`, `ESPN/ESPNEventDetailWireModels.swift` |
| NFL fallback state, scores, team names | `Sleeper/SleeperMapping.swift`, `Sleeper/SleeperWireModels.swift` |
| Strict event-title stream evidence | `Matching/KyroSportsStreamMatcher.swift` |
| Feed, event selection, inline portrait watch | `KyroSportsHubView.swift`, `KyroSportsWatchingContent.swift`, `Playback/KyroSportsInlinePlayer.swift` |

The donor's independent LiveTV player/coordinator, channel index, and
TheSportsDB/TML/tennis clients were **not** copied. ESPN's site API is
undocumented and may change or be subject to distribution/use restrictions;
source terms and product distribution need review before release. Sleeper's
undocumented score/teams endpoints may change. No credentials or paid APIs are
used. Added host tests target mapping, stream matching, and cache coalescing;
physical-iPhone playback and real-source availability are unverified.
