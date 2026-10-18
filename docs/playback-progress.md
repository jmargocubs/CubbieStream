# Silo playback resume and progress

The Silo adapter obtains a source and play-session ID from PlaybackInfo, then
returns a `PlaybackSource` with an optional session-specific reporting transport.
The transport holds the authenticated Silo client and maps neutral start,
progress, and stop events to Jellyfin-compatible requests. No credentials or
stream URLs are logged.

`PlaybackViewModel` passes a validated saved position to AetherEngine's
`startPosition` load parameter. A saved position is ignored when it is zero,
negative, beyond 24 hours, marked played, or in the last 5% or 60 seconds of
the rounded runtime. When runtime metadata is absent, the 24-hour bound still
applies and the engine validates the seek. The first start report omits an
unknown position; it never sends a fabricated zero. An explicit seek to zero
is reported as zero.

`PlaybackProgressSession` reports at most once per 15 seconds during ordinary
playback, and immediately on pause, resume, seek, background checkpoint, stop,
or natural completion. A shared queue serializes the old item's stop before
the next item's start. Report failures do not interrupt playback. Engine and
generation checks discard stale callbacks after Retry, Stop, and item changes.
Live IPTV does not use Silo reporting.

The request contract follows Jellyfin's
[playstate controller](https://github.com/jellyfin/jellyfin/blob/master/Jellyfin.Api/Controllers/PlaystateController.cs),
[progress/start payload](https://github.com/jellyfin/jellyfin/blob/master/MediaBrowser.Model/Session/PlaybackProgressInfo.cs),
and [stop payload](https://github.com/jellyfin/jellyfin/blob/master/MediaBrowser.Model/Session/PlaybackStopInfo.cs).
The server still needs physical-device verification, including background
suspension and Silo's actual progress behavior.
