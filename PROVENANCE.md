# HayReel provenance (iOS clean-room)

Status: replacing Silo-adapted UI with original HayReel components. Behavior/API contracts only — no Silo or Kyro X fork code copied.

## Done

### Round 1 — 2026-12-30 (`8dccf24`)

Foundation tokens, artwork plan, browse/detail presentation, home card + series presentation → HayReel. AetherEngine → `jmargocubs/AetherEngine` @ `420ceccb`.

### Round 2 — 2026-12-30 (`d112034`)

`SiloArtwork` / `SiloCards` → `HayReelUI/{HayReelArtwork,HayReelCards}`.

### Round 3 — 2026-12-30 (`1b2fd22`)

`SiloDetailComponents` / `SiloLibraryViews` → `HayReelUI/{HayReelDetailComponents,HayReelLibraryViews}`; `App/SiloUI/` removed. Sports LIVE NOW shelf + guide Now chrome.

### Round 4 — 2026-12-30

Series episode chrome + detail screens moved onto HayReel:

| Removed / cleared adapted file | HayReel replacement / status |
|---|---|
| `App/SeriesDetailViews.swift` | `App/HayReelUI/HayReelSeriesDetailViews.swift` |
| `App/MediaDetailView.swift` | rewritten on HayReel detail chrome (playback logic kept) |
| `App/IPTVVODViews.swift` | rewritten on HayReel detail/browse chrome |
| `App/TrendingDetailView.swift` | Silo header removed; HayReel section header |

Feature parity: detail/episode rail now uses HayReel season underline chips, compact still cards with corner Play, left current accent.

## Remaining adapted (`Adapted from Silo`)

4 files, ~4943 lines:

`App/{AppViews,HomeFeedViews,MoviesTabView,MediaCatalogSourceView}.swift`.

Legal notices under `Legal/Silo/` stay until those screens are gone.

## Next

HomeFeedViews + MoviesTabView (browse/home presentation), then HomeView slice inside AppViews.
