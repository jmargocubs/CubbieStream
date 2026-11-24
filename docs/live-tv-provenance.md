# Live TV migration provenance (Workstream B)

> Historical foundation notes below describe the initial reimplementation. The current frontend
> directly ports original Kyro iOS Build 111 components at
> `840a9406807043bf81a235b17f054ce6850efd02`; see `live-tv-restoration.md` for the exact source
> record, component mapping, intentional X adaptations and validation. Statements below about
> not copying literal Home/watch UI apply only to the earlier foundation pass.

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
- The donor's literal `LiveTVHome*`, `LiveTVCategoryBrowser` and
  `Kyro/LiveTVNavigation/*` files are not copied: they depend on the donor service and shell.
  The guide grid and category picker have already been adapted onto `IPTVService` (see the
  `IPTVGuide*` file headers).

## Build 5 presentation/navigation completion

The existing Kyro X guide grid, browse rails, category picker, provider selector, search,
favorites/recents and channel-detail playback were retained, not duplicated. The missing
navigation destinations were re-expressed in `App/IPTVViews.swift`:

| Kyro-original donor at the commit above | Kyro X adaptation |
| --- | --- |
| `Home/LiveTVHomeContent.swift` `LiveTVHomeQuickDestination` and category tiles | Browse quick access for Guide, All Channels and Favorite Channels, plus category-to-channel-list routing through the existing Live TV mode and guide filters; no second navigation stack |
| `Guide/LiveTVGuideView.swift` watch-screen `channelList` and `Guide/LiveTVGuideListSupport.swift` | A channel-list representation of the existing filtered guide rows; the shared `IPTVGuidePager` bounds rendered rows, and taps use the existing channel-detail/coordinator route |
| `LiveTVBrowsingContext.swift` / donor guide's position retention | Existing `IPTVGuideModel` provider-scoped filter/time/channel context and mounted grid remain; Browse and Channels retain local `ScrollPosition` across mode switches and channel-detail navigation, with list offsets cleared on provider switch |
| `Home/LiveTVHomeContent.swift`, `Home/LiveTVHomeLayout.swift`, `Home/LiveTVUpNext.swift` | A dedicated Home mode built from bounded, provider-scoped recent/favorite cards; Continue Watching, Up Next, Favorites, Recently Watched and category rails. Current and next titles come only from `IPTVService.programs(for:)` and valid EPG times. Empty Home uses an Explore call to action. |

Home is the default `LiveTVMode.home`, distinct from the retained Browse and Guide modes. Its
`IPTVHomeContentState` is derived from provider/catalog availability rather than the Guide's filtered
row count: an empty saved Guide search cannot hide Home. Setup, loading, failed and no-channels
states render inside Home, using the existing add-provider, retry and refresh actions. A failed
refresh with cached channels leaves the rails visible and uses the existing notice banner.

This adapts Kyro-original behavior only, not donor styling, data services, player code, or
third-party/Silo-derived code. XMLTV, import, refresh/retry and playback backends were unchanged.
Home selection is pure in `App/LiveTVHomeModel.swift` and covered by `Tests/LiveTVHomeModelTests.swift`.
The donor's carousel, program artwork and watch-screen-specific controls are not ported; no
artwork or program data is synthesized. Physical-device acceptance remains required.
