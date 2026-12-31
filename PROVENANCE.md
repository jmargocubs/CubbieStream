# HayReel provenance (iOS clean-room)

Status: replacing Silo-adapted UI with original HayReel components. Behavior/API contracts only — no Silo or Kyro X fork code copied.

## Done (Round 1 — 2026-12-30)

Replaced with HayReel originals (temporary `Silo*` typealiases for unreplaced screens):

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

## Remaining adapted (`Adapted from Silo` / presentation-adapted)

12 files, ~8330 lines:

`App/SiloUI/{SiloArtwork,SiloCards,SiloDetailComponents,SiloLibraryViews}.swift`,
`App/{AppViews,HomeFeedViews,MoviesTabView,MediaDetailView,MediaCatalogSourceView,SeriesDetailViews,IPTVVODViews,TrendingDetailView}.swift`.

Legal notices under `Legal/Silo/` stay until those adapted screens are gone.

## Feature parity note

Round 1 is foundation only (tokens, artwork plan, home/browse/detail/series presentation). Live TV guide grid and Sports Hub shelves are the next product polish target after the next SiloUI chrome slice.
