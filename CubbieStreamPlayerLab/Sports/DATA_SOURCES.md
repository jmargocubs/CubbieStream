# Kyro X Sports data and provenance

This branch adds a **focused** donor adaptation, not the full Kyro Sports Hub.
The scoreboard uses the keyless ESPN site API for NFL, NBA, NHL, MLB, college
football, men's college basketball, ATP/WTA singles, and one selected soccer
competition at a time from the donor's **45 verified routes**. NFL
may fall back to Sleeper's keyless current-week state/scores/teams endpoints if
ESPN fails. Scores, game state, venue, and listed broadcaster appear only when
present in a decoded response. A selected ESPN game requests its event summary
for available paired team statistics, player lines, and related news. ATP/WTA
scoreboards read only the appropriate singles draw (not doubles or the opposite
tour); they show published set lines, tournament, round, and Time TBD when
ESPN says the start time is invalid. ESPN does not publish a tennis match
summary; the safe detail fallback is league news tagged with a selected
player's numeric athlete ID. No empty or missing value is synthesized.
Women's college basketball, standings, team/player profile pages, tennis
serve/return statistics and external tennis supplements, and Sleeper event
details remain outside this focused subset. The soccer picker never builds a
route from user input and never requests all 45 competitions at once.

## Tennis statistics and player context review

Reviewed the donor's `Tennis/TMLMatchStatsClient.swift`,
`Tennis/WTAMatchStatsClient.swift`, and `Tennis/TennisPlayerInfoClient.swift`
against the current `SportsFeedGame`. The selected game's **ESPN-published
per-set scores** now appear in Details as exact match data; missing sets remain
blank. This is not a serve/return box score or a player profile.

No additional endpoint is enabled in this branch:

- TennisMyLife's [published data-use terms](https://stats.tennismylife.org/tennis-match-database)
  permit personal, educational, and non-commercial research use only. The donor
  downloads a current-season CSV and matches completed matches by both players,
  round, oriented set scores, and a unique tournament candidate. Kyro X's
  distribution rights for those derived datasets are not established, so ATP
  and WTA serve/return figures from TML remain unavailable.
- The donor's WTA adapter uses an undocumented, keyless three-request chain
  (`tournaments` → `matches` → `stats`) and requires an unambiguous exact
  tournament/player/set match. [WTA's posted terms](https://www.wtatennis.com/terms-and-conditions)
  prohibit automated access to WTA sites except search indexing. We did not
  assume a public response grants reuse rights, so WTA per-match service stats
  remain unavailable without permission or an approved licensed source.
- The donor's theScore player-info adapter uses undocumented event/match routes
  and a unique event/date/player crosswalk to obtain ranking, country,
  head-to-head and recent-results context. No documented third-party API grant
  for Kyro X was verified; this is context rather than per-match statistics.
  Player profiles and head-to-head remain unavailable instead of guessing an
  identity or fetching unapproved endpoints.

These restrictions are an implementation safety decision, not a legal opinion.
The current ESPN singles scoreboard and player-ID-tagged news remain the only
enabled tennis requests. No new dependency, key, paid service or background
request is introduced by the set-score presentation.

Portrait event presentation has Watch, Details, and Guide tabs. Watch mounts
the existing inline surface; leaving it minimizes that session to the shared
mini player. Details displays only available data. Guide offers the selected
provider's same-league guide events, separate from verified watch matches.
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
limits bodies to 8 MiB, keeps at most 48 entries/24 MiB, applies a 0.5-second
source-wide request floor, and serves only time-bounded stale responses on
failure with an explicit saved-data label. Scoreboard refresh is 60 seconds;
team-sport details are 60 seconds live or one hour otherwise; tennis news is
15 minutes. The visible hub checks the feed every two minutes; its task cancels
when the view disappears. The feed can be used
without an IPTV provider and the guide still works when network data fails.

## Donor mapping

Read-only donor: `jmargocubs/Kyro` commit
`ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca`, under
`iosApp/iosApp/Kyro/Sports/` (Kyro-original Sports code).

| Adapted Kyro X behavior | Donor source |
| --- | --- |
| ESPN league paths, defensive scoreboard mapping | `ESPN/ESPNMapping.swift`, `ESPN/ESPNWireModels.swift` |
| ATP/WTA singles draw, set lines, time-TBD mapping | `ESPN/ESPNMapping.swift`, `ESPN/ESPNWireModels.swift` |
| Finite 45-competition soccer route allowlist | `Soccer/KyroSoccerCompetitionRegistry.swift` |
| Keyless HTTP, ETag, bounded cache, coalescing/stale policy | `ESPN/ESPNAPIClient.swift`, `Sleeper/SleeperAPIClient.swift` |
| Event summary stats, player lines, news; tennis player-ID-tagged news only | `ESPN/ESPNEventDetailClient.swift`, `ESPN/ESPNEventDetailWireModels.swift` |
| NFL fallback state, scores, team names | `Sleeper/SleeperMapping.swift`, `Sleeper/SleeperWireModels.swift` |
| Strict event-title stream evidence | `Matching/KyroSportsStreamMatcher.swift` |
| Feed, event selection, Watch/Details/Guide tabs, inline portrait watch | `KyroSportsHubView.swift`, `KyroSportsWatchingContent.swift`, `KyroSportsWatchingTab.swift`, `Playback/KyroSportsInlinePlayer.swift` |

The donor's independent LiveTV player/coordinator, channel index, and
TheSportsDB/TML/tennis supplement clients were **not** copied. ESPN's site API is
undocumented and may change or be subject to distribution/use restrictions;
source terms and product distribution need review before release. Sleeper's
undocumented score/teams endpoints may change. No credentials or paid APIs are
used. Added host tests target mapping, stream matching, and cache coalescing;
physical-iPhone playback and real-source availability are unverified.
