# Build 4: Silo UI migration map

Donor (read-only): `jmargocubs/Kyro` @ `ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca`, local
`/Users/paolazanetti/.t3/scratch/kyro-silo`, Silo iOS SwiftUI under `iosApp/iosApp/`. Direct reuse of
Silo source (AGPL-3.0-or-later) was approved by the user for this personal-use project; every Kyro X
file containing donor-derived code carries a header naming its donor paths and
"Adapted from Silo (AGPL-3.0-or-later), Copyright (C) 2026 Silo Media L.L.C. and contributors".
See `docs/silo-agpl-compliance.md`.

Status words: **ported** = donor SwiftUI copied and adapted (types renamed, Silo models replaced by
`MediaItem`); **rebuilt** = donor behaviour re-expressed over Kyro X data because the donor depends
on Silo-only services; **not ported** = left out, with the reason.

## Design system

| Donor | Kyro X | Status |
|---|---|---|
| `Theme/Colors.swift` | `App/SiloUI/SiloTokens.swift` (`SiloColor`) | ported; brand orange/blue/red, icon field and wordmark colours omitted (trademarks) |
| `Theme/Typography.swift` | `SiloTokens.swift` (`Font.silo*`, `siloScaledFont`) | ported, iPhone values only |
| `Theme/SiloTheme.swift` | `SiloTokens.swift` (`SiloMetrics`) | ported, iPhone values only (tvOS/macOS dropped) |
| `Components/ProgressBar.swift` | `SiloProgressBar` | ported |
| `DesignSystem/SiloGlass.swift` | `SiloGlassCapsule` | rebuilt with system material |
| `Theme/SiloButtonStyles.swift` | `SiloPrimaryButtonStyle`, `SiloSecondaryButtonStyle` | rebuilt (inverted white pill per DESIGN_LANGUAGE.md) |
| `Components/Images/AsyncImageView.swift`, `DefaultArtwork.swift` | `App/SiloUI/SiloArtwork.swift` (`SiloURLArtwork`, `SiloItemArtwork`, `SiloArtworkPlaceholder`) | rebuilt on Kyro X loaders (`ArtworkDecoding`, TMDB catalog, public-URL loader for IPTV); thumbhash not available |
| `Components/EmptyStateView.swift`, `ErrorView.swift` | `SiloEmptyStateView`, `SiloErrorView` (`SiloCards.swift`) | ported (router-based recovery actions dropped) |
| `Components/PosterSkeletons.swift` | `SiloPosterSkeletonCard`, `SiloPosterRowsSkeleton` | ported (+ still row first) |
| `Components/CatalogControlChip.swift` | `SiloControlChip` | ported |

## Home

| Donor | Kyro X | Status |
|---|---|---|
| `Screens/Home/HomeView.swift` | `App/AppViews.swift` `HomeView` | ported structure: floating header (Kyro X wordmark, search, settings) over a clear runway, LazyVStack feed, skeleton/error/empty, pull to refresh. Silo router/profile/requests/offline pill not ported |
| `Screens/Home/Feed/HomeFeedRow.swift` | `App/SiloUI/SiloCards.swift` `SiloFeedRow` | ported (rail with gutter content margins, unclipped scroll, load-more cell) |
| `Feed/HomeFeedKit.swift` `HomePosterCard`, `HomeStillCard`, `HomeWatchedCheck`, `HomeSectionHeader` | `SiloHomePosterCard`, `SiloHomeStillCard`, `SiloWatchedCheck`, `SiloFeedSectionHeader` | ported; context menus, overlays, download badge, spoiler blur not ported (no Kyro X equivalent) |
| `Feed/HomeFeedKit.swift` `HomeFeedMetrics`, `HomeFeedMeta` | `Domain/HomeFeedModel.swift` (+ `siloSecondLine`) | earlier Build 3 adaptation, extended |
| `HomeViewModel.swift` (server sections) | `HomeFeedPlanner` over `LibraryService.discoveryRows` / `nextUpEpisodes` | rebuilt: Kyro X providers have no server "sections" API |

## Movies / TV Shows

| Donor | Kyro X | Status |
|---|---|---|
| `Screens/Browse/LibrariesTabView.swift` (`LibrarySelectorButton`, `LibraryPickerSheet`, header stack, per-tab content) | `App/MediaCatalogSourceView.swift`, `App/SiloUI/SiloLibraryViews.swift` (`SiloLibrarySelectorButton`, `SiloSourcePickerSheet`, `SiloLibraryPageControls`) | ported; "libraries" are Kyro X catalogs (media server, each Xtream VOD provider), never merged |
| `BrowseView.swift` `LibraryPageTab`, `LibraryPageTabSelector` | `Domain/SiloBrowsePresentation.swift` `SiloLibraryTab`; `SiloLibraryTabSelector` | ported; tabs offered only where the source supports them (IPTV: Library only; Collections: Movies on MediaBrowser servers) |
| `BrowseView.swift` (Library tab), `CatalogGrid.swift`, `Components/PosterGridLayout.swift`, `Components/MediaCard.swift` | `App/HomeFeedViews.swift` `LibraryBrowseScreen`; `SiloGridPosterCard`, `SiloPosterGrid` | ported: control bar, active chips with remove, 3-column grid (8/12 spacing), skeleton first page, empty reasons, Clear filters, load-more |
| `FilterView.swift`, `Filtering/CatalogFilterState.swift`, `CatalogSortKey.swift` | `SiloFilterSheet`; `LibrarySort.siloLabel/siloDirectionLabel`, `LibraryBrowseQuery.siloChips/removing` | ported for the facets Kyro X providers support (watch status, genre/category); Silo resolution/dynamic-range/people/studio facets not available |
| `BrowseView.swift` `LibraryRecommendedView` | `SiloRecommendedView` + `SiloRecommendedPlan` | rebuilt: Continue Watching (kind-filtered), Next Up (TV), Recently Added, Unwatched, Top Rated, Latest Releases, up to 4 genre rows, all from provider queries |
| `Screens/Collections/CollectionsView.swift`, `CollectionDetailView.swift` | `SiloCollectionsView`, `SiloCollectionDetailView`, `SiloCollectionCard` | rebuilt over new optional `MediaServerAdapter.collections` (MediaBrowser BoxSets) |
| IPTV VOD (Kyro X only) | `App/IPTVVODViews.swift` | same Silo grid/detail components with the public-URL artwork loader; inline Silo search field |

