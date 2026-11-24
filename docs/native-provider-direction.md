# Provider-native integration direction

Decision (user-approved, November 23, 2026): Kyro X uses each supported
provider's own API wherever practical. The provider-neutral catalog and source
selector are **not** an instruction to limit providers to a common subset.

An adapter owns native authentication, household/profile scope, catalog,
collections/playlists, artwork, playback/stream plans, progress/history,
favorites/recommendations, and capability detection when its provider supports
them. Stable provider-specific identities stay scoped to their connection and
account. The unified catalog merges presentation and source availability; the
existing `PlaybackSource → PlaybackCoordinator → AetherEngine` path remains the
only playback path, with one frontend and no required provider. Compatibility
protocols are optional fallbacks and existing connections must not silently
change credentials, IDs, URLs, or provider type.

Native Silo is the current priority. Jellyfin, Plex, Emby, Xtream Codes and
M3U/XMLTV will be evaluated separately **after** Silo implementation and
physical-iPhone validation. This decision does not authorize copying
AGPL-licensed Silo Apple source into Kyro X; the licensing decision in
`AGENTS.md` remains explicit and separate. Build 111's native API contract may
be inspected as a reference for an independently implemented client.

The native v2 transport in `SiloNativeCollectionsClient` is a tested building
block, **not** a connected provider. It deliberately does not reinterpret v2
`content_id` as a MediaBrowser item ID. Before exposing its collections in the
existing UI, a native session/profile selection and persistence flow, native
playback-plan resolution, progress synchronization, and trustworthy
native-to-compatibility identity association must be integrated. Incomplete
reads must remain errors, not silently rendered as empty collections.
