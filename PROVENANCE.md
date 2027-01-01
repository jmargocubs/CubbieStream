# HayReel provenance

This is a historical replacement log, not a clearance report. Several previously adapted
browse/detail components were replaced, but current builds still have known donor lineage
and third-party inputs. See [build-input provenance](docs/build-input-provenance.md) for
active and excluded sources, the exact playback/codec pins, and release blockers.

## Done

### Round 1 — 2026-12-30 (`8dccf24`)

Foundation tokens, artwork plan, browse/detail presentation, home card + series presentation → HayReel. AetherEngine → `jmargocubs/AetherEngine` @ `420ceccb`.

### Round 2 — 2026-12-30 (`d112034`)

`SiloArtwork` / `SiloCards` → `HayReelUI/{HayReelArtwork,HayReelCards}`.

### Round 3 — 2026-12-30 (`1b2fd22`)

`SiloDetailComponents` / `SiloLibraryViews` → `HayReelUI/{HayReelDetailComponents,HayReelLibraryViews}`; `App/SiloUI/` removed. Sports LIVE NOW shelf + guide Now chrome.

### Round 4 — 2026-12-30 (`ccac3fe`)

Series episode chrome + detail screens (`SeriesDetailViews`, `MediaDetailView`, `IPTVVODViews`, `TrendingDetailView`).

### Round 5 — 2026-12-30 (`edc5fa1`)

Browse / Movies / catalog source (`HomeFeedViews` → `HayReelBrowseViews`, `MoviesTabView`, `MediaCatalogSourceView`). Sports MY TEAMS / MY LEAGUES.

### Round 6 — 2026-12-30 (`1639599`)

HomeView extracted to `HayReelHomeView.swift` (HayReel chrome, Universal Home data pipeline kept). `AppViews.swift` Silo notice removed. Zero Swift files retain `Adapted from Silo`.

### Round 7 — 2026-12-30 (`d58a36e`)

Sports + Live TV parity: Home sports cards deep-link to the exact game in Sports Hub; LIVE/score Home cards; hub UPCOMING/FINAL shelves + period chrome; Guide jump-to-now from Home/header.

### Round 8 — 2026-12-30

Sports Details/pregame: countdown + venue/broadcast pregame panel, pinned score header, team-filtered box score, numeric team-stat bars, favorite stars on score cards. Live TV: Guide Now / Home Guide jump lands on the playing channel row; favorites quick-tune rail above the grid.

### Round 9 — 2026-12-30

Sports standings tables (ESPN v2, league-filtered, collapsible groups, favorite-from-row) + watching chrome: NOW WATCHING strip, other live same-league rail, Details “IN THE TABLE” matchup rows.

### Round 10 — 2026-12-30

Downloads hub (queue/store, Settings hub, detail Download action, local playback prefer) + Live TV Guide favorites rail Now-program chrome.

### Round 11 — 2026-12-30

Watch Together: nearby Multipeer sessions (join code, host/guest roster, play/pause/seek sync), Settings hub, detail Together action, fullscreen chrome.

### Round 12 — 2026-12-30

Requests hub: Overseerr/Jellyseerr-compatible connect + search + queue, local drafts, Settings entry, detail Request action.

### Round 13 — 2026-12-30

Listen hub: audiobooks + podcasts preview catalog, continue listening, favorites, chapter/episode detail, resume progress persistence, Settings entry. Provider audio libraries plug in via `applyCatalog` later.

### Round 14 — 2026-12-30

