# Kyro X — agent instructions

Kyro X is an independent universal media player for iPhone (Apple TV later). This branch,
`kyrox/universal-foundation` in `jmargocubs/CubbieStream`, is its only development line. These
instructions replace the earlier CubbieStream/Kyro delegation and auto-push rules.

## Workflow

- One lead model does the work in the main thread. Do not delegate to subagents, child tasks,
  other providers or extra threads unless the user explicitly asks in the current request.
- When parallel work is explicitly authorized in the current request, the lead may coordinate
  isolated agent worktrees. Keep workstreams on exclusive file ownership, use the shared contracts
  in `docs/parallel-workstreams-contract.md`, and integrate only after review and focused tests.
- Do not push, open pull requests or publish anything (IPAs, releases, source) without explicit
  approval for that specific action. Local commits on this branch are allowed.
- Never change production branches or worktrees: the original CubbieStream `main` checkout,
  `jmargocubs/Kyro` branches (`kyro/m1-rebrand`, `kyro/tvos*`, `kyro/labs*`) and their builds.
  The Kyro repository is a read-only donor.
- The coding agent does not archive or package IPAs. IPA packaging is a separate, explicitly
  requested task. Compile checks and host-side tests are allowed.
- Major functionality (playback, providers, profiles, UI flows) is only "done" after
  physical-iPhone acceptance by the user. Report compile/test results separately from device
  results and never claim device behavior that was not observed.

## Protected design

These are signature Kyro X features. Do not replace or redesign them; changes need approval.

1. Cinematic loading transition: `App/CinematicLoadingOverlay.swift`, driven by
   `PlayerEngine/PlaybackSurfacePolicy.swift` (`PlaybackLoadingPolicy`) and presented by
   `FullScreenPlaybackView` in `App/AppViews.swift`.
2. Nuvio-inspired player controls: `FullScreenPlaybackView`, `PlayerScrubberView`,
   `UpNextOverlay`, `PlaybackSettingsPanel` in `App/AppViews.swift`, `App/MiniPlayerView.swift`,
   and `PlayerEngine/PlayerControlState.swift`.

Playback stays `PlaybackSource → PlaybackCoordinator → AetherEngine`: one session, one engine,
one player UI for every provider.

## Providers and licensing

### Universal Home

- Kyro X permanently owns Home layout, row definitions, order, visibility and presentation.
  Provider-configured Home feeds must never control any of these. Adapters may extract recognized
  content and viewing signals, but only Kyro X defines shelves. No hero or alphabetical fallback.
- Default order: Universal Continue Watching, Streaming Services, Next Up, Recently Watched Live TV,
  Favorite Live TV Channels, Sports Today, My Teams, My Leagues, Upcoming Sports, Favorite Movies,
  Favorite TV Shows, Trending Movies, Trending TV Shows, Recently Added Movies, Recently Added TV Shows.
- Aggregate independent providers, safely reconcile identities and keep exact playback sources and
  progress. Hide empty rows without changing persisted visibility or ordering preferences. Keep
  loading, failure and empty states distinct. Use shared Sports Hub data only when available.
- Streaming Services requires verified, region-specific streaming availability for connected-library
  titles. Network and production credits alone are not availability. No service login; play locally
  available copies through their connected providers.

- No provider is required to launch. Silo, Jellyfin, (later) Plex, Emby and IPTV are optional
  providers behind `MediaServerAdapter`. Never show a planned provider as connectable.
- Native Silo is an entirely optional adapter, never an app-wide prerequisite. Do not require
  Silo authentication, a Silo server, Silo onboarding, or a global Silo session to launch,
  browse, display artwork, navigate, or resolve playback from other providers. Keep native
  Silo credentials, profile state, IDs, catalog and playback resolution inside its adapter;
  shared models and the single playback coordinator stay provider-neutral. A disconnected,
  failing, or removed Silo connection must not disrupt Jellyfin, IPTV, or another source.
  Native and compatibility Silo connections may coexist only without duplicating account
  catalog entries or assuming their content IDs are interchangeable. Preserve compatibility
  connections, favorites, and watch history when native Silo is added or removed.
- Silo-original code from `Silo-Server/silo-apple` (and Silo-derived files in `jmargocubs/Kyro`)
  is AGPL-3.0-or-later. The user approved reuse for licensing and implementation on November
  23, 2026, solely for optional native integration; record exact provenance and preserve
  required AGPL notices and source obligations. This does not authorize reverting to Silo-
  dependent application architecture. Kyro-original code (for example `Packages/KyroMediaCore`, `LiveTV`, `Kyro/*`) may be
  used; record provenance. Never use Silo logos or wordmarks as Kyro X branding.

## Safety

- Do not read, copy or commit credentials or signing material (`Config/Secrets.xcconfig`,
  `.env*`, `*.p8`, `*.p12`, `*.mobileprovision`, `*.cer`, keychains).
- Preserve uncommitted work and backups (`~/KyroBackups`). No `git reset --hard`, `clean`,
  rebase or branch deletion without an explicit request.
- Mac limits (M2, 8 GB): one heavy Xcode operation at a time (check `pgrep -fl xcodebuild`
  first), `-jobs 2`, shared DerivedData, no iOS Simulator unless the user approves.

## Skill routing

- SwiftUI, layout, view state, animation: `.agents/skills/kyro-swiftui/SKILL.md`.
- Debugging, crashes, playback or API failures: `.agents/skills/kyro-debug/SKILL.md`.
- Tests, builds, regression checks: `.agents/skills/kyro-test/SKILL.md`.

## Tests

- `Tests/` holds standalone `@main` programs compiled with `xcrun swiftc` together with the
  production files they use (see `.agents/skills/kyro-test/SKILL.md`). `scripts/run-host-tests.sh`
  runs the maintained set.
- `Packages/KyroXCore`: `swift test -j 2` on the Mac host.
