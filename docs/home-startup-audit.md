# Home startup acceptance and row audit

## Physical recording baseline

The recording starts outside Kyro X. At 0:04 and 0:08 the first visible Home shelf is Recently Watched Live TV and the rest of the screen is blank. At 0:11 Home shows Continue Watching, Recently Watched Live TV, and Favorite Movies. At 0:14 the same Continue Watching shelf contains both a movie and a TV episode. At 0:18 Customize Home shows the missing Streaming Services, Next Up, Favorite Live TV Channels and several other sections enabled. At 0:32 the feed reaches Favorite TV Shows. The recording establishes what rendered, not whether missing rows had no candidates or failed a request.

## Data and eligibility

| Row | Source and display rule | If absent |
| --- | --- | --- |
| Continue Watching | Provider resume / native scoped activity. Playable movie or episode with positive progress and not marked played. | Empty after filtering, or a per-provider retrieval/registration failure. |
| Next Up | Compatible providers' Next Up endpoint; native Silo's typed Next Up signal. Keep playable, unfinished episodes with exact episode identity. | An absent native signal is reported as unavailable, not an empty Next Up response. No speculative episode ordering or cross-API ID conversion. |
| Favorite Movies / TV Shows | Compatible providers' favorites; native Silo's favorite flags in profile activity. Split movies from series. | Empty when no eligible flags/items exist, or unavailable if activity retrieval fails. |
| Recently Added Movies / TV Shows | Provider addition timestamps, or a verified date-sorted compatibility page / recognized native recent-additions signal. Added-date ordering takes precedence. Split movies from series; no title-sort fallback. | Empty if no eligible results; undated catalog items without a ranked signal report missing addition metadata. |
| Trending Movies / TV Shows | TMDB weekly ranks matched by media kind and exact TMDB ID against connected library copies. Home requests up to five pages, independent of native Silo Home configuration. | No overlap is a valid empty result. Missing config, IDs or request/catalog failure are reported separately. |
| Streaming Services | TMDB/JustWatch regional subscription availability for eligible, identified local catalog items. Rent/buy, network and production credits do not count. The lookup is incremental and follows the existing request pacing. | No subscriptions is a valid empty result after the scan. Region, configuration, rate limit and request failures are distinct. Large catalogs can continue scanning after Home is usable. |
| Recently Watched Live TV / Favorite Live TV Channels | Saved IPTV activity IDs matched against the restored connected channel catalog, across providers. Require a playable stream URL. | No saved IDs is empty; unresolved saved IDs and catalog failure are logged distinctly. |
| Sports Today / My Teams / My Leagues / Upcoming Sports | Shared Sports Hub snapshot only. | Hidden until data is supplied. |

## Cache and measurement

The unified library cache stores atomic, bounded Home snapshots keyed by local profile and checked against the current provider/account scope. The snapshot holds safe unified catalog records and regional subscription matches; IPTV stream URLs and artwork URLs are not written into it. Live rows use the existing IPTV cache. Compatibility catalog files also use an account-scoped namespace, so pre-upgrade unscoped indexes are not reused for a possibly changed account. First-pass activity and bounded recently-added requests can present content independently of that background import.

In Console, filter subsystem `com.cubbiestream.app`, category `Home`. Collect `first-usable-home` and `first-media-home` (milliseconds from app model initialization), plus `snapshot hit=…` and `row=…` lines. These log enabled/loading state, candidate/match/display counts and fixed redacted reason codes, not title names, endpoints, account IDs, or credentials. The feed marker is recorded when Home first presents populated rows, not when every image or metadata lookup finishes.

For the next device acceptance pass: measure a launch without a snapshot, let Home settle, force-quit and relaunch on the same profile, then test an offline relaunch. Check that restored shelves remain visible during refresh, their relative order matches Customize Home, and a changed or disconnected account cannot restore the old scope. Use both a large native Silo library and a second provider plus IPTV. Compare the per-row reports with the visible shelves. A host snapshot decode timing is not an iPhone launch measurement.
