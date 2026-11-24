# Plex integration handoff

Dedicated components are intentionally not wired into the app target while the project file,
`UnifiedLibraryRuntime.swift`, `ConnectionStore.swift`, and provider factory have concurrent edits.

Coordinated integration points:

1. Add four `Plex*.swift` service files to the Xcode target.
2. Route `.plex` to `PlexMediaServerAdapter` in `MediaServerAdapterFactory` and mark it connectable
   only after the PIN UI and session restoration are wired. Do not reuse password login.
3. Expose `PlexConnectionService.beginSignIn`, `completeSignIn`, `discoverServers`, and
   `session(for:)` through Sources. Save each selected server with ID
   `plex:<accountID>:<machineIdentifier>` and register separately in `UnifiedLibraryRuntime`.
4. Disconnecting one server removes only that server's registration. Account sign-out must be
   explicit and must not remove unrelated provider connections.
5. Current adapter supports initial catalog retrieval only. Playback, relay quality negotiation,
   Plex Home profile switching, HTTP LAN fallback, and advanced feeds remain unsupported; do
   not present those as working. Shared playback coordinator must be retained when added.

API provenance: PIN authorization, `/api/v2/user`, resource discovery, and PMS library routes
follow the [official PMS API](https://developer.plex.tv/pms/). No Moonfin source code was copied.
`/api/v2/resources` is a Plex account endpoint used by third-party clients; validate its
continued support before shipping. Server discovery uses only HTTPS non-relay entries; normal
URLSession TLS verification remains enabled. No global certificate bypass is used.
