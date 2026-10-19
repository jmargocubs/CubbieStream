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
code, so the drag no longer changes volume, and Kyro draws no volume control of its own.
Engine gain is left at 1.0.

Volume is the system's: the hardware buttons, AirPods, and Control Center. Two earlier
attempts at an in-app control were removed after device testing: an invisible full-height
`MPVolumeView` strip (a `UISlider` only tracks a drag that begins on its thumb, so blind
swipes mostly missed and the strip swallowed taps), and a top-bar speaker button opening an
`MPVolumeView` panel. Nothing in the player uses `MPVolumeView` now.

`SystemVolumeMonitor` observes the read-only `AVAudioSession.outputVolume`. When the level
changes from the hardware buttons or AirPods, the player shows the brightness-style indicator
(speaker icon, 1.5 s fade), which does not hit-test. A right-side vertical drag is rejected
and never touches engine gain.

## Device verification required

- AirPods play/pause (single press), in fullscreen, mini-player, PiP, and with the
  screen locked; no response when nothing is playing.
- Lock-screen and Control Center title, scrubber, play/pause, and ±15 s.
- Hardware volume buttons and AirPods volume change the output volume, and the fading
  indicator appears while playing in fullscreen.
- No speaker button in the top bar; taps anywhere on the video, including the right edge,
  show and hide the controls.
- Interruption (call, Siri) pause/resume and AirPods removal pause, handled by Aether
  and AVPlayer, not Kyro.
- The indicator needs a device: the Simulator has no hardware volume buttons.
