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

### Round 2 — 2026-12-30 (`d112034`)

Moved artwork + card chrome into HayReel-owned modules; removed Silo provenance headers; restyled placeholder, watched mark, still play affordance, grid gaps; temporary `Silo*` typealiases remain for unreplaced screens.

| Removed adapted file | HayReel replacement |
|---|---|
| `App/SiloUI/SiloArtwork.swift` | `App/HayReelUI/HayReelArtwork.swift` |
| `App/SiloUI/SiloCards.swift` | `App/HayReelUI/HayReelCards.swift` |

### Round 3 — 2026-12-30

Replaced remaining SiloUI detail + library modules; emptied `App/SiloUI/`. Fresh HayReel detail hero (short banner, left title, chip metadata, Read more overview, squircle cast, soft fact cards) and library chrome (icon selector, underline tabs, recommended/collections). Temporary `Silo*` typealiases keep unreplaced screens compiling.

| Removed adapted file | HayReel replacement |
|---|---|
| `App/SiloUI/SiloDetailComponents.swift` | `App/HayReelUI/HayReelDetailComponents.swift` |
| `App/SiloUI/SiloLibraryViews.swift` | `App/HayReelUI/HayReelLibraryViews.swift` |

Feature parity: Sports Hub gained LIVE NOW horizontal score tiles + SCOREBOARD list; Live TV guide Now control restyled to HayReel chrome.

## Remaining adapted (`Adapted from Silo` / presentation-adapted)

8 files, ~6439 lines:

`App/{AppViews,HomeFeedViews,MoviesTabView,MediaDetailView,MediaCatalogSourceView,SeriesDetailViews,IPTVVODViews,TrendingDetailView}.swift`.

Legal notices under `Legal/Silo/` stay until those adapted screens are gone.

## Feature parity note

Live TV guide grid and Sports Hub shelves are the active polish target. Next clean-room slice: MediaDetail / SeriesDetailViews (now on HayReel detail chrome) or HomeFeedViews / MoviesTabView.
