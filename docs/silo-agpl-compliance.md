# Silo AGPL adaptation: provenance, obligations, risks

Status: engineering record, not legal advice. **Have counsel review before any distribution
(including private/TestFlight/Nullsign sideloading).** Authorized by the user for Build 3, which
supersedes the earlier "no AGPL code before approval" gate in `AGENTS.md` and
`parallel-workstreams-contract.md` for the Home/Movies/Series screens only.

## Source
- Donor (read-only): `jmargocubs/Kyro`, branch `kyro/branding-asset-prep`, commit
  `ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca` (local `/Users/paolazanetti/.t3/scratch/kyro-silo`).
- Root `LICENSE`: GNU AGPL v3 (unmodified FSF text, 619 lines). `README.md`: "AGPL-3.0-or-later with
  an additional permission under AGPL section 7" (`APPSTORE-EXCEPTION.md`: App Store/TestFlight
  distribution permitted despite signing/DRM terms; source obligations unchanged; recipient may
  remove the permission). Copyright line: "Copyright (C) 2026 Silo Media L.L.C. and contributors".
- Per-file headers: the adapted donor files carry **no** per-file copyright/licence headers (only a
  few unrelated files do, e.g. XMLTVParser). Notice therefore comes from the root LICENSE/README.
- `iosApp/iosApp/Assets.xcassets/NOTICE` + `TRADEMARK.md`: Silo logos, wordmark, icons are
  trademarks/all-rights-reserved of Silo Media L.L.C., **not** AGPL, must be removed from forks.

## What was adapted (structure and layout; code rewritten, nothing pasted wholesale)
| Kyro X file | Donor source (path under `iosApp/iosApp/`) | What was taken |
|---|---|---|
| `Domain/HomeFeedModel.swift` | `Screens/Home/Feed/HomeFeedKit.swift` (`HomeFeedMetrics`, `HomeFeed`, `HomeFeedMeta`); `Screens/Home/SectionRow.swift` | spacing/gutter/radius/still-width metrics, 2:3 and 16:9 shapes, resume-row-uses-stills rule, "time left"/"% watched" and "S01E02 · Title" caption rules, series-name card title |
| `App/HomeFeedViews.swift` | `HomeFeedKit.swift` (`HomeSectionHeader`, `HomeStillCard`, `HomePosterCard`), `HomeFeedRow.swift`; `Screens/Browse/BrowseView.swift`, `CatalogGrid.swift` | row/header/card hierarchy, progress rail, control bar → active-filter chips → 3-up poster grid, "Clear filters" empty state |
| `App/AppViews.swift` (Home, `MediaGridView`) | `HomeView.swift` | no hero; compact header then resume-first rows |
| `Domain/LibraryBrowseSource.swift` | — | Kyro X original (seam/protocol, preferences); concept only |
| `App/SeriesDetailViews.swift`, `App/SeriesDetailPresentation.swift`, `App/MediaDetailView.swift` (episodes section) | `Screens/Detail/Phone/PhoneSeasonChips.swift`, `PhoneEpisodeRail.swift`, `PhoneEpisodeCarousel.swift`, `PhoneEpisodeRailSkeleton.swift`, `PhoneSectionHeader.swift`, `PhoneEpisodeFormatting.swift`; `Components/EpisodeCardCaption.swift`; `Screens/Detail/SeriesEpisodeWindow.swift` (`orderedSeasons`), `SeriesSeasonSelection.swift` | filled/outlined season chips that scroll to the selection, "Season N Episodes" header with trailing count, 240pt 16:9 episode stills with progress rail / watched badge / play affordance / up-next tag, "S01E02 · Title" + year/runtime captions, specials-last season order, latest-season-choice-wins loading rule |
| `App/HomeCardPresentation.swift`, watched check + labels in `App/HomeFeedViews.swift` | `Screens/Home/Feed/HomeFeedKit.swift` (`HomeWatchedCheck`, card accessibility), `Components/EpisodeCardCaption.swift` (spoken label) | watched check on finished cards, one spoken label per card with season/episode context |
Not used from the donor: Silo networking, models (`SectionItem`, `ResolvedSection`, `Season`, `EpisodeListItem`, `ItemDetail`), DB, player, theme types, logos, watch-party / personal-state menus, spoiler preferences, machine-translation labels.
Series details: the hero, primary Play/Continue control, cast, related titles and playback path of `MediaDetailView` are Kyro X's own and unchanged; only the season/episode section and the season-loading rule were replaced.

