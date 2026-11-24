# Kyro X Build 15 regression repairs

## Reference and evidence

Compared Kyro X `695909c` with Build 14 and read the original Build 111
source directly at `jmargocubs/Kyro@840a9406807043bf81a235b17f054ce6850efd02`.
The Build 14 acceptance message supplies the symptoms. The recordings
were not exposed as attachments in this run, and no authorized authenticated
provider session was available on the development host. Server membership
and physical artwork latency are therefore not verified. The opt-in
[device trace](artwork-device-check.md) collects the missing evidence
from the already authenticated phone.

## Home

Build 7's pinned header, resume-first row planner and landscape card
presentation were still present in Build 14. The missing inputs were
the problem: native Silo was registered only as an indexed catalog source.
Without compatibility-service discovery rows, Home's generic index fallback
displayed the first title-sorted movie and series pages. The native adapter
now consumes the same profile-scoped `/api/v2/home/sections` read as Build
111 (`Screens/Home/HomeViewModel.swift`, `Networking/APIv2/APIv2Client.swift`).
Continue Watching and Next Up feed the existing landscape rows; remaining
native discovery shelves keep their server titles and order. Independent
server adapters keep the same Home composition and supply their own supported
discovery rows. Xtream's indexed fallback uses actual addition dates instead
of taking the first alphabetical page. No provider is required at launch.

## Artwork

Build 14's unified cards discarded the artwork already present on native
catalog and collection rows, then fetched item detail when a cell appeared.
Native detail could wait for a second versions request before returning a
poster. Views also keyed that work to global catalog changes, which are not
artwork identity changes. The new path seeds card art in memory while ingesting
provider rows, reads it synchronously on initial paint, and uses an artwork-only
detail fallback if needed. No signed URL is stored in the unified index.

The following Build 111 Silo-derived artwork behavior is adapted under
AGPL-3.0-or-later, copyright © 2026 Silo Media L.L.C. and contributors:

| Donor under `iosApp/iosApp/` | Kyro X adaptation |
| --- | --- |
| `Components/Images/ArtworkCacheKey.swift` | `Domain/ArtworkRequestKey.swift`: immutable revisioned artwork shares cache keys across signature changes, scoped to the native profile. Mutable artwork and rendition parameters remain distinct. |
| `Components/Images/PosterImageCache.swift`, `AsyncImageView.swift` | `PlayerEngine/ArtworkDecoding.swift`, `App/SiloUI/SiloArtwork.swift`: third-octave sizes, immediate paint using the best decoded variant, smaller variant kept visible during upgrade. |
| `Components/Images/ArtworkLookahead.swift` | `App/SiloUI/SiloCards.swift`: short, cancellable lookahead over row-provided artwork, with visible requests ahead of speculative requests. |
| `Networking/ArtworkSurface.swift` | `Services/SiloNativeCollectionsClient.swift`: poster/still width hints on native card reads. |

The adapted presentation uses Kyro X's existing transport, ImageIO and
bounded cache rather than importing Nuke or the donor's global Silo session.
See [Silo notices and source obligations](silo-agpl-compliance.md).

## Collections

Compared with `Screens/Collections/LibraryCollectionDetailViewModel.swift`,
`Networking/APIv2/APIv2CatalogModels.swift` and the donor's native wire models.
Kyro X now reads all cursor pages of unscoped native membership before
applying its local movie/television scope. The server-side `type=series`
request and exact local `type == "series"` filter previously discarded
episodes and alternate type spellings. Curated and smart library collections
retain their owning-library key and use `library_collection`; personal
collections use `user_collection`. A successfully empty unscoped library
collection is checked once with its owning library. Membership uses exact
provider availability IDs, and returned records can populate the grid even
when the index has never seen them. A failed page is not accepted as an
empty or partial result. These are verified code paths, not a claim that
they explain every empty collection on the physical device.
