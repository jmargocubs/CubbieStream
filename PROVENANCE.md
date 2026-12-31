# HayReel provenance (iOS clean-room)

Status: replacing Silo-adapted UI with original HayReel components. Behavior/API contracts only — no Silo or Kyro X fork code copied.

## Done

### Round 1 — 2026-12-30 (`8dccf24`)

Replaced foundation adapted files with HayReel originals (temporary `Silo*` typealiases for unreplaced screens):

| Removed adapted file | HayReel replacement |
|---|---|
| `App/SiloUI/SiloTokens.swift` | `App/HayReelUI/HayReelTokens.swift` |
| `Domain/SiloArtworkPlan.swift` | `Domain/HayReelArtworkPlan.swift` |
| `Domain/HomeFeedModel.swift` | `Domain/HayReelHomeFeed.swift` |
| `Domain/SiloBrowsePresentation.swift` | `Domain/HayReelBrowsePresentation.swift` |
| `Domain/SiloDetailPresentation.swift` | `Domain/HayReelDetailPresentation.swift` |
| `App/HomeCardPresentation.swift` | `App/HayReelHomeCardPresentation.swift` |
| `App/SeriesDetailPresentation.swift` | `App/HayReelSeriesPresentation.swift` |

AetherEngine remote: `https://github.com/jmargocubs/AetherEngine` @ `420ceccb877aea0b8f01a62d814c5afa9af989bf`.

### Round 2 — 2026-12-30

Moved artwork + card chrome into HayReel-owned modules; removed Silo provenance headers; restyled placeholder, watched mark, still play affordance, grid gaps; temporary `Silo*` typealiases remain for unreplaced screens.

| Removed adapted file | HayReel replacement |
|---|---|
| `App/SiloUI/SiloArtwork.swift` | `App/HayReelUI/HayReelArtwork.swift` |
| `App/SiloUI/SiloCards.swift` | `App/HayReelUI/HayReelCards.swift` |

Artwork loading still uses Kyro `ArtworkDecoding` / TMDB / public URL pipelines (not Silo networking).

## Remaining adapted (`Adapted from Silo` / presentation-adapted)

10 files, ~7493 lines:

`App/SiloUI/{SiloDetailComponents,SiloLibraryViews}.swift`,
`App/{AppViews,HomeFeedViews,MoviesTabView,MediaDetailView,MediaCatalogSourceView,SeriesDetailViews,IPTVVODViews,TrendingDetailView}.swift`.

Legal notices under `Legal/Silo/` stay until those adapted screens are gone.

## Feature parity note

Rounds 1–2 are clean-room foundation/chrome. Live TV guide grid and Sports Hub shelves remain the next product polish target after Detail/Library SiloUI and the adapted screens.
