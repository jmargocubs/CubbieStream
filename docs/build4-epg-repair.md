# Build 4: IPTV EPG repair

Symptom on a physical iPhone (Build 3): Live IPTV (Xtream) channels load and play, but the Guide shows
"Program guide unavailable" and visible channels show "No guide information".

Everything below was found and verified with host-side fixtures. **No live provider and no physical
device were used.** The real provider's feed was not available, so which of the defects below is the one
that bit on the device cannot be proven from here; each of them produces exactly the reported screen.

## The path that was traced

Xtream account → `IPTVXtream.apiURL(file: "xmltv.php")` (`player_api.php` credentials as query items; kept
as the guide address in the keychain secret) → `IPTVFileDownloader` (URLSession download, 30 s idle
timeout, bounded size) → `XMLTVParser` (streaming `XMLParser`) → in-memory + JSON cache → channel
matching (`channel.guideID` vs XMLTV id, then display-name) → `IPTVService.programs(for:)` →
`IPTVGuideView` rows. Request construction, auth (credentials in the query), redirects (URLSession
follows them) and HTTP status handling were correct. The defects were in what happened to the body and
to the result.

## Confirmed root causes (reproduced against unmodified `c653088`)

Each row is a fixture import through `IPTVService.addXtream` (stubbed network), run before the fix.

| # | Fixture | Before (Build 3) | After |
| --- | --- | --- | --- |
| 1 | XMLTV `<channel id="news.us">`, Xtream `epg_channel_id` `News.US` | guide **ready, 0 programmes**, no message | matched (ids compared by trimmed, case-folded key) |
| 2 | gzipped body (`application/gzip`, no `Content-Encoding`) | failed: `NSXMLParserErrorDomain error 111` | decompressed (streaming gunzip), imported |
| 3 | control character (U+0001) in a programme description | guide **ready, 0 programmes**, no message | sanitized copy parsed; all programmes kept |
| 4 | bare `&` in a channel name | failed: `NSXMLParserErrorDomain error 111` | escaped; imported |
| 5 | BOM / blank lines before `<?xml` | blank lines: failed `error 111` | stripped; imported |
| 6 | HTTP 200 web page (`<html>…`) | guide **ready, 0 programmes**, no message | failed: "The provider answered with a web page instead of a program guide." |
| 7 | feed with no matching channels | guide **ready, 0 programmes**, no message | failed: "The guide covers 1 channel but none match your 2 channels (channel IDs and names differ)." |
| 8 | timestamps ending in ` UTC` | every programme silently dropped, **ready, 0** | read as UTC |
| 9 | 26,000-channel, 235 MB feed (optimized host build) | cap hit in file order: ~10k channels listed, the rest empty, nothing said | window narrows adaptively; all 26,000 channels keep now/next (260k programmes) |

Why the screen reads "Program guide unavailable" with no reason:

1. **A guide that matched nothing was reported as a successful import** (`markGuideReady(count: 0)`),
   and a zero-programme result *replaced* any guide already loaded. The banner's only fallback was the
   generic "Program guide unavailable"; its Retry re-ran the same import. (Rows 1, 3, 6, 7, 8.)
2. **`XMLParser` is strict.** It stops at the first illegal character, bare `&`, invalid UTF-8 or leading
   blank line. Real `xmltv.php` feeds are hundreds of MB and routinely contain them. Everything after the
   error was lost; if it sat in the channel list nothing survived. (Rows 3-5.)
3. **IDs were compared exactly** (case-sensitive), in the parser filter and again in the lookup. (Row 1.)
4. **No decompression.** A `.xml.gz` guide address (common for M3U `url-tvg`) reached the XML parser as bytes. (Row 2.)
5. **Timestamps with a literal zone (`UTC`, `GMT`, `Z`) or a short offset (`+05`) were silently dropped.** (Row 8.)
6. **The programme cap cut the guide off in file order** and the result (`hitProgramLimit`) was never shown. (Row 9.)
7. **Status lived only in memory** (`importProgress`). After a relaunch a failed or interrupted import left
   "Program guide unavailable" with no reason, and nothing re-imported the guide when the cache was missing.
   A cached guide older than the window was loaded as "data" (all programmes in the past).

Also fixed on the way: `retryImportStage(guide:)` was silently dropped while Movies/Series were loading;
`loadOptionalGuide` swallowed `CancellationError` and left the Guide stage "loading" forever; the grid's
cache token hashed (count, first id, last id), so a re-import with the same ids never refreshed rows; the
channel screen read the guide through an unobserved index; the guide matched across providers by raw id;
`url-tvg` with several comma-separated guides was read as one bogus URL.

