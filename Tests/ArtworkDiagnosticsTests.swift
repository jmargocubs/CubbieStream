// host-test-define: ARTWORK_DIAGNOSTICS
import Foundation

#if !ARTWORK_DIAGNOSTICS && !DEBUG
#error("Compile ArtworkDiagnosticsTests with -DARTWORK_DIAGNOSTICS or -DDEBUG")
#endif

// Include the production diagnostics source via a relative compile in the test
// runner. This file is compiled together with ArtworkDiagnostics.swift.

@main
struct ArtworkDiagnosticsTests {
    static func main() {
        ArtworkDiagnostics.setEnabled(true)
        ArtworkDiagnostics.clear()
        precondition(ArtworkDiagnostics.snapshot().isEmpty)

        let url = URL(string: "https://fixture.invalid/Items/abc/Images/Backdrop/0?tag=t")!
        precondition(ArtworkDiagnostics.kind(url) == "backdrop")
        precondition(ArtworkDiagnostics.media("02c10305-b6e1-0400-0000-000000000000") == ArtworkDiagnostics.token("02c10305-b6e1-0400-0000-000000000000"))
        precondition(ArtworkDiagnostics.media("short") == ArtworkDiagnostics.token("short"))
        precondition(ArtworkDiagnostics.availableArt(primary: true, thumb: false, backdrop: true) == "primary,backdrop")
        precondition(ArtworkDiagnostics.availableArt(primary: false, thumb: false, backdrop: false) == "none")

        ArtworkDiagnostics.record("display-wait media=02c10305 art=backdrop width=1200 surface=featured")
        ArtworkDiagnostics.record("http asset=\(ArtworkDiagnostics.asset(url)) kind=backdrop status=200 bytes=12 expectedBytes=12 ms=5 noStore=false noCache=false private=true maxAge=10 hasETag=false")
        ArtworkDiagnostics.record("display-success media=02c10305 art=backdrop surface=featured")

        let snap = ArtworkDiagnostics.snapshot()
        precondition(snap.count == 3)
        precondition(snap[0].contains("display-wait"))
        precondition(snap[1].contains("status=200"))
        precondition(snap[2].contains("display-success"))

        let exported = ArtworkDiagnostics.exportText()
        precondition(exported.contains("HayReel artwork diagnostics"))
        precondition(exported.contains("no credentials, tokens, or full URLs"))
        precondition(!exported.contains("https://"))
        precondition(!exported.contains("AccessToken"))
        precondition(!exported.contains("api_key"))
        precondition(!exported.lowercased().contains("bearer "))

        // Fill past the bound and ensure the buffer stays capped.
        for i in 0..<500 {
            ArtworkDiagnostics.record("pad \(i)")
        }
        precondition(ArtworkDiagnostics.snapshot().count == 400)

        ArtworkDiagnostics.recordFlash("paint-appear branch=placeholder reason=evicted")
        ArtworkDiagnostics.recordFlash("cache-evict asset=AAAA")
        precondition(ArtworkDiagnostics.flashSnapshot().count == 2)
        for i in 0..<500 {
            ArtworkDiagnostics.record("crowd \(i)")
        }
        precondition(ArtworkDiagnostics.flashSnapshot().count == 2, "HTTP events must not evict flash evidence")
        precondition(ArtworkDiagnostics.flashSnapshot().joined(separator: "\n").contains("reason=evicted"))
        let flashed = ArtworkDiagnostics.exportText()
        precondition(flashed.contains("--- flash"))
        precondition(flashed.contains("paint-appear"))
        precondition(!flashed.contains("https://"))
        precondition(!flashed.lowercased().contains("bearer "))

        ArtworkDiagnostics.clear()
        precondition(ArtworkDiagnostics.snapshot().isEmpty)
        precondition(ArtworkDiagnostics.flashSnapshot().isEmpty)
        ArtworkDiagnostics.setEnabled(false)
        print("Artwork diagnostics tests passed")
    }
}
