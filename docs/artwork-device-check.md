# Kyro artwork check on an iPhone

The unsigned Release IPA verifies packaging, but it does not contain the DEBUG artwork logs. For timing evidence, run the Debug scheme from Xcode on a physical iPhone with a test account.

1. Open macOS Console, select the connected iPhone, and filter for subsystem `com.cubbiestream.app` and category `Artwork`. Start a screen recording on the iPhone.
2. For a cold image run, remove the app from the iPhone, reinstall the Debug build, open Home, and wait for the first posters. Record iPhone model, iOS version, Wi-Fi or cellular, and the time until the first visible poster appears.
3. Scroll several rows away and back. Switch to another tab and return to Home. Open a title, return, then revisit the same title. Mark each action's time in the recording.
4. Export the filtered Console log and recording. `display-hit` means a recreated tile reused a decoded image; `raw-hit` reused downloaded bytes; `download-joined` or `decode-joined` shared work. `http` shows status, received and expected bytes, duration, and cache-header flags. `display-missing` means no advertised image URL; `display-fallback` after an HTTP error indicates a failed image request.

Logs use short process-local asset hashes to associate events. They omit item IDs, server URLs, tokens, and credentials. A fresh app install clears the app's local URL cache; scrolling and tab return test warm reuse within the same session. Compare cold and warm runs separately. Actual artwork transfer times and server cache headers remain unknown until captured on a device.