**Hardening, not confirmed as a cause:** the guide request's 30 s idle timeout is now 120 s
(`IPTVRequestPolicy.guideTimeoutInterval`, still finite): a panel builds `xmltv.php` on demand and can be
slow to send the first byte.

## What changed (files)

- `Services/IPTVGuideFeed.swift` (new): container sniffing (gzip; xz/zip/bzip2/zstd rejected with a
  specific message), streaming gunzip, streaming XML sanitizer, `IPTVGuideImporter` (clean feeds parse
  directly; broken or compressed feeds are repaired into a temp copy and parsed again; the better result
  wins). 256 KiB chunks in and out; expansion capped at 3 GiB; cancellation honoured between chunks.
- `Services/IPTVGuideParser.swift`: key-based id matching, tolerant timestamps, root-element check,
  diagnostics (feed/matched channels, programme time range, syntax-error line), adaptive window.
- `Services/IPTVService.swift`: single-flight `importGuide(providerID:)` (service-owned task: cancelling
  the caller, e.g. a SwiftUI `.task`, does not cancel it; only removing the provider does), persisted
  `guideStatuses`, `ensureGuide` (one automatic attempt per session), per-provider guide index built off
  the main actor, `guideRevision`, never replacing a working guide with an empty one, `loadShortGuide`
  (Xtream `get_short_epg` fallback for one channel), stale programmes pruned on load.
- `Domain/IPTVGuideStatus.swift` (new): persisted status, failure classifier, outcome classifier, notice.
  `Domain/IPTVGuideIndex.swift` (new): per-provider index. `Domain/IPTVModels.swift`, `IPTVGuideLayout.swift`,
  `IPTVGuideBrowsing.swift`, `Services/IPTVStreaming.swift`: limits, request policy, `shortEPG`, removals.
- `App/IPTVViews.swift`, `App/IPTVGuideViews.swift`: notice with the specific reason and **Retry** (guide
  only) / **Refresh** (channels + guide); "Updating program guide…" row; `ensureGuide` on open; schedule
  empty-state explains why; short-guide fallback on the channel screen.

Channel ids, favorites, recents, categories, guide scroll position and browsing context are untouched:
they key on the unchanged `IPTVChannel.id`/provider id and `IPTVGuideBrowsingStore`.

## Visible failure reasons (all sanitized: no URL, credential or provider text)

HTTP status (403/404/5xx wording), timeout, offline / host unreachable / TLS, web page or JSON instead
of a guide, empty body, unsupported compression, damaged archive, XML error near line N (guide kept up
to that point, state "partial"), too large, zero programmes, programmes only outside today's window
(with the newest end time), unreadable times, zero matched channels (counts), limit reached, cancelled,
interrupted by a relaunch. A failed import over a loaded guide says "Showing the previous guide."

## Tests

`scripts/run-host-tests.sh IPTVGuideTests IPTVGuideModelTests IPTVTests IPTVScaleTests IPTVGuideImportTests`

`Tests/IPTVGuideImportTests.swift` (new): matching keys; timestamps and offsets; parser diagnostics;
real system-gzip fixture plus a multi-chunk round trip; sanitizer (every repair, chunk-size
invariance down to one byte); importer on files (repair wins, truncation, rejection of HTML/JSON/empty/zip,
cancellation); outcome and failure classification with a credential-leak check; service scenarios (case
mismatch, name fallback, gzip, refresh-after-import revision, each failure keeps the old guide, Retry,
persistence and reload, interrupted import, removal); single-flight and caller cancellation, provider
removal mid-import, `ensureGuide`; `get_short_epg` fallback; adaptive window.
`IPTVGuideTests` was updated for the new notice API (the old `banner` function and `IPTVGuideRevision` were removed).

## Fixture-verified vs needs the device

Fixture-verified (host, Mac Catalyst target): everything above, plus a 235 MB, 26,000-channel dirty feed
repaired and parsed in about 13 s with a 309 MB peak (optimized host build, not an iPhone number).
The SwiftUI changes were type-checked against a stub of `PlaybackCoordinator` only; **`xcodebuild` was not run**.

Needs a physical iPhone with the real provider: that the real `xmltv.php` now imports and the Guide shows
listings; how long it takes and its memory on device; that the notice, Retry and Refresh behave and look
right; the first-byte latency of the real panel against the 120 s timeout; whether the panel's feed uses
a compression or encoding not covered here (xz/zip are reported, not opened; multi-member gzip yields
its first member).

## Requests outside this worker's ownership

None required. (`Sports/SportsHubView.swift` keys its refresh on `service.programs.count`, which still
works; it could use `service.guideRevision` instead.)
