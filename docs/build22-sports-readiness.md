# Build 22 Sports readiness — incomplete restoration

Baseline: Build 21 `ed580e6`. Read-only source reference: `jmargocubs/Kyro`
tag `kyro-ios-v1.0.111-build111-rc1`, commit
`840a9406807043bf81a235b17f054ce6850efd02`, inspected through `git show` and
`git grep` in `/Users/paolazanetti/.t3/scratch/kyro-silo` (no donor changes).

## Source inventory and parity

Paths below are relative to donor `iosApp/iosApp/Kyro/Sports/`.
This is an implementation inventory, not a claim that every source-backed feature
has been restored or works on an iPhone.

| Original source/function | Build 22 status |
| --- | --- |
| `KyroSportsHubView`, `KyroSportsHubStore`: dashboard, league categories, local-day browsing, live and schedule sections, per-league state, refresh notices | Existing Kyro X scoreboard made reachable; date control and persisted league/soccer selection added. Original dashboard/layout and per-league window behavior **not restored**. |
| `Models/KyroSportsModels`, `KyroSportsDateBrowsing`, `ESPN/ESPNLeagueWindow`: NFL, NBA, NHL, MLB, FBS, men's/women's college basketball, ATP, WTA, soccer | Existing keyless mappings retained; women's college basketball path added. Donor league windows, full normalized metadata and artwork remain outstanding. |
| `Soccer/KyroSoccerCompetitionRegistry`: 45 verified routes | Existing finite registry retained, one selected competition per refresh. |
| `ESPN/*`, `Sleeper/*`: scoreboard mapping, NFL outage fallback, caches, ETags, throttling | Existing donor adaptations retained, no new subscription/account. No replacement data service. |
| `KyroSportsEventPreview`, `KyroSportsPregameViews`, `Models/KyroSportsPregame`: pregame leaders, standings and context | **Outstanding**; not represented by generic details. |
| `KyroSportsWatchingContent`, `KyroSportsWatchingTab`: pinned Feed/Game/Stats/News, tennis/team-sport presentations, periods | Kyro X's existing Watch/Details/Guide subset retained; original approved visual presentation and complete tab functionality **outstanding**. |
| `ESPN/ESPNEventDetailClient`, wire models: verified summary, paired team stats, player box-score groups, recaps/team-tagged headlines | Existing limited summary stats/player lines/news retained. Full donor detail/news and recap pipeline **outstanding**. |
| `KyroSportsPlayerBoxScoreSelection`: retained team selection and formatted box scores | **Outstanding**. |
| `KyroSportsScoreboardLayout`: responsive live cards, periods, tennis set emphasis; `KyroSportsFeedScroll`: scroll preservation | **Outstanding**, not approximated by new layout modes. |
| `LiveNow/*`, `Matching/*`, `Diagnostics/*`: live stream evidence, confidence, diagnostics | Existing strict two-opponent matcher now sees all loaded IPTV providers. Full donor ranking, confidence, diagnostics and Live Now cards **outstanding**. |
| `Playback/*`: automatic discovery/attempts/failover, alternate/manual streams, pinned-score refresh, inline/fullscreen/PiP | Matched selections now immediately start the existing single coordinator inline. Manual search/selection and inline PiP action added. Donor failover orchestration and pinned refresh **outstanding**. No donor player/coordinator copied. |
| `Tennis/*`: set scores, news, optional TML/WTA stats and player-info enrichment | Existing ESPN sets and tagged tennis news retained. Supplements remain disabled; prior source/permission caveats in `Sports/DATA_SOURCES.md` remain unresolved. |
| `TheSportsDB/TheSportsDBSupplement` | Donor documentation calls this evaluated, not integrated; not advertised as working here. |

Guide/List/Grid/Categories browsing belongs to the donor's Live TV navigation,
not four interchangeable modes of `KyroSportsHubView`. Existing Kyro X Live TV
modes are preserved. Integrating those modes into Sports remains outstanding.
No team/league favorite implementation was found within the donor Sports subtree;
the new explicit Sports favorites are a Kyro X extension, not claimed donor parity.

