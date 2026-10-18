# Playback engine registry

`PlaybackEngineRegistry` is an additive construction and capability boundary.
It currently describes the existing `AetherPlaybackEngine` and
`NativeStreamPlaybackEngine` (AVPlayer). `PlaybackViewModel` remains the owner
of the existing Aether-first load and AVPlayer fallback behavior; this
milestone does not select an engine through the registry.

Capabilities describe Kyro's current implementation. Aether accepts the
existing authenticated headers, exposes subtitle tracks and its PiP bridge,
and supports the containers already admitted by its playback-source selector.
Its codec set and AirPlay behavior remain unknown because the engine does not
publish a stable codec or AirPlay contract. The native engine currently
rejects authenticated headers and exposes no subtitle tracks. Its PiP bridge
is not wired into `PlaybackCoordinator`, and AirPlay behavior is therefore not
claimed. Codec support is also left unknown.

Future engines can add a `PlaybackEngineKind`, capabilities, and a factory case
without changing provider adapters or the shared playback UI. Engine-specific
source negotiation must consult these capabilities before choosing direct play,
direct stream, or transcoding.
