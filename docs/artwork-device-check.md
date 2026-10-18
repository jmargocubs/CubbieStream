# Kyro artwork check on an iPhone

Ordinary Release IPAs do **not** include artwork diagnostics. Use the dedicated
unsigned diagnostic IPA (`scripts/build-diagnostic-ipa.sh`) for Feather installs,
or an Xcode Debug build when the phone is connected to a Mac.

## Feather diagnostic IPA (recommended when away from the Mac)

1. Install `Kyro-Artwork-Diagnostics.ipa` with Feather. The home-screen name is
   **Kyro Diag**.
2. Open Settings → **Artwork Diagnostics** → **Clear Buffer**.
3. Go to Home. Wait on the Hollyoaks featured card (text + Details visible).
4. Scroll Continue Watching / Unwatched and note any blank gradient cards.
5. Optionally open Movies and confirm a working poster as a control.
6. Return to Settings → Artwork Diagnostics.
7. Tap **Copy Diagnostics** or **Share** and send the text from the phone.

Events use truncated media IDs (`media=02c10305`), artwork kinds
(`art=backdrop|primary|thumb`), short asset hashes, HTTP status/bytes/ms, and
display outcomes (`display-hit`, `display-wait`, `display-success`,
`display-missing`, `display-fallback`, `display-cancelled`, `display-stale`).
They never include credentials, tokens, or full server URLs.

## Xcode Debug + Mac Console (optional)

1. Open macOS Console, select the connected iPhone, and filter for subsystem
   `com.cubbiestream.app` and category `Artwork`.
2. Reproduce the same Home steps, then export the filtered log.

`display-hit` means a recreated tile reused a decoded image; `raw-hit` reused
downloaded bytes; `download-joined` or `decode-joined` shared work. `http`
shows status, received and expected bytes, duration, and cache-header flags.

## Scroll placeholder flashes

Home discovery rows and library grids warm a few neighboring cards ahead of the
viewport. Recreated cells read the decoded cache synchronously on the first
frame. Loading placeholders use a quiet Black Orchid surface instead of bright
indigo. Cold first exposure can still show a short dark placeholder while the
network and decode finish; revisiting a warm card should not flash blue.
