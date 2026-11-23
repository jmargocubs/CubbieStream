# Live TV migration provenance (Workstream B)

Donor (read-only): `jmargocubs/Kyro`, branch `kyro/branding-asset-prep`, commit
`ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca`, path `iosApp/iosApp/LiveTV/`. The Live TV sources there
were written in the Kyro repository (first commit "feat: IPTV implementation", 2026-10-25, by the
project owner). The donor repository root carries the Silo AGPL licence, so only logic that is
Kyro-original was reimplemented here; no file was copied verbatim and no Silo UI, logo or wordmark is
used. The licensing decision for any Silo-derived code remains open (see `AGENTS.md`).

## Adapted (reimplemented in Kyro X's own types)

| Kyro X | Donor source | What was carried over |
| --- | --- | --- |
| `IPTVCatalogLimits` (`Domain/IPTVModels.swift`) | `LiveTVCatalogLimits` in `LiveTVModels.swift` | 40,000-channel target, 40 MiB playlist cap |
| `IPTVXtream` (`Domain/IPTVModels.swift`) | `XtreamURLBuilder`, `XtreamResponseParser` | account/auth/expiry check, advertised output formats (TS preferred, HLS only when sole), path-segment escaping of credentials, panel base paths |
| `M3UParser` (`Services/IPTVService.swift`) | `LiveTVM3UParser.StreamingScanner` | line scanner over raw bytes, quote-aware names, compile-once attribute regex, http(s)-only URLs, duplicate handling, limit-hit flag |

Deliberately different from the donor: channel IDs keep the existing `<providerID>:<tvg-id|name|streamID>`
form (the donor uses SHA-256 IDs), so favorites and recents already saved on devices keep resolving.
XMLTV timestamps use an original hand-written parser (the donor's `XMLTVTimestamp` is adapted from an
MIT third-party project and was not imported).

## Build 4 EPG repair (see `docs/build4-epg-repair.md`)

| Kyro X | Donor source | What was carried over |
| --- | --- | --- |
| `IPTVGuideContainer` / `IPTVGzipStream` (`Services/IPTVGuideFeed.swift`) | `EPG/EPGPayloadDecoder.swift` | magic-byte sniffing of gzip/xz/zip/bzip2 guide payloads, bounded expansion; reimplemented as a chunked streaming decoder to disk instead of in-memory `Data` |
| `IPTVXtream.shortEPG` (`Domain/IPTVModels.swift`) | `EPG/XtreamEPG.swift` (`programs(from:)`) | `get_short_epg` response shape: `epg_listings`/`epg_list`, base64 titles, Unix timestamps only |
| `IPTVGuideMatching.key` | `EPG/EPGIndex.swift` (guide id trim + lowercase) | comparison key for guide ids |

The donor's `XMLTVParser` (adapted from a third-party MIT project) and `EPGService` were not copied; the
sanitizer, importer, status model and name-matching rules are original Kyro X code. All of it is
Kyro-original donor material, not Silo-derived, and no Silo UI, logo or wordmark is used.

## Not ported (and why)

- `LiveTVService`, `LiveTVChannelCatalogStore`/SQLite staging, `EPG/*`: a second catalog, persistence
  layer and guide engine; the contract forbids a competing catalog.
- `LiveTVPlayerView`, `LiveTVWatch*`, `LiveTVInlinePlayerChrome`, `LiveTVPictureInPicture`: own a
  separate AetherEngine session; Kyro X has one coordinator/session/engine and protected player UI.
- `LiveTVHome*`, `Guide/*`, `LiveTVCategoryBrowser`, `Kyro/LiveTVNavigation/*`: large UI bound to the
  donor service/models. Candidates for a later, separately reviewed migration on top of `IPTVService`.