## Notices preserved in the app
`Legal/Silo/{LICENSE,APPSTORE-EXCEPTION.md,NOTICE.txt}` and a paragraph in
`Legal/THIRD_PARTY_NOTICES.txt` (the `Legal` folder is a bundled explicit folder). Per-file
provenance headers are in the adapted Swift files. Kyro X branding is unchanged.

## Obligations if a build is conveyed (even privately, to even one other person)
1. **Kyro X as a whole.** The adapted files make the Kyro X app a work "based on" the Silo program;
   AGPL §5(c) requires licensing the *whole work* under AGPL-3.0-or-later when conveyed. This is
   copyleft over Kyro X's own code too, not just the adapted files. Other components keep their
   licences (AetherEngine/FFmpeg LGPL, etc.); verify compatibility (counsel).
2. **Source offer (§6).** Every recipient of a binary (IPA, TestFlight, Nullsign) must get the
   Corresponding Source for that exact build: written offer or download access, no charge, for as
   long as the build is distributed. Includes build scripts and local modifications. Publishing is
   not required until you convey; no repo was made public or pushed here.
3. **Notices (§4–5).** Keep copyright, licence and warranty notices; mark modified files with dates
   (headers added); include the licence text (bundled).
4. **No further restrictions (§10).** Cannot impose extra terms on recipients (e.g. confidentiality
   over the source, App Store terms that forbid redistribution) beyond the Silo §7 App Store
   permission, which Silo granted for its own program; whether it covers Kyro X's combined work is
   a question for counsel.
5. **§13 network interaction.** Applies if users interact *remotely over a network with a modified
   version*; Kyro X is an on-device client talking to the user's own servers, so §13 is probably not
   triggered by the app itself, but it would be if any Kyro X server/web component serving this code
   were operated. Uncertain: counsel.
6. **Trademarks.** Do not use Silo name/logo as Kyro X's identity; referential use only.

## Risks / open questions
- Whether layout-level adaptation is "based on" the work is a legal judgment; we assume yes.
- Sources of Kyro X that are proprietary or third-party-incompatible with AGPL (TMDB terms, Simkl,
  signing/ DRM) need review before release.
- Donor files lack per-file headers, so exact upstream author attribution is "Silo Media L.L.C. and
  contributors" per APPSTORE-EXCEPTION.md only.

## Browse seam for other catalogs (e.g. paginated IPTV VOD)
(Capabilities, `browseIdentity` and `Domain/LibraryBrowseCapabilities.swift` are Kyro X original; no Silo code.)
`Domain/LibraryBrowseSource.swift` defines `LibraryBrowseDataSource` (page-oriented: loaded items,
server total, `loadPage(query, reset:)`, genres) and `App/HomeFeedViews.swift` defines
`LibraryBrowseScreen(title:kind:source:card:)`. A VOD bridge conforms an adapter to the protocol
(mapping pages to `MediaItem`) and supplies its own card closure; screens never need the whole
catalog in memory (next page requested ~6 cards from the end). `LibraryService` conforms today.

### Capabilities and reload identity
A source may override `browseCapabilities(for:)` (default `.full`) so the screen shows only the
sort / watch-state / genre-or-category controls it can serve, restores no other provider's saved
choices, and never sends an unsupported choice (`LibraryBrowseQuery.constrained(by:)`).
`LibraryBrowseCapabilities.titleOrderOnly(categories: true)` is the Xtream VOD profile (categories
for movies *and* series). `browseIdentity` (default `""`; `LibraryService` uses its session scope)
names what is browsed; the screen reloads page one when it or the query changes, never because
`isLoading` flipped. An IPTV source should return provider/kind/category/search there.
