# HayReel provenance (iOS clean-room)

Status: replacing Silo-adapted UI with original HayReel components. Behavior/API contracts only — no Silo or Kyro X fork code copied.

## Done

### Round 1 — 2026-12-30 (`8dccf24`)

Foundation tokens, artwork plan, browse/detail presentation, home card + series presentation → HayReel. AetherEngine → `jmargocubs/AetherEngine` @ `420ceccb`.

### Round 2 — 2026-12-30 (`d112034`)

`SiloArtwork` / `SiloCards` → `HayReelUI/{HayReelArtwork,HayReelCards}`.

### Round 3 — 2026-12-30 (`1b2fd22`)

`SiloDetailComponents` / `SiloLibraryViews` → `HayReelUI/{HayReelDetailComponents,HayReelLibraryViews}`; `App/SiloUI/` removed. Sports LIVE NOW shelf + guide Now chrome.

### Round 4 — 2026-12-30 (`ccac3fe`)

Series episode chrome + detail screens moved onto HayReel (`SeriesDetailViews`, `MediaDetailView`, `IPTVVODViews`, `TrendingDetailView`).

### Round 5 — 2026-12-30

Browse / Movies / catalog source clean-room + Sports Hub favorites:

| Removed / cleared adapted file | HayReel replacement / status |
|---|---|
| `App/HomeFeedViews.swift` | `App/HayReelUI/HayReelBrowseViews.swift` |
| `App/MoviesTabView.swift` | rewritten on HayReel chrome (playback/catalog logic kept) |
| `App/MediaCatalogSourceView.swift` | rewritten on HayReel library chrome |

Feature parity: Sports Hub MY TEAMS / MY LEAGUES shelves, LIVE Watch CTA, HayReel chrome throughout Sports Hub.

## Remaining adapted (`Adapted from Silo`)

1 file, ~3633 lines (HomeView slice only inside a larger player file):

`App/AppViews.swift` (HomeView donor-derived; player views are Kyro X original).

Legal notices under `Legal/Silo/` stay until HomeView is replaced.

## Next

HomeView slice inside AppViews → HayReel home chrome (Universal Home shelves already Kyro X / HayReel).
