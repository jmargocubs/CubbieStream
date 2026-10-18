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

Scroll-flash lines are kept in a separate buffer so HTTP traffic cannot drop
them. Copy Diagnostics includes that buffer under `--- flash`.

- `paint-appear` is the branch chosen when a card appears. `raw=hit` means
  the downloaded bytes are already stored, `raw=inflight` means that download
  is still running, and `raw=miss` means it has not started. `decoding=true`
  means a decode task is in flight. A dark card with `cache=true` or
  `reason=live-cache` had a decoded image and still painted the placeholder.
  `display-cancelled` includes `decoded=` and `raw=` at the moment the cell's
  task stopped. `branch=placeholder`
  with `state=false` means SwiftUI recreated the cell and did not have a
  matching image in view state. `reason=cache` means the decoded image was
  painted from memory. `reason=evicted` means that key was stored and later
  removed from the decoded cache. `reason=silent-drop` means the lookup missed
  without an eviction callback. `reason=cleared` follows an authentication
  scope change. `reason=never-stored` means this exact key was not decoded.
  `previousKeys` means the same card appeared with a different asset or width.
- `cache-store` and `cache-evict` record decoded-bitmap cost and the running
  resident total against `limit`. `memory-warning`, `scene`, and
  `scope-changed` / `cache-cleared` mark the other ways that cache can empty.
- `requested` is the view's pixel width. `width` and `keys` are the cache key
  actually used (`asset:kind:wWIDTH`). `prefetch` is how many neighbor
  prefetches were running.

## Detail hero events

Opening a movie or series logs the hero's path (`has=` lists the image types the
item exposes: `primary`, `thumb`, `backdrop`, or `none`):

- `hero-start` records whether a backdrop and a poster URL exist.
- `hero-wait stage=backdrop` is a backdrop that was not decoded yet. `raw=` shows
  `hit`, `inflight`, or `miss`. A `hero-wait` with no later `hero-success` and
  a matching `hero-cancelled` means the screen closed first (slow download).
- `hero-fallback to=poster after=no-backdrop|backdrop-failed` starts the poster.
  The matching `http` or `transport-failed` line tells whether the backdrop
  request failed or the item had none.
- `hero-success source=cache|download stage=backdrop|poster ms=` is a painted hero.
- `hero-missing reason=no-urls|backdrop-failed-no-poster|poster-failed` is a hero
  that stayed blank with a placeholder icon.

`display-missing` on a card now includes `has=` as well.

## Xcode Debug + Mac Console (optional)

1. Open macOS Console, select the connected iPhone, and filter for subsystem
   `com.cubbiestream.app` and category `Artwork`.
2. Reproduce the same Home steps, then export the filtered log.

`display-hit` means a recreated tile reused a decoded image. `raw-hit` means
the decoded image was gone but the raw-byte memory cache still had it.
`download-start` is a raw-byte cache miss. `http` then shows `fetch=localCache`
when URLCache served those bytes, or `fetch=networkLoad` when the phone asked
Silo again. It also shows status, received and expected bytes, duration, and
cache-header flags. `download-joined` or `decode-joined` means the card shared
work that was already running.

## Scroll placeholder flashes

Home discovery rows and library grids warm a few neighboring cards ahead of the
viewport. Recreated cells read the decoded cache synchronously on the first
frame. Loading placeholders use a quiet Black Orchid surface instead of bright
indigo. Cold first exposure can still show a short dark placeholder while the
network and decode finish.

To capture a scroll-back flash:

1. Clear the diagnostics buffer.
2. Open Home and wait until a row of artwork has appeared.
3. Scroll away from those cards, then scroll back until one flashes a blank
   placeholder. Repeat once after sending the app to the background and
   returning.
4. Copy Diagnostics. A proven revisit flash is `paint-appear` with
   `branch=placeholder` for a key that previously logged `cache-store`. The
   `reason` on that line is the mechanism. `display-success` alone does not
   show that the card stayed filled.

   On that same asset, the next byte line distinguishes the caches below the
   decoded image. `raw-hit` means only the decoded image was missing.
   `download-start` followed by `http` `fetch=localCache` means both memory
   caches missed and URLCache still had the bytes. `fetch=networkLoad` means
   URLCache missed too. `state=false cache=true branch=image` means view state
   was empty and the decoded cache still painted the card.