## Implemented integration

- Dedicated Sports tab is reachable without media-server authentication.
- One app-owned `SportsHubStore` publishes Sports Today, My Teams, My Leagues and
  Upcoming Sports from keyless scoreboard responses; Home uses its existing shelf
  order/visibility/empty-row machinery. No provider-defined Home feed added.
- Home fetch is bounded to today/tomorrow and one selected soccer competition;
  it does not fetch all soccer leagues. Endpoint failures are reported separately
  from empty results; old scores are not silently reused as fresh Home results.
- Favorite teams are scoped by league and exact source name; favorites and selected
  league/soccer competition persist in defaults. This is not a stable-ID team browser
  or a migration from an original Kyro installation.
- Home sports cards open Sports, not yet the exact selected game.
- Sports reads every loaded IPTV connection, not just the selected one. Stream
  UI keys include provider identity. No new IPTV catalog or second player created.
- Match-based selections call `PlaybackCoordinator.startLive(... inline: true)`.
  Manual choices are explicitly unverified, searchable, and limited to 100 visible
  channels. Existing full-screen and PiP lifecycle remains authoritative.
- Media-server sign-out no longer closes an independent live IPTV session.

## Validation

- Host fixture suites: SportsHubTests, SportsNetworkFeedTests, UniversalHomeTests,
  PlaybackSurfaceTests, PlaybackContractTests, PlaybackProgressSessionTests,
  UnifiedProviderPlaybackTests, XtreamMetadataMigrationTests, Build21CollectionsTests,
  ArtworkRequestKeyTests, ArtworkPipelineTests: **11 passed, 0 failed/compile failures**.
- Sports suites repeated after final store changes: **2 passed**. Tests cover
  league routing, favorites persistence/league isolation, multi-provider matching,
  shared watch-plan lifecycle, Home projection/empty rows and no-provider state.
  These do not constitute end-to-end iPhone playback or visual parity testing.
- Live checks (2026-11-24, not fixtures): keyless ESPN women's college basketball,
  `eng.1`, ATP and WTA scoreboard endpoints returned valid league/event JSON;
  event counts were 8, 1, 1 and 1 respectively. These checks do not prove a live
  match, matching IPTV content, detailed statistics or ongoing service availability.
- Logs: `/tmp/kyrox-build22-host-tests.log`,
  `/tmp/kyrox-build22-sports-final.log`, `/tmp/kyrox-build22-release.log`.
- Single generic signing-disabled iOS Release compile: **BUILD SUCCEEDED**, exit 0,
  `-configuration Release -destination 'generic/platform=iOS' -jobs 2
  CURRENT_PROJECT_VERSION=22 CODE_SIGNING_ALLOWED=NO build`, shared default
  DerivedData. Only observed warning: AppIntents metadata extraction skipped
  because the target has no AppIntents.framework dependency.
- No Simulator, IPA packaging, worktree, delegation, push or publication.

## Physical-iPhone acceptance — not performed

- Launch without Silo/any media server; browse sports scores and dates.
- Check every supported league and soccer competition; compare published scores,
  completed games, TBD times, missing stats and offline/error states.
- Persist/unfavorite teams and leagues, relaunch, inspect all four Home shelves;
  hide/reorder shelves and verify empty rows preserve preferences.
- Connect two IPTV sources, select a matched live game, confirm immediate inline
  video and exactly one session. Test manual choice, source removal and unmatched
  game information; do not treat a title match as proof of channel contents.
- Inline → fullscreen → PiP → restore → another tab → close; verify audio/video,
  controls, mini player and no duplicate playback.
- Sign out/remove Silo during live IPTV playback; confirm independent operation.
- Recheck Build 21 Xtream metadata, progress, collections, artwork, Movies/TV,
  Universal Home, native Silo, Live TV and saved provider settings.
- Full donor visual parity and the outstanding inventory above must be completed
  before treating this as the requested **complete Sports Hub restoration**.

## Readiness decision

**Not ready for complete-restoration acceptance.** This local change closes
integration gaps but does not fulfill the full Build 111 restoration request.
No physical-device behavior is claimed.
