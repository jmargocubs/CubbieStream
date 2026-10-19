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

An earlier build hid the slider's artwork and kept it mounted, invisible, as a
full-height strip at the trailing edge so a blind right-side swipe would land on it. On
device that was unreliable: a `UISlider` (and so `MPVolumeView`) only tracks a drag that
begins on its thumb, and an invisible thumb sits wherever the current volume puts it, so
most swipes missed. The strip also swallowed taps at the right edge. There is no public
API to set the output volume from an arbitrary gesture, so that surface is gone.

Now the slider is visible and on request: a speaker button in the player's top bar opens
a small panel with Apple's `MPVolumeView`, normal track and thumb included
(`SystemVolumePanelPolicy`). The panel exists only while it is open and the controls are
visible, and closes with them or when the player locks. A right-side vertical drag is
rejected and never touches engine gain. `SystemVolumeMonitor` observes the read-only
`AVAudioSession.outputVolume`; when the level changes from the hardware buttons or
AirPods while the panel is closed, the player shows the brightness-style indicator
(speaker icon, 1.5 s fade), which does not hit-test.

## Device verification required

- AirPods play/pause (single press), in fullscreen, mini-player, PiP, and with the
  screen locked; no response when nothing is playing.
- Lock-screen and Control Center title, scrubber, play/pause, and ±15 s.
- Volume slider matches the hardware buttons on the speaker and on AirPods; the system
  volume HUD behavior while the slider is visible.
- The speaker button opens the volume panel; dragging its thumb changes the output
  volume on the speaker and on AirPods, and the panel closes with the controls.
- Hardware-button changes show the fading indicator while the panel is closed.
- Taps anywhere on the video, including the right edge, show and hide the controls.
- Interruption (call, Siri) pause/resume and AirPods removal pause, handled by Aether
  and AVPlayer, not Kyro.
- `MPVolumeView` draws nothing on the Simulator, so the indicator can only be verified
  on a device.
