# Capture a Kyro X Home report on iPhone

1. Open **Settings → Diagnostics** and turn on **Capture Diagnostics**.
2. For cold-start evidence, force-quit and relaunch Kyro X without reinstalling or clearing app data.
3. Leave Home open until its rows settle. Note which of Streaming Services, Trending Movies and Trending TV Shows populated. Switch to Movies or TV Shows and back, then revisit a Home shelf. Tap **Retry** once if it appears, and let the refresh settle. If reporting Collections, also open the affected collection and wait for the grid.
4. Return to Diagnostics and use **Share Report** or **Copy Report**. Review the report before sharing. Then turn capture off or use **Clear Diagnostics** to discard the in-memory events.

Reports contain no request URLs, headers, response bodies, or credentials. Event timestamps use device uptime. The first Home timing measures shelf presentation, not individual images. Compare `cache-store` and `silo-present` with the same asset and width to measure decoded-cache publication to SwiftUI selecting that bitmap, not physical display scanout. Build 18's `silo-paint` was an `onAppear` event, so its gap from `cache-store` is not a baseline for this transition timing. The recent TMDB request buffer is separate so a large availability scan cannot overwrite Home startup and row entries.

## Native Silo progression contract

Next Up uses the profile-scoped native `GET /api/v2/history` contract (series card ID plus exact watched episode ID) and the existing catalog seasons and episodes endpoints. It does not read Home shelf configuration. The independent wire implementation was checked against Silo Server's [OpenAPI contract](https://github.com/Silo-Server/silo-server/blob/90ec5a5f903ddf2449899ec5def06697664e647f/contracts/api/v2/openapi.json) and [history fixture](https://github.com/Silo-Server/silo-server/blob/90ec5a5f903ddf2449899ec5def06697664e647f/contracts/api/v2/fixtures/list_history_ok.json); no upstream code or fixture bytes were copied. Reads are bounded to three history pages, twelve completed series anchors, and thirty regular seasons per series.
