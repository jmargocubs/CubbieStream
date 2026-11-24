# Jellyfin authentication: phase 1

Kyro X uses its existing MediaBrowser transport and installation device ID. Jellyfin
does not require a Silo connection. The provider adapter keeps the existing saved
connection identifiers and credential encoding; no Keychain migration is needed.
Signing back into an existing connection requires the same endpoint and Jellyfin
account. A different account should be added as a separate connection.

## API contracts and fixtures

The focused fixtures in `Tests/KyroXJellyfinTests.swift` use synthetic payloads for
the shared authentication contract in Jellyfin's
[10.10.7 OpenAPI schema](https://fra1.mirror.jellyfin.org/files/openapi/stable/jellyfin-openapi-10.10.7.json)
and [10.11.0 OpenAPI schema](https://fra1.mirror.jellyfin.org/files/openapi/stable/jellyfin-openapi-10.11.0.json).
See [Jellyfin Quick Connect](https://jellyfin.org/docs/general/server/quick-connect/)
for the user flow. No SDK or external client code was imported.

| Operation | Contract |
| --- | --- |
| Password | `POST /Users/AuthenticateByName`, JSON `Username` and `Pw` |
| Quick Connect | `GET /QuickConnect/Enabled`, `POST /QuickConnect/Initiate`, then `GET /QuickConnect/Connect?secret=…` while awaiting approval |
| Exchange | `POST /Users/AuthenticateWithQuickConnect`, JSON `Secret`; persist only after validation and only while the attempt is current |
| Validation | Uncached `GET /Users/Me` with the access token and stable device identity. Verify the response identifies the expected user. A 401 invalidates the matching credential, not the saved connection. Transport failures, 403 and other inconclusive responses do not erase credentials. |
| Explicit Sign Out | Clear only that connection's local credential, retain its metadata, and attempt `POST /Sessions/Logout` with its previous token. Local sign-out works offline; server revocation cannot be guaranteed while offline. |

Quick Connect polls only while the attempt is active and stops on dismissal, cancel,
server-reported expiry (404 during polling), or a ten-minute local deadline. The
published API has no cancel endpoint; abandoning a challenge leaves it to expire
server-side. Only the display code reaches the UI. Auth requests use the configured
origin and proxy base path, avoid cached responses and cookies, and do not follow
redirects. Enter the final server URL if a proxy redirects. HTTPS is preferred;
existing explicitly configured HTTP LAN endpoints retain their existing behavior.

## Coordinated follow-ups (not fixed in this phase)

- **Profile isolation:** profile links are informational, while unified catalog
  preparation restores every eligible saved connection. A valid Jellyfin account
  is not necessarily authorized for the active Kyro profile. Coordinate filtering
  across catalog, Home, search, artwork caches and playback, including cache
  invalidation when switching between restricted users.
- **Playback ownership:** the app shell and Settings can close the shared player
  based on the active library connection or a generic authentication-state change,
  rather than on the connection that owns the playing source. Coordinate
  connection-scoped invalidation and ensure unrelated provider sign-out, failure,
  or removal leaves the current playback session intact.
- **Device acceptance:** check password sign-in, Quick Connect approval/dismissal,
  token revocation, and explicit sign-out over both LAN and HTTPS reverse proxy on
  an iPhone with no Silo account configured. Host fixtures do not verify this.
