# TV Shows restoration

TV Shows uses the same SwiftUI header, Recommended/Browse/Collections switcher,
poster grid, shelf headers, collection cards, and native collapsible dock as
Movies. The two tabs hold independent mode and scroll state. The dock stacks
above the main tab bar on older OS versions; inline collapse uses the compact
iOS 26.1+ native accessory.

Design references: upstream Silo Apple at `d9bbdc77c102f2bf5ec7daba86a1ca9b1693a129`
(`BrowseView`, `SectionRow`, `SeriesDetailContent`, `LibraryDock` / `PageDock`) and
the original Kyro iPhone donor at `ae62d49f8ecb7d4cd4f8ba7a76d98e15b46bf0ca`.
The detail reuses Kyro X's existing donor-derived cinematic hero, season chips,
episode rail, captions, and progress styling. See [AGPL provenance](silo-agpl-compliance.md).
No new upstream source or provider networking was transplanted.

- Browse uses a separately cached, safely reconciled series snapshot with
  normalized search, sort, watch and genre filters, and paged results. A shared
  title/year is not proof of identity. Existing on-disk catalogs are reused;
  pull to refresh to pick up date-added and studio metadata absent from old indexes.
- Continue Watching, Next Up and Recently Added Episodes come from bounded,
  provider-reported feeds. An episode enters a shelf only when its exact provider
  parent exists in the TV catalog. Recently Added, Top Rated, Critically
  Acclaimed, genres and studios require corresponding reported fields. Optional
  TMDB trending preserves the real ranking for unambiguous catalog matches.
  Personalized recommendations, popularity and network rankings are not
  synthesized. Unsupported/empty shelves are hidden.
- Collections show provider collections with confirmed series membership.
  Collection identity and member lookup use provider-qualified IDs.
- A detail loads the season inventory, then only the selected season's episodes
  (Xtream returns the series inventory in one response). Episode matching
  requires the same reconciled parent, agreeing numbered coordinates, and a
  shared, nonconflicting external episode identity. Number-only matches are
  displayed separately. Episodes without confirmed season/episode coordinates
  are not matched. Sources lists confirmed seasons and exact episode availability,
  with provider-reported technical metadata and resume when available.
- Automatic playback uses the existing source settings and fallback controller,
  preferring sources with an actual resume point for Resume. A manual choice
  starts only the selected provider item, with no silent fallback.

Physical iPhone checks: dock collapse/tap/top restoration in each independently
scrolling mode, horizontal shelves, last row clearance, TV-only/no-Silo sources,
season changes, provider gaps or ambiguous episodes, exact manual playback,
Smart Auto, and unchanged Home/Movies. Host and compile checks cannot establish
visual or streaming acceptance.
