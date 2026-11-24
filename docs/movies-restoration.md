# iPhone Movies restoration

Visual reference inspected read-only: `jmargocubs/Kyro` at
`ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca`, under `iosApp/iosApp`.

| Donor reference | Existing Kyro X presentation reused |
| --- | --- |
| `Kyro/IPTVVOD/KyroUnifiedBrowseView.swift`, `Components/PosterGridLayout.swift`, `Components/MediaCard.swift` | One source-neutral scrolling library, `SiloPosterGrid`, `SiloGridPosterCard`, poster skeletons and empty states. One title/year caption, owned by the card. |
| `Screens/Browse/LibrariesTabView.swift`, `BrowseView.swift`, `CatalogGrid.swift`, `FilterView.swift` | `SiloLibraryPageControls`, source picker, tab and sort/filter chips. Search stays local to Movies; All Libraries merges connected sources. |
| `Screens/Collections/CollectionsView.swift`, `CollectionDetailView.swift` | `SiloCollectionCard`, shown when an adapter supports collections. Membership is matched against exact movie availability IDs, and movie details remain unified. |
| `Screens/Detail/MovieDetailContent.swift`, `Screens/Detail/Phone/PhoneDetailHero.swift`, `PhoneSimilarRail.swift` | `SiloDetailPageSurface`, `SiloDetailHero`, existing scroll-driven navigation chrome, play pill, named actions, cast/facts, and a related rail for exact TMDB matches in the catalog. |

No new donor source was copied. Existing adapted components and their provenance are
documented in `silo-agpl-compliance.md`. The Movies-specific routing, query, and playback
glue are new Kyro X code. The unified index does not contain artwork URLs, credentials,
or provider-specific folder membership; the selector offers unified or provider scope.
Date-added order uses indexed metadata when present; older snapshots and providers with
no date sort after dated titles until an ordinary source refresh supplies it. Folder
selection within a server, and donor-only personal or trailer actions not supported by
the unified adapter interface, are not fabricated.
