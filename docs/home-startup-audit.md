# Home startup acceptance and row audit

## Physical recording baseline

The recording starts outside Kyro X. At 0:04 and 0:08 the first visible Home shelf is Recently Watched Live TV and the rest of the screen is blank. At 0:11 Home shows Continue Watching, Recently Watched Live TV, and Favorite Movies. At 0:14 the same Continue Watching shelf contains both a movie and a TV episode. At 0:18 Customize Home shows the missing Streaming Services, Next Up, Favorite Live TV Channels and several other sections enabled. At 0:32 the feed reaches Favorite TV Shows. The recording establishes what rendered, not whether missing rows had no candidates or failed a request.

## Data and eligibility

| Row | Source and display rule | If absent |
| --- | --- | --- |
| Continue Watching | Provider resume / native scoped activity. Playable movie or episode with positive progress and not marked played. | Empty after filtering, or a per-provider retrieval/registration failure. |
| Next Up | Compatible providers' Next Up endpoint; native Silo profile history and catalog episode progression, independently of server Home shelves. Keep playable, unfinished episodes with exact episode identity. | Provider or episode-inventory failures are distinct from no eligible next episodes. |
| Favorite Movies / TV Shows | Compatible providers' favorites; native Silo's favorite flags in profile activity. Split movies from series. | Empty when no eligible flags/items exist, or unavailable if activity retrieval fails. |
| Recently Added Movies / TV Shows | Provider addition timestamps, or a verified date-sorted compatibility page / recognized native recent-additions signal. Added-date ordering takes precedence. Split movies from series; no title-sort fallback. | Empty if no eligible results; undated catalog items without a ranked signal report missing addition metadata. |
| Trending Movies / TV Shows | TMDB weekly candidates matched against the active library by media kind and exact TMDB ID first. A row without external IDs can match only when normalized title and release year are unique on both sides for that media kind. Home requests up to five pages per enabled trending row. | No overlap is a valid empty result. Provider ID coverage and request/catalog failure are reported separately. |
| Streaming Services | Intersect up to three regional discovery pages per medium and known candidates with the local library, then verify up to 32 distinct movie/series IDs using the selected region's subscription offers. Rent/buy, network and production credits do not count. | No verified overlap in those bounds is a valid empty result; it does not imply the entire library was checked. Region, configuration, rate limit and request failures are distinct. |
| Recently Watched Live TV / Favorite Live TV Channels | Saved IPTV activity IDs matched against the restored connected channel catalog, across providers. Require a playable stream URL. | No saved IDs is empty; unresolved saved IDs and catalog failure are logged distinctly. |
| Sports Today / My Teams / My Leagues / Upcoming Sports | Shared Sports Hub snapshot only. | Hidden until data is supplied. |

## Cache and measurement

The unified library cache stores atomic, bounded Home snapshots keyed by local profile and checked against the current provider/account scope. The snapshot holds safe unified catalog records, regional subscription matches, and opaque native Silo artwork cache keys, never the signed artwork URLs or IPTV stream URLs. Live rows use the existing IPTV cache. Compatibility catalog files also use an account-scoped namespace, so pre-upgrade unscoped indexes are not reused for a possibly changed account. First-pass activity and bounded recently-added requests can present content independently of the background catalog import. Public TMDB candidate and regional verification data expires after six hours; local identities are rechecked on refresh rather than being written back as provider-supplied IDs.

Use **Settings → Diagnostics** as described in [Home Diagnostics](home-diagnostics.md). Collect `first-usable-home` and `first-media-home` (milliseconds from app model initialization), plus `snapshot hit=…`, `metadata-source`, and `row=…` lines. These log enabled/loading state, candidate/match/display counts and fixed redacted reason codes, not title names, endpoints, account IDs, or credentials. The feed marker is recorded when Home first presents populated rows, not when every image or metadata lookup finishes.

For the next device acceptance pass: measure a launch without a snapshot, let Home settle, force-quit and relaunch on the same profile, then test an offline relaunch. Check that restored shelves remain visible during refresh, their relative order matches Customize Home, and a changed or disconnected account cannot restore the old scope. Use both a large native Silo library and a second provider plus IPTV. Compare the per-row reports with the visible shelves. A host snapshot decode timing is not an iPhone launch measurement.
