# System media controls and volume

## Remote commands

`MediaCommandRouter` is the only route from AirPods, the lock screen, and Control
Center to playback. It holds the current `PlaybackViewModel` weakly and detaches by
identity, so a replaced or closed session cannot be commanded. It does not know which
engine plays, so Aether and the system player share it.

`SystemMediaControls` registers each `MPRemoteCommandCenter` handler once, removes
them in `invalidate()`, and enables commands only while a session exists. Skip and
seek commands are enabled only when the session has a known duration, so live
channels expose play and pause only. `PlaybackCoordinator` attaches a session in
`startSession` and detaches and clears Now Playing in `close()`.

Now Playing (`NowPlayingInfoBuilder`) carries the title, duration, elapsed time, and
rate. It is republished on identity, rate, or duration changes, or when the position
leaves the system's extrapolation by more than 2 s, not on every engine tick. Artwork
is not set.

AetherEngine registers no remote commands or Now Playing on the video path
(`ownsVideoNowPlayingSession` defaults to false and its documentation advises leaving it
off under AVKit), so Kyro owns them without duplicates. Aether already pauses on audio
interruptions and resumes only when the system grants `.shouldResume`; Kyro adds no
second interruption handler. Its state reaches Kyro through the engine diagnostics.

## Volume

The old right-side drag set `PlaybackViewModel.volume`, which is engine gain
(`AetherEngine.volume`), not the system output volume. It could read 100% while the
iPhone or AirPods stayed quiet. iOS has no public API to set the system volume from
code, so the drag no longer changes volume. A vertical `MPVolumeView` (Apple's
supported control) sits at the trailing edge with the player controls. It follows the
hardware buttons and the current route. Engine gain is left at 1.0.

The slider's artwork is cleared, so it draws nothing while idle. It must stay
interactive, because a drag on the slider is the only supported gesture that changes
system volume. Mission 2 mounted it only while the controls were visible, which is why
the right-side swipe died: the idle state is exactly when the gesture is used, so the
surface was not there to receive it. It now stays mounted for the whole landscape
session (`SystemVolumeSwipePolicy.isAvailable(isLandscape:isLocked:)`) and is a tall,
56 pt-thick strip at the trailing edge so an invisible swipe reliably lands on it. The
one cost is that a tap in that last 56 pt no longer reveals the controls; taps anywhere
else still do. Kyro draws its own indicator instead:
`SystemVolumeMonitor` observes the read-only `AVAudioSession.outputVolume` and the
player shows a brightness-style capsule (speaker icon, same 1.5 s fade) at the
trailing edge whenever the output level changes. The indicator does not hit-test. A
right-side vertical drag that misses the slider is rejected and never touches engine
gain, as before.

## Device verification required

- AirPods play/pause (single press), in fullscreen, mini-player, PiP, and with the
  screen locked; no response when nothing is playing.
- Lock-screen and Control Center title, scrubber, play/pause, and ±15 s.
- Volume slider matches the hardware buttons on the speaker and on AirPods; the system
  volume HUD behavior while the slider is visible.
- A right-side vertical drag in fullscreen changes the output volume both while the
  controls are shown and while they are hidden (the idle state), and Kyro's indicator
  appears then fades after about 1.5 s; nothing permanent is drawn at the trailing edge.
- Interruption (call, Siri) pause/resume and AirPods removal pause, handled by Aether
  and AVPlayer, not Kyro.
- `MPVolumeView` draws nothing on the Simulator, so the indicator can only be verified
  on a device.
