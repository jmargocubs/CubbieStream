# Artwork performance: findings and verification

## What the code confirmed

- Unified Home keyed artwork tasks by the entire catalog generation. Catalog
  imports and unrelated provider refreshes could invalidate loaded view state.
  Its provider route bypassed the app's raw and decoded caches and decoded
  again when a lazy card remounted. Provider sessions were also cleared and
  restored across actor suspension points during preparation.
- The shared Silo card only checked the first server candidate synchronously,
  and the TMDB path initially painted from local view state, not the warm
  decoded cache. A recreated card could paint a placeholder even with usable
  cached art. The TMDB lookup could also hold back provider art, and failed
  refreshes could replace previously resolved paths with nil.
- Library drawers already had a four-slot fetch gate, cancellation grace and
  coalescing, plus detached ImageIO decode. These were not universal: TMDB
  and public VOD used independent decoded caches and transport work, and the
  public path could fall back to a full-sized UIImage. Raw library persistence
  depended on Foundation's HTTP cache behavior, not a guaranteed app cache.
- Server URLs already expose item ID, artwork kind and often the revision tag.
  The Silo and Jellyfin adapters attach different auth headers; Silo's
  compatibility route ignores size hints. There is no evidence from the
  available fixtures that token rotation or expiring URLs caused the reported
  iPhone flashes. Opaque third-party URL query parameters cannot safely be
  assumed to be credentials rather than an asset selector.

## Comparison and design

Read-only reference: original Kyro `kyro/m1-rebrand` and local Silo upstream
`b31784a3`, both `iosApp/iosApp/Components/Images/PosterImageCache.swift`.
Both use Nuke with a single source disk cache, display-size thumbnails, distinct
visible/prefetch work, and bounded decode/download queues. Silo upstream allows
eight loads and three decodes and budgets 256 MiB of decoded images on iOS.
Kyro X adopts the architecture independently; no donor code, Nuke dependency,
Silo dependency, or licensing change was introduced.

Kyro X has one artwork pipeline with a deterministic LRU for decoded images
(64 MiB / 256 images) and source bytes (20 MiB / 512 entries), and one dedicated
source cache in Caches (192 MiB, at most 8,192 entries, seven-day disk freshness,
oldest-written batch eviction, 16 MiB maximum source entry). The OS may purge
Caches; revision tags select new entries, while old entries remain eligible
for eviction. In-process caches retain unversioned bytes until eviction or
memory pressure; there is no background revalidation. Public CDN URLs are
opaque, not rewritten. Provider/server/account namespaces and digest filenames
avoid storing URLs, user IDs, or credentials in the disk index.

Four source fetches and three detached decodes can run at a time. Visible work
promotes an existing queued prefetch; existing bounded neighbor hooks warm
TMDB or provider artwork without walking catalogs. An exiting consumer releases
its interest without cancelling a surviving consumer; orphan retention remains
bounded. Decode failure removes matching bytes only; transient failures do not
create permanent negative entries. First-frame lookup works across fallback
candidates, and same-item metadata hydration does not blank already loaded art.
Jellyfin artwork uses server width buckets; Silo URLs are left unchanged.

## Repeatable host benchmark

Run `scripts/run-host-tests.sh ArtworkPipelineTests` on macOS (Catalyst).
Medians from three executions on the M2, in milliseconds:

| Path | Uncached bypass control | Shared pipeline |
| --- | ---: | ---: |
| Cold, two concurrent consumers | 35.13 | 39.21 |
| Revisit with raw bytes in memory | 35.12 | 0.0623 |
| Reopen disk source cache | 35.12 (re-fetch) | 0.46 |
| ImageIO decode after bytes arrive | — | 5.92 |
| Synchronous decoded lookup | — | 0.0021 |

The bypass models the old Home route without URLCache; it is not a historical
build timing or a live HTTP measurement. The shared pipeline incurs setup and
disk-write cost on misses. For two cold consumers and one revisit it made one
transport call versus three in the bypass, including one coalesced duplicate.
All 101 warm source reads avoided transport. Peak transfer concurrency was
four with 12 requested items out of a 50,000-item fixture. The decoded
320 × 480 bitmap cost 614,400 bytes, not total process RSS.

## Integration and iPhone check

The existing Home, Movies and TV layouts and navigation are unchanged.
Unified posters, heroes, and episode shelves use `SiloArtworkLoader.unified`
with the exact provider (including opaque Xtream catalog items). TV feed and
season artwork is tied to the account that supplied it; if the connection slot
changes accounts, old artwork is not reused. Keep model IDs stable in lazy
stacks and avoid catalog-generation-based image identities. If calling
`SiloURLArtwork` directly with transiently missing candidates, supply a stable
`retentionID` scoped to the provider/account/media/role. Do not use manual
`homeArtworkData` calls for presentation. IPTV guide channel logos still use
their own `AsyncImage`; they are not VOD artwork and were left outside this change.
The Xtream transport accepts a valid image served as `application/octet-stream`;
TMDB still requires an image MIME type. Authenticated server transport bypasses
Foundation's URL-only cache; the account-scoped source store owns caching.

On a physical iPhone, compare the same account, shelves and routes before
and after, with the same network. Capture cold install, in-process tab
return, process relaunch, fast backscroll, background/foreground, and a
catalog refresh while images are on screen. Include Silo, Jellyfin and Xtream;
verify TMDB fallback and provider account switching. Record p50/p95 first
paint, `raw-hit` / `disk-hit` / `download-start`, coalescing, evictions, and
placeholder regressions. Capture memory with Instruments during fast scroll.
The standalone host fixture uses a 25 ms synthetic transport and a JPEG;
it is not a physical-device result or live provider benchmark.