## Details

| Donor | Kyro X | Status |
|---|---|---|
| `Screens/Detail/MovieDetailContent.swift`, `SeriesDetailContent.swift` (compact iPhone layout) | `App/MediaDetailView.swift` | ported composition: surface → hero(actions, overview, credit) → episodes (series) → Cast & Crew → Details → More Like This. Kyro X data loading, session guards, verified Next Up/premiere policy and playback path unchanged |
| `Phone/PhoneDetailHero.swift` (`PhoneDetailPageSurface`, `PhoneDetailParallaxArtwork`, compact header, `PhoneDetailOverview`, `PhoneHeroTitle`, logo title) | `App/SiloUI/SiloDetailComponents.swift` (`SiloDetailPageSurface`, `SiloDetailHero`, `SiloDetailOverview`, `SiloHeroTitle`, `SiloLogoTitle`) | ported; tint sampling, grain, iPad/split/Mac layouts, ratings providers, advisory badges not ported |
| `Phone/PhoneHeroMetadata.swift`, `DetailPlayLabel.swift`, `PhoneDetailFactsSection.swift` (`DetailFacts`) | `Domain/SiloDetailPresentation.swift` | ported rules over `MediaItem` + TMDB credit names; content rating, studios, networks, air dates, quality chips omitted (no provider data) |
| `Phone/PhoneDetailActions.swift`, `PhoneDetailActionRow.swift` | `SiloPrimaryPillButton`, `SiloLabeledAction(Row/Layout/Columns)` | ported; actions are Start Over, Episodes, Cast, Details (Silo's Favorite/Watchlist/Watched/Download need write APIs Kyro X does not have) |
| `Phone/PhoneSectionHeader.swift`, `PhoneCastRail.swift` | `SiloDetailSectionHeader`, `SiloCastRail` | ported; TMDB cast opens `PersonDetailView`, provider cast is display-only |
| `Phone/PhoneSeasonChips.swift`, `PhoneEpisodeRail.swift`, `PhoneEpisodeCarousel.swift`, `PhoneEpisodeRailSkeleton.swift` | `App/SeriesDetailViews.swift` | ported: tap selects (NOW VIEWING, white outline) and the hero pill retargets; play button plays; scroll position follows the current episode; skeletons; retry/empty |
| `SeriesEpisodeWindow.swift` (`orderedSeasons`), `SeriesSeasonSelection.swift`, `Components/EpisodeCardCaption.swift` | `App/SeriesDetailPresentation.swift` | Build 3 adaptation, extended with NOW VIEWING tag |
| `Phone/PhoneSimilarRail.swift` | `RelatedTitlesSection` (Kyro X TMDB) with Silo header | header only; Silo's server recommendations API not available |

## Not migrated (and why)

- Silo networking, models, database, auth, player, Watch Party, downloads, requests, audiobooks,
  spoiler preferences, machine translation, theme music, trailers: Silo-server–specific.
- tvOS/macOS/iPad split layouts: Kyro X is iPhone-first in this build.
- Logos, wordmarks, app icons, `Assets.xcassets` (SiloMark/SiloWordmark): trademarks, never copied.

## Interface changes for integration

All additive; every provider still compiles (defaults in protocol extensions).

- `MediaModels.swift`: `MediaCollection`; `MediaItem.startingOver()`.
- `MediaServerAdapter.swift`: `supportsCollections`, `collections(session:startIndex:)`,
  `collectionItems(session:collectionID:)` — default unsupported.
- `SiloMediaServerAdapter.swift`: implements the three above via `JellyfinAPIClient.itemPage(types: "BoxSet")`
  and `items(parentID:)`.
- `LibraryService.swift`: `libraryShelf(kind:sort:genre:watchFilter:)` (does not touch grid state),
  `supportsCollections`, `collections()`, `collectionItems(_:)`.
- `IPTVVODBrowseView` gained an optional `pageControls:` parameter; `LibraryBrowseScreen` gained
  `pageControls:` and `onRefresh:`; `SeriesEpisodesSection` / `SeriesEpisodeCard` signatures changed
  (loader, current-episode selection) — only Kyro X detail screens call them.
- `KyroXRootView.swift` and `PlaybackCoordinator` were not changed.
