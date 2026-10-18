# Media server adapter boundary

`LibraryService` still owns the single active session, observable Home and grid
state, startup request scheduling, pagination guards, and artwork cache. It
calls `MediaServerAdapter` for server operations. `SiloMediaServerAdapter` is the
only implementation today; it wraps `JellyfinAPIClient` and maps Jellyfin DTOs
to `MediaItem`, `MediaLibrary`, `MediaServerPage`, and `PlaybackSource`.

`ConnectionStore` still keeps saved connection metadata and Keychain credentials.
The active Silo credential is handed to the adapter as an opaque string. The
adapter decodes and encodes the existing `SiloSessionCredential` format, so
legacy migration and login persistence continue using the same Keychain path.
Connection selection and new-provider login remain inactive.

The adapter declares only operations Kyro currently uses: password login,
saved session restoration, libraries and pages, metadata, artwork, playback
sources, favorites, resume positions, Next Up, and external provider IDs for
Simkl matching. It does not claim remote favorite edits, progress writes,
server discovery, or provider-specific features that Kyro has not implemented.
Ordinary Home discovery still comes solely from the library.

Playback source selection remains Silo-specific. The adapter returns the
existing `PlaybackSource`: a URL, HTTP headers, delivery mode, and stream
metadata. AetherEngine and its PiP, mini-player, orientation, seeking, track,
and Next Episode behavior are unchanged. A future multi-engine audit must
check whether each provider's direct stream, remux, and transcode output is
actually playable by AetherEngine; whether DRM or manifest authentication is
needed; how subtitle and audio tracks are exposed; and whether playback
session or progress reporting needs a provider-specific lifecycle. This
milestone makes no player choice or compatibility promise for Emby or Plex.
