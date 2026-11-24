# iPhone Movies restoration — pass 2

Original iPhone source inspected read-only: `jmargocubs/Kyro` at
`ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca`, under `iosApp/iosApp`.

| Donor reference | Movies presentation reuse |
| --- | --- |
| `Kyro/IPTVVOD/KyroUnifiedBrowseView.swift`, `Components/PosterGridLayout.swift`, `Components/MediaCard.swift` | One source-neutral scrolling library, `SiloPosterGrid`, `SiloGridPosterCard`, poster skeletons and empty states. One title/year caption, owned by the card. |
| `Screens/Browse/BrowseView.swift` (`LibraryPageTabSelector`, `LibraryRecommendedView.content`), `Screens/Home/SectionRow.swift`, `Components/MediaRow.swift` | Adapted iPhone capsule controls, lazy vertical sections with horizontally scrolling rails, and section expansion. The title is Movies plus unique count, not a library selector. Continue Watching uses the donor Home feed's still dimensions, play badge and progress treatment; the play badge resumes through the shared detail route. |
| `Screens/Browse/CatalogGrid.swift`, `FilterView.swift` | Reuse `SiloPosterGrid`, `SiloGridPosterCard`, sort and filter chips on the fully paginated unified catalog. Search opens in Browse. |
| `Screens/Collections/CollectionsView.swift`, `CollectionDetailView.swift` | `SiloCollectionCard`, shown when an adapter supports collections. Membership is matched against exact movie availability IDs, and movie details remain unified. |
| `Screens/Detail/MovieDetailContent.swift`, `Screens/Detail/Phone/PhoneDetailHero.swift`, `PhoneSimilarRail.swift` | `SiloDetailPageSurface`, `SiloDetailHero`, existing scroll-driven navigation chrome, play pill, named actions, cast/facts, and a related rail for exact TMDB matches in the catalog. |

Existing donor-derived components, copyright, license and source obligations are documented
in [silo-agpl-compliance.md](silo-agpl-compliance.md). No donor networking, authentication,
branding, or playback code was copied. The upstream iPhone Recommended view consumes ordered
server sections; it does not calculate personalized, trending or IMDb rankings locally.

## Discovery and source rules

- Recommended is the initial mode. Movies passes one unified catalog to Recommended, Browse
  and Collections regardless of whether a Silo server is connected. The references show a
  persistent bottom capsule and partial third poster; the Movies-only capsule reserves its own
  safe-area inset above the existing tab bar, without copying Silo's global destinations.
- Continue Watching uses exact provider resume IDs, with a bounded live page per compatible
  server and indexed fallback for unavailable sources. Recently Added requires a date added;
  Top Rated Movies uses actual provider ratings; Critically Acclaimed requires a reported critic
  score of at least 80/100. Latest Releases orders only movies with a known release year.
- Optional Trending on TMDB uses actual weekly TMDB order and only unambiguous TMDB ID matches
  in the connected catalog. The page does not depend on that service. No personalized
  recommendations or IMDb Top 250 shelf is synthesized when there is no authoritative feed.
- Actual genre labels are normalized into the standard Movie shelves, with up to eight
  additional catalog genres. A24 appears only for explicitly tagged studio records. A catalog
  refresh is needed for legacy snapshots to pick up newly supported critic/studio fields.
- Previews are bounded to 16 items per local shelf; chevrons open the paginated matching query.
  Artwork resolves only for mounted cards through existing loaders. The index contains no
  artwork URLs or credentials.
- Movies reconcile on compatible exact external IDs, not on shared title or even title/year.
  Collections retain their connected provider and exact collection ID. Their member IDs are read
  in pages and matched to the exact playback references of unified movies.
- Detail Sources exposes each connected playback reference. It shows reported resolution, video
  range, audio and resume position when available. Main Play/Resume uses the existing automatic
  source policy (Smart Auto by default); a manual choice never falls back to another source.
  No streams are opened just to populate the Sources list.
