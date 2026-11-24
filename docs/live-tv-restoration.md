# Live TV restoration

This pass follows Kyro-original iPhone code at `jmargocubs/Kyro` commit
`ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca`.

| Original source | Reuse in Kyro X |
| --- | --- |
| `Kyro/LiveTVNavigation/KyroLiveTVDestination.swift`, `LiveTV/LiveTVViews.swift` | Classic Home, Guide, Favorites, Channels and Search order, filled/outline icons and explicit destinations in the existing Kyro X tab dock. |
| `LiveTV/Home/LiveTVHomeContent.swift` | Continue Watching logo stage, gradient, elapsed-program bar, live time and play badge. The existing donor-adapted Home rail model powers recents, favorites and upcoming programs; category previews use the indexed channel groups. |
| `LiveTV/Guide/LiveTVGuideView.swift`, `LiveTVCategoryBrowser.swift`, `LiveTVGuideListSupport.swift` | Existing pinned grid, time header, Now control, category browser, detail sheet and equatable row reuse; adapted the donor's minute/revision-scoped 96-row list cache and point-based positioning for the List-first guide. |

All streams still go through the existing channel detail and
`PlaybackCoordinator.startLive`. The five destinations don't issue a tune.
M3U/XMLTV and Xtream use the same IPTVService, provider-scoped catalogs and EPG
mappings as before. Favorites reuse existing persisted provider-qualified IDs
and are visible across connected providers. Channels, categories, Guide and
Search use the selected provider so identical category labels or station names
on different feeds don't get merged.

Search uses the existing off-main channel index and separately checks
already-imported current and upcoming (next 24 hours) listings. It doesn't
fetch short EPG for search or a scroll. Missing listings do not block a tune;
the existing per-channel Xtream short-guide fallback remains available on
detail. List/Grid transfers an approximate fixed-height vertical row anchor and
keeps the Grid's time window. The Grid doesn't drive tab-bar minimization
because it is two-axis; vertically scrolling destinations use the same native
iOS 26.1+ dock as Movies and Shows. Older OS versions keep the stacked dock.

The donor's rotating home hero, alternate navigation styles, watch statistics,
and Apple TV pairing were not ported. No separate playback, artwork cache, or
program-artwork loader was introduced.

## Physical iPhone acceptance

- Confirm all five Classic destinations and selected states, and native
  collapse/expand with the dock still tappable. Check horizontal shelves and
  both guide axes don't accidentally collapse it.
- Check provider switching, category scoping, and two same-name channels with
  distinct streams; verify saved favorites after relaunch.
- Check List-first guide, List/Grid position, pinned headers/columns, Now,
  program details, and no-EPG playback.
- Verify title/category/current/upcoming search and exact channel selection.
- Verify same-channel reopen, next/previous, fullscreen rotation, PiP, tracks
  and retry on supported streams without disturbing the other tabs.
- Evaluate scroll, search latency and memory on a large real device catalog.
