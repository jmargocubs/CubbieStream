# Silo AGPL adaptation: provenance, obligations, risks

Status: engineering record, not legal advice. **Have counsel review before any distribution
(including private/TestFlight/Nullsign sideloading).** Build 3 authorized layout adaptation of the
Home/Movies/Series screens. **Build 4 (2026-11-23): the user approved direct reuse of Silo source code
(AGPL-3.0-or-later) for this personal-use project**, superseding the earlier "no AGPL code before
approval" gate in `AGENTS.md` and `parallel-workstreams-contract.md` for the browsing and detail UI.
Donor-to-file mapping: `docs/build4-silo-ui-mapping.md`.
Build 15's additional artwork adaptations from the original Build 111
revision are listed in [Build 15 regression notes](build15-regression-notes.md).

**HayReel clean-room (2026-12-30):** Round 1 replaced the foundation adapted files listed in
`PROVENANCE.md` with original HayReel code. Track remaining adapted UI there; this document's table
below is historical for the Build 4 mapping.

## Source
- Donor (read-only): `jmargocubs/Kyro`, branch `kyro/branding-asset-prep`, commit
  `ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca` (local `/Users/paolazanetti/.t3/scratch/kyro-silo`).
- Root `LICENSE`: GNU AGPL v3 (unmodified FSF text, 619 lines). `README.md`: "AGPL-3.0-or-later with
  an additional permission under AGPL section 7" (`APPSTORE-EXCEPTION.md`: App Store/TestFlight
  distribution permitted despite signing/DRM terms; source obligations unchanged; recipient may
  remove the permission). Copyright line: "Copyright (C) 2026 Silo Media L.L.C. and contributors".
- Per-file headers: the donor files carry **no** per-file copyright/licence headers (only a few
  unrelated files do, e.g. XMLTVParser). Notice therefore comes from the root LICENSE/README.
- `iosApp/iosApp/Assets.xcassets/NOTICE` + `TRADEMARK.md`: Silo logos, wordmark, icons are
  trademarks/all-rights-reserved of Silo Media L.L.C., **not** AGPL, must be removed from forks.

## What was reused

**Correction:** earlier revisions of this record said the adaptation was "code rewritten, nothing
pasted wholesale". That was accurate for Build 3 but is **no longer true**. From Build 4, Silo
SwiftUI source is copied and modified: view bodies, layout constants, modifiers, layouts and
presentation rules were taken from the donor files below and edited to compile against Kyro X
(`MediaItem` instead of `SectionItem`/`BrowseItem`/`ItemDetail`/`EpisodeListItem`/`Season`, Kyro X
artwork loaders instead of `AsyncImageView`, closures instead of `AppRouter`). Each file starts with a
header naming its donor paths and "Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo
Media L.L.C. and contributors", plus the modification date.

