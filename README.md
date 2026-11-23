# Kyro X for iPhone

Kyro X is an independent universal media player for iOS 18 and newer, built on the
CubbieStream foundation. Open `CubbieStreamPlayerLab.xcodeproj` and use the
`CubbieStreamPlayerLab` scheme. Display name **Kyro X**, bundle identifier
`com.cubbiestream.kyrox` (installs beside CubbieStream and Kyro; no shared Keychain group or
App Group). Development happens on branch `kyrox/universal-foundation`.

## Kyro X foundation (Milestone 1)

- `KyroXRootView` starts with local profiles (`ProfileSession` over `Packages/KyroXCore`'s
  `KyroXProfiles`). No media server is required to launch; server tabs show a "connect a
  source" prompt and Live TV works on its own.
- Providers: Silo and Jellyfin are available (`MediaServerAdapterFactory`); Plex and Emby are
  shown as planned only. Saved connections live in `ConnectionStore` (several per provider);
  switching connections rebuilds `LibraryService` with that provider's adapter.
- Jellyfin uses the shared MediaBrowser-protocol client (`JellyfinAPIClient`) with genuine
  `Authorization: MediaBrowser Client=…, DeviceId=…, Token=…`, AetherEngine's broad direct-play
  profile and reverse-proxy-safe URLs. Silo keeps its existing wire format.
- Protected design: the cinematic loading overlay and the Nuvio-inspired player controls
  (see `AGENTS.md`). Playback is `PlaybackSource → PlaybackCoordinator → AetherEngine`.
- `Packages/KyroXCore` is vendored Kyro-original code (see its `PROVENANCE.md`); run
  `swift test -j 2` there. App host tests: `scripts/run-host-tests.sh`.

The sections below describe the inherited CubbieStream architecture.

## Architecture

- `CubbieStreamPlayerLabApp` opens `CubbieStreamRootView`. The tab shell contains
  Home, Movies, TV Shows, Live TV, Search, and Settings. Live TV is a placeholder
  for future IPTV integration.
- `LibraryService` uses `JellyfinAPIClient` to connect to Silo's
  Jellyfin-compatible endpoint. An authenticated session is stored in the iOS
  Keychain. A saved session loads libraries at launch, without another login;
  an HTTP 401 clears the expired session and returns to sign-in. Refreshes are
  guarded against duplicate requests.
- Home requests real Silo Continue Watching, Next Up, recently added movies and
  episodes, favorites, and unwatched items. Empty rows are omitted and repeated
  items are reduced. Rows fetch more results as you scroll. Movie and series
  grids use server-side pagination, sorting, and watched filters; movies also
  offer a genre filter. Search is debounced and queries Silo. Artwork requests
  carry authentication headers and are cached in memory.
- `MediaDetailView` displays movie and show details, seasons, episode thumbnails,
  watched indicators, and the next episode when Silo provides it.
- `PlaybackSource` selects a server-provided route from PlaybackInfo and never
  guesses a stream URL. AetherEngine 7.38.1 is the primary engine, pinned by
  the Xcode project. AVPlayer is a limited fallback for compatible streams that
  need no authentication headers. `PlaybackCoordinator` owns one session across
  fullscreen, the in-app mini-player, and system Picture in Picture.
  `PictureInPictureManager` supports manual PiP and arms automatic PiP for
  eligible fullscreen playback when the app becomes inactive. `Info.plist`
  declares background audio.

Third-party licenses and notices are in `CubbieStreamPlayerLab/Legal` and are
included in the IPA. Preserve them in every distributed build.

## Build and install

On macOS with Xcode installed, from the project directory run:

```sh
./scripts/build-ipa.sh
```

The script executes a Release `xcodebuild` for `generic/platform=iOS` with
`CODE_SIGNING_ALLOWED=NO`, stages `Payload/CubbieStream.app`, and creates
`~/Downloads/KyroX.ipa`. It checks that the app is unsigned and the IPA
contains the app, embedded playback frameworks, and third-party notices. It
uses `/tmp/CubbieStreamDerivedData` by default. To reuse a different build
cache, set `CUBBIE_DERIVED_DATA` before running the script.

Import the unsigned IPA into Feather, sign it with your certificate there, and
install the signed result on the iPhone. The script does not launch the iOS
Simulator or contact a production server.

For on-device artwork diagnostics without an Xcode-connected iPhone, build the
separate unsigned diagnostic IPA:

```sh
./scripts/build-diagnostic-ipa.sh
```

That Release-based build enables only the `ARTWORK_DIAGNOSTICS` compile flag,
labels the app **Kyro Diag**, and writes
`~/Downloads/Kyro-Artwork-Diagnostics.ipa`. Ordinary Release builds stay free of
the diagnostics UI and event buffer. Capture steps are in
`docs/artwork-device-check.md`.

## Verification

The focused deterministic checks in `Tests/` run with `swiftc` and need no
simulator. They cover playback routes, session transitions, controls and
browsing API queries. The generic iOS Release build verifies the full app.
Physical-device verification remains outstanding for the mini-player,
brightness gesture, manual and automatic PiP, background playback, and this
browsing overhaul.