Story captions (formerly labeled with Silo's Understory name): placeholder generated cues only, no real provider. User-visible entry points hidden in build 24 until a real HayReel implementation exists; dormant code retained, no Silo code.

### Round 15 — 2026-12-30

Notifications: local alerts for favorite-team Sports tip-offs, favorite Live TV program starts, download ready/fail, and request approved/available. Settings hub + in-app inbox; schedules rebuild from Sports Hub + IPTV favorites/EPG.

### Round 16 — 2026-12-30

Rooms-style Home: Living Room / Theater / Sports Den / Kids (plus custom). Room switcher on Home chrome; per-room shelf hides + kids-safe mask layered on Customize Home. Settings hub.

### Round 17 — 2026-12-30

Retired temporary `Silo*` UI typealiases / font migration aliases; call sites use `HayReel*` names. `SiloUIPresentationTests` → `HayReelUIPresentationTests`. Live TV guide polish: channel-column Now title chrome; favorites quick-tune rail shows Now progress. Provider/native Silo adapter names unchanged.

### Round 18 — 2026-12-30

Sports watching chrome: Watch / Game / Stats / News tabs (Kyro X Feed/Game/Stats/News behavior), pregame/key-player leaders, tennis set lines on score cards. Live TV guide: Recently Watched quick-tune rail with Now title + progress alongside Favorites.

### Round 19 — 2026-12-30

Sports Live Now match confidence (high/medium/low evidence ranking, Watch captions, score-card match line) + automatic stream failover on startup failure. Live TV Home/guide tune uses the same failover within the current route. Feature parity moved: Sports Live Now matching/playback recovery; Live TV failed-tune recovery.

### Round 20 — 2026-12-30

Sports Live Now diagnostics panel (active stream rank/confidence/evidence, failover note, score age) under Watch; pinned-score header shows refresh age; live-watch feed/detail poll every 30s (idle 120s) with soft detail refresh. Feature parity moved: Sports watching score freshness + stream diagnostics chrome.

### Round 21 — 2026-12-30

Live TV guide Now-row polish (channel-column + quick-tune remaining time + progress) and failed-tune banner (Retry / Try next / Dismiss) after failover exhaustion; watch-player Try another stream + failover note. `HayReelLiveTVPresentation` helpers; coordinator keeps final live error for banners. Feature parity moved: Live TV tune recovery chrome + Now-row progress.

### Round 22 — 2026-12-30

Live TV NOW PLAYING sticky strip while browsing Home/Guide/Channels with mini or PiP live playback (hidden under the watch cover). Return opens watch; Guide jumps to the playing channel row; play/pause + stop. Presentation helpers + host tests. Feature parity moved: Live TV continue-watching chrome while browsing the guide.

### Round 23 — 2026-12-30

Live TV watch HUD (LIVE badge, channel, ON NOW title/remaining, progress) on the inline player + vertical swipe channel zap; `previousPlayableChannel` helper. Sports schedule Yesterday/Today/Tomorrow chips + Jump to Live (DatePicker kept for other days). Feature parity moved: Live TV playback chrome / zap; Sports schedule browsing.

### Round 24 — 2026-12-31

Fullscreen Live TV HUD via `LiveTVProgramSurface` on `PlaybackCoordinator` (IPTVService pushes EPG; player chrome reads it). Fullscreen shows LIVE + channel + ON NOW/remaining + progress; system Now Playing prefers programme title. Feature parity moved: Live TV fullscreen playback chrome.

### Round 25 — 2026-12-31

Sports Hub News cards (summary / byline / relative publish time) + structured player box-score table from ESPN section names. Live TV watch HUD (inline + fullscreen) shows UP NEXT from the program surface. Feature parity moved: Sports news/box-score depth; Live TV playback Up Next chrome.

### Round 26 — 2026-12-31

Live TV guide Up Next cues: shared `GuideNowCue` / timed `upNextCaption` helpers; grid channel column, favorites/recent quick-tune rails, NOW PLAYING strip, and list rows show following programme title/time. Sports: news cards expose open-article chrome + VoiceOver; standings auto-expand favorite groups and keep a collapsed top/favorite preview. Feature parity moved: Live TV guide Up Next browsing; Sports news deep-link polish + standings skim.

### Round 27 — 2026-12-31

Live TV guide Then cues: `thenProgram` / `thenCaption` + `GuideNowCue.then`; On Now program cells show Then; UP NEXT / THEN badges on upcoming cells; channel column, quick-tune rails, list rows, NOW PLAYING strip, and watch HUDs (inline + fullscreen) include Then. Sports Hub league news shelf: ESPN `/news` fetch + mapping, store load/stale/error, league-scoped shelf under Standings. Feature parity moved: Live TV guide Then browsing; Sports league headlines shelf.

### Round 28 — 2026-12-31

Live TV channel zap HUD peek: drag progress + adjacent-channel card (NEXT/PREVIOUS + On Now) on inline watch; settle card after swipe or prev/next; fullscreen live vertical swipe zaps with the same peek (brightness gesture stays on VOD). Sports Hub league news: favorite-team name extract + mention match, prioritize favorites, All / My teams filter chips, YOUR TEAM card badge. Feature parity moved: Live TV zap chrome; Sports favorite-team headlines.

## Current audit and scoped replacement

The old `Adapted from Silo` header count is not evidence of independence. iOS still compiles
direct Build 111 Live TV ports. The linked AetherEngine is the upstream 8.0.0 release, not the
Silo fork (see `Legal/THIRD_PARTY_NOTICES.txt`).

### Silo text comparison and rewrite — 2027-01-01 (iOS)

Every iOS Swift source was compared, comments stripped, with public `Silo-Server/silo-apple`
at `b4e4855`. Correction: `HayReelDetailComponents.swift` carried a "not adapted from Silo"
header that was wrong; it held renamed Silo passages. Replaced:

- `HayReelDetailComponents.swift`: action row and its layout, section header, facts list.
- `HayReelTokens.swift` scaled font; `HayReelSeriesDetailViews.swift` season chips.
- `HayReelDetailPresentation.swift`: credit, title-split and episode-number text.
- `ArtworkRequestKey.swift` identity rules; `ArtworkDecoding.swift` decoded-size lookup.

The old code was cut out first, then written from behaviour descriptions by an agent told not to
open the old code, Git history or any donor tree. The scaled font, the Jellyfin query sort and the
`HayReelCards.swift` error view were finished by the reviewing agent, who had seen both versions.
The remaining matches are short runs (under 50 tokens) judged to be ordinary Swift or Apple API use.

This is a text comparison, not legal clearance. It does not cover structural similarity, tvOS,
code written in the AGPL-licensed Kyro repository (Live TV), or earlier commits and builds.

iOS replaced the channel-search control and embedded guide list row with HayReel views using
the existing binding and row contracts. This did not replace the surrounding Home, guide grid,
watch views, or domain model ports. Jellyfin and Silo compatibility are now separate provider
types sharing one MediaBrowser implementation, not separate playback engines or catalogs.
Keep `Legal/Silo/` for the historical builds and unresolved current obligations.

## Cohesion pass — 2027-01-01

Chrome surfaces, primary text, and borders now read `HayReelColor` through `KyroTheme`'s color accessors. Accent, highlight, and burgundy still follow the Settings accent so buttons, the wordmark, and the player keep one accent. Home library titles push `HayReelUnifiedDetail` on the Home stack (the same cinematic pages Movies uses) instead of a nested sheet. Streaming-service matches push inside that sheet. Settings destinations use `HayReelSettingsLinkStyle`. Sheets for Customize Home, Rooms, Add Source, and Sports channel choice use `haySheetChrome()`. Sports hides the system bar the way the other tabs do. Mini-player show/hide and the Live TV now-playing strip use `HayReelMetrics.Motion`.

Dormant story-caption code was removed. Nothing in Settings, Home, or the player presented it: `Domain/HayReelUnderstory.swift`, `App/HayReelUnderstoryHubView.swift`, `Services/HayReelUnderstoryStore.swift`, `Tests/HayReelUnderstoryTests.swift`, and the unread `AppViewModel.understory` store. Orphaned `UserDefaults` keys `hayreel.ios.understory.preferences` and `hayreel.ios.understory.lastSessionMediaID` may still exist on devices; they are unread.

### Still compiled, not replaced

Not clearance. Donor record: `docs/live-tv-restoration.md` and `docs/build-input-provenance.md` (Current donor lineage). Kyro-original Build 111 at `840a9406807043bf81a235b17f054ce6850efd02`, inside an AGPL tree, not upstream Silo UI. Playback and Silo/Jellyfin/IPTV connect were not rewritten. `Tests/Build111LiveTVTests.swift` locks the donor metrics.

- `CubbieStreamPlayerLab/App/Build111LiveTVHome.swift` — Live TV Home rails, hero, categories, empty states. `HayReelHomeView` draws `Build111LiveTVContinueCard` from this file.
- `CubbieStreamPlayerLab/App/Build111LiveTVWatchDetailsView.swift` and `App/Build111LiveTVWatchGuide.swift` — Details and embedded Guide under the pinned player. `PlaybackCoordinator` still owns the session.
- `CubbieStreamPlayerLab/App/IPTVGuideViews.swift` — guide grid row and program cells.
- `CubbieStreamPlayerLab/App/IPTVGuideListView.swift` — 96-row guide list cache. The row view in `Build111LiveTVGuideListRow.swift` is already a HayReel replacement.
- `CubbieStreamPlayerLab/App/IPTVViews.swift` — Classic Home, browser, and the channel `fullScreenCover`. The cover is still a separate full-screen layer over the tab; replacing it with a push needs a device pass for zap, PiP, and dismiss-on-mini.
- `CubbieStreamPlayerLab/Domain/Build111LiveTVHomeLayout.swift`, `Domain/Build111LiveTVWatchDetails.swift`, `Domain/LiveTVClassicNavigation.swift`, `Domain/IPTVGuideLayout.swift` — selection, airings, modes, and guide geometry, including Build 111 compact metrics. `IPTVGuideLayout.swift` is also shared with tvOS.
- `CubbieStreamPlayerLab/App/Build111LiveTVAdapter.swift` from the accent and brand types downward — brand fallback and the inline fullscreen/PiP pill. The channel search field above that is already HayReel.

Legal notices in `Legal/Silo/` and `Legal/THIRD_PARTY_NOTICES.txt` stay. Provider adapters (`SiloMediaServerAdapter`, native Silo clients, `NativeSiloConnectView`) stay; they are optional server interoperability.

## Next

Provider-backed Listen catalogs; Live TV channel watch as a push instead of `fullScreenCover` (needs a device pass); Live TV zap number entry / OSD; Sports Hub team-specific news deep link from Home. A story-caption feature, if it returns, is new HayReel work.