| Kyro X file | Donor source (path under `iosApp/iosApp/`) | Reuse |
|---|---|---|
| `App/SiloUI/SiloTokens.swift` | `Theme/Colors.swift`, `Theme/Typography.swift`, `Theme/SiloTheme.swift`, `Components/ProgressBar.swift`, `../DESIGN_LANGUAGE.md` | copied + modified (iPhone values; brand colours excluded) |
| `App/SiloUI/SiloArtwork.swift` | `Components/Images/AsyncImageView.swift`, `DefaultArtwork.swift`, `Screens/Home/Feed/HomeFeedKit.swift` | adapted (placeholder style, fade, art choice) over Kyro X loaders |
| `App/SiloUI/SiloCards.swift` | `Screens/Home/Feed/HomeFeedKit.swift`, `HomeFeedRow.swift`, `Components/MediaCard.swift`, `PosterSkeletons.swift`, `EmptyStateView.swift`, `ErrorView.swift`, `CatalogControlChip.swift` | copied + modified |
| `App/SiloUI/SiloLibraryViews.swift` | `Screens/Browse/LibrariesTabView.swift`, `BrowseView.swift`, `Screens/Collections/CollectionsView.swift`, `CollectionDetailView.swift` | copied + modified (selector, picker, tab chips); Recommended/Collections rebuilt over Kyro X data |
| `App/MoviesTabView.swift` | `Screens/Browse/BrowseView.swift` (`LibraryPageTabSelector`, `LibraryRecommendedView.content`), `Screens/Home/SectionRow.swift`, `Components/MediaRow.swift`, phone still treatment via `Screens/Home/Feed/HomeFeedRow.swift` | Pass 2: adapted capsule selector and lazy section composition; reuses donor-derived poster, collection, artwork, and resume presentation over the unified movie index |
| `App/SiloUI/SiloDetailComponents.swift` | `Screens/Detail/Phone/PhoneDetailHero.swift`, `PhoneDetailActions.swift`, `PhoneDetailActionRow.swift`, `PhoneSectionHeader.swift`, `PhoneCastRail.swift`, `PhoneDetailFactsSection.swift` | copied + modified |
| `App/HomeFeedViews.swift` | `Screens/Browse/BrowseView.swift`, `CatalogGrid.swift`, `FilterView.swift`, `Components/CatalogControlChip.swift` | copied + modified (browse grid, control bar, chips, filter sheet) |
| `App/AppViews.swift` (`HomeView` only) | `Screens/Home/HomeView.swift`, `Feed/HomeFeedRow.swift` | adapted (header, runway, states); protected player views in the same file are untouched |
| `App/MediaCatalogSourceView.swift` | `Screens/Browse/LibrariesTabView.swift` | adapted |
| `App/MediaDetailView.swift` (presentation only) | `Screens/Detail/MovieDetailContent.swift`, `SeriesDetailContent.swift` | adapted composition; Kyro X loading/playback logic unchanged |
| `App/SeriesDetailViews.swift` | `Screens/Detail/Phone/PhoneSeasonChips.swift`, `PhoneEpisodeRail.swift`, `PhoneEpisodeCarousel.swift`, `PhoneEpisodeRailSkeleton.swift`, `SeriesDetailContent.swift` | copied + modified |
| `App/IPTVVODViews.swift` (presentation) | `Screens/Browse/BrowseView.swift`, `Screens/Detail/*` | adapted via the shared components |
| `App/TrendingDetailView.swift` (one header) | `Screens/Detail/Phone/PhoneSimilarRail.swift` | header only |
| `Domain/SiloDetailPresentation.swift` | `Screens/Detail/Phone/PhoneHeroMetadata.swift`, `DetailPlayLabel.swift`, `Phone/PhoneDetailFactsSection.swift`, `Components/MediaTextFormatting.swift` | copied + modified rules |
| `Domain/SiloBrowsePresentation.swift` | `Screens/Browse/BrowseView.swift`, `Filtering/CatalogSortKey.swift`, `Filtering/CatalogFilterState.swift`, `LibrariesTabView.swift`, `Home/Feed/HomeFeedRow.swift` | adapted |
| `Domain/SiloArtworkPlan.swift` | `Home/Feed/HomeFeedKit.swift`, `Detail/Phone/PhoneDetailHero.swift`, `Components/Images/DefaultArtwork.swift` | adapted |
| `Domain/HomeFeedModel.swift` | `Screens/Home/Feed/HomeFeedKit.swift` (`HomeFeedMetrics`, `HomeFeed`, `HomeFeedMeta`); `Screens/Home/SectionRow.swift` | Build 3 adaptation (+ `siloSecondLine`, Build 4) |
| `App/SeriesDetailPresentation.swift` | `Components/EpisodeCardCaption.swift`, `Phone/PhoneEpisodeFormatting.swift`, `SeriesEpisodeWindow.swift`, `SeriesSeasonSelection.swift`, `Phone/PhoneSeasonChips.swift` | Build 3 adaptation (+ NOW VIEWING tag, Build 4) |
| `App/HomeCardPresentation.swift` | `Screens/Home/Feed/HomeFeedKit.swift`, `Components/EpisodeCardCaption.swift` | Build 3 adaptation |
| `Domain/LibraryBrowseSource.swift`, `LibraryBrowseQuery.swift`, `LibraryBrowseCapabilities.swift` | — | Kyro X original (no Silo code) |

Still **not** used from the donor: Silo networking, server/DB models, auth, player, AetherEngine glue,
Watch Party, downloads, requests, audiobooks, spoiler/translation/theme-music features, tvOS/macOS
layouts, and **any** logo, wordmark, icon or `Assets.xcassets` image (trademarks). Kyro X branding
(name "Kyro X", silver/red KX mark, bundle id `com.cubbiestream.kyrox`) is unchanged.

## Notices preserved in the app
`Legal/Silo/{LICENSE,APPSTORE-EXCEPTION.md,NOTICE.txt}` and a paragraph in
`Legal/THIRD_PARTY_NOTICES.txt` (the `Legal` folder is a bundled explicit folder). Per-file
provenance headers are in every adapted Swift file listed above.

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
- With Build 4 the app contains copied Silo source, so it is unambiguously a work "based on" Silo;
  conveying any build triggers the obligations above for the whole app.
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
