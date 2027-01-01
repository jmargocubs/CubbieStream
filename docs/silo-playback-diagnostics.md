# Silo and Jellyfin playback diagnostics

The native Silo and MediaBrowser-compatible playback routes are intentionally
separate. Native Silo uses `SiloNativeCollectionsClient` (`/api/v2/playback/*`);
Silo compatibility and Jellyfin use `JellyfinAPIClient` (`Items/{id}/PlaybackInfo`).
Do not substitute IDs between them or probe a production server to diagnose playback.

## Safe report

On iPhone, clear **Settings → Diagnostics → Playback Routes**, attempt one
movie or episode, then return and choose **Copy Playback Route Report** or
**Share Playback Route Report**. Label the report movie or episode; do not include
the title. Repeat separately for the other kind. This is the playback-only export,
not the general diagnostic report. It stores only the latest 32 events locally.
Clear before a new attempt. If the app exits, relaunch and copy the report;
the local journal is written before the stream probe. If there is an iOS
crash report, its backtrace is still needed to pinpoint the crash.
The **Capture Diagnostics** switch does not control Playback Routes. Build 25 logged only selected
provider HTTP responses; an empty report therefore does not rule out a failure.
The expanded report marks source lookup and stream loading, and distinguishes
native session, item-detail, and version-selection failures before Playback Start.

### Build 26 finding: native session renewal

Three on-device movie attempts returned HTTP 422 at `native_session`, before
item detail or stream loading. The refresh request encoded `refreshToken`
instead of the required `refresh_token` in the
[Silo v2 OpenAPI contract](https://github.com/Silo-Server/silo-server/blob/main/contracts/api/v2/openapi.json).
The repair changes only that outbound JSON field; it does not log the token or
change profile selection, retry behavior, or the MediaBrowser path.

### Native Silo startup and sign-in

- Existing valid sessions are reused. Callers sharing a native session join an
  outstanding renewal; a late response cannot replace a disconnected or newer
  saved session. Opening a native, single-source movie detail can start renewal
  and metadata lookup before the Play tap.
- The native capabilities and movie/episode detail GETs can run concurrently.
  Identical outstanding GETs share work within the same provider and credential
  scope. Completed results are not reused as a positive permission cache; the
  server requires capability revalidation. Every playback start gets its own
  fresh server plan. No start POST is sent by detail prewarming.
- HayReel accepts the server's delivery decision (original, remux, or transcode)
  and passes the returned stream to the existing player. It does not bypass
  server playback policy. `startup_timing` measures monotonic elapsed time
  from app source preparation to source ready and the engine's first playing
  state. First playing is a proxy, not proof of the exact first rendered frame.
- For code sign-in, enter the HTTPS Silo address and select **Sign in with a code**.
  HayReel checks the capability and explains if it is unavailable. If supported,
  approve the matching code on the Silo activation page, then pick the profile. The
  password path remains available. This is not a temporary playback handoff;
  the separate tvOS shell does not gain a native Silo adapter from this change.

### Build 27 fullscreen crash

Four iPhone crash reports matched the Build 27 executable UUID. The failing
thread traps in SwiftUICore during key-path/AttributeGraph evaluation while
the player opens, rather than in a decoder frame. The reports do not include
the assertion text. The fullscreen cover was attached outside the tab tree
that supplied the non-optional Watch Together environment store. The cover
now passes the same app-owned store explicitly to the fullscreen player.
This removes that missing-environment trap without changing the player UI,
engine, or session. Verification on the affected iPhone is still required.

For a user-observed failure, filter the existing unified log to category
`PlaybackTransport` (subsystem `com.cubbiestream.app`). Record one failed movie
attempt and one failed episode attempt separately, matching the lines by time.
If no safe log is already available, the alternative is an authorized isolated
Silo test instance with a playable movie and episode and account access through
the app. Do not send access credentials in the report. Report only:

- Whether the title was a movie or episode (do not include its title or IDs).
- App version and provider route (`silo_native_v2`, `mediabrowser_silo_compat`,
  or `mediabrowser_jellyfin`).
- The logged `stage`, HTTP status/error token, and `missing` or `validation_fields`.
- The app/device OS version if known, plus the server product/version if already
  visible in the app's existing connection information.

Never attach raw request/response bodies, URLs, query strings, headers, credentials,
profile/account identifiers, stream/session identifiers, or full unfiltered logs.
Do not run a playback probe, trigger a transcode, or make a test account/session on
a production server for this report. If an authorized isolated fixture is not
available, rely on the existing host-side tests and sanitized logs only.

## Diagnostic fields

`PlaybackTransport` emits only route/stage, HTTP status or a bounded error token,
app version, source count and a sanitized error code, or an allowlisted set of
missing native playback capability/plan inputs. It never logs request URLs, item
identifiers, response messages, or tokens. For HTTP 422, it reads only exact
allowlisted field names from a small JSON `errors` object, never its values.
A successfully decoded MediaBrowser
response still needs an appropriate playable source; the existing playback
selection diagnostics report booleans and codec/container labels without URLs.

Native stages are `capabilities` and `playback_start`. Their validation keys are
`allowed`, `protocol_version_3`, `playback_plan_v3`, `outcome_playable`,
`playback_plan`, `session_id`, and `stream_url`. MediaBrowser stages are
`playback_info_transport`, `playback_info_response`, and
`playback_info_validation`; `missing` is either a schema field name from the
decoder or the generic `response_body` token. Native schema decoding similarly
reports only a bounded missing-field name (or `none`), never the rejected body.

## Current verification boundary

Host fixture tests validate route construction, response parsing, source selection,
and the allowlisted validation fields. They do not establish that a particular
movie or episode plays on a deployed Silo/Jellyfin server. That requires an
authorized isolated fixture or user-observed physical-device acceptance.
