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
5. `PlexPlaybackService` resolves exact movie/episode media versions and direct-play part URLs,
   and provides an HLS transcode request with an explicit bitrate ceiling. The adapter uses
   direct policy until Sources supplies server/entitlement-aware policy. The returned
   `PlaybackSource` keeps the shared playback coordinator. Plex server-side decision parsing,
   direct-stream mode confirmation, and full transcoder capability negotiation are still needed.
6. Adapter exposes collection and playlist reads; Sources/unified runtime must wire their
   presentation separately. Artwork requests use the server token in headers, not URLs.
7. Plex Home managed-user switching is NOT wired. Do not reuse the admin token for a managed
   profile or present this as supported until the official switch flow and secure per-profile
   token storage are implemented and tested.
8. Relay discovery and entitlement verification remain pending. The playback policy refuses
   Relay without an explicit positive bitrate ceiling and remote-playback entitlement decision.
   Plex currently documents a 2 Mbps maximum for Relay with Plex Pass/Remote Watch Pass;
   this is not a general right to remote playback. Never infer entitlement from server ownership.
9. Local HTTP fallback remains pending because a discovery-provided local URL alone cannot
   verify server identity when secure DNS fails. No automatic downgrade or TLS bypass is made.

API provenance: PIN authorization, `/api/v2/user`, resource discovery, and PMS library routes
follow the [official PMS API](https://developer.plex.tv/pms/). No Moonfin source code was copied.
`/api/v2/resources` is a Plex account endpoint used by third-party clients; validate its
continued support before shipping. Server discovery uses only HTTPS non-relay entries; normal
URLSession TLS verification remains enabled. No global certificate bypass is used.
