import Foundation

#if !ARTWORK_DIAGNOSTICS && !DEBUG
#error("Compile ArtworkDiagnosticsTests with -DARTWORK_DIAGNOSTICS or -DDEBUG")
#endif

// Include the production diagnostics source via a relative compile in the test
// runner. This file is compiled together with ArtworkDiagnostics.swift.

@main
struct ArtworkDiagnosticsTests {
    static func main() {
        ArtworkDiagnostics.clear()
        precondition(ArtworkDiagnostics.snapshot().isEmpty)

        let url = URL(string: "https://fixture.invalid/Items/abc/Images/Backdrop/0?tag=t")!
        precondition(ArtworkDiagnostics.kind(url) == "backdrop")
        precondition(ArtworkDiagnostics.media("02c10305-b6e1-0400-0000-000000000000") == "02c10305")
        precondition(ArtworkDiagnostics.media("short") == "short")

        ArtworkDiagnostics.record("display-wait media=02c10305 art=backdrop width=1200 surface=featured")
        ArtworkDiagnostics.record("http asset=\(ArtworkDiagnostics.asset(url)) kind=backdrop status=200 bytes=12 expectedBytes=12 ms=5 noStore=false noCache=false private=true maxAge=10 hasETag=false")
        ArtworkDiagnostics.record("display-success media=02c10305 art=backdrop surface=featured")

        let snap = ArtworkDiagnostics.snapshot()
        precondition(snap.count == 3)
        precondition(snap[0].contains("display-wait"))
        precondition(snap[1].contains("status=200"))
        precondition(snap[2].contains("display-success"))

        let exported = ArtworkDiagnostics.exportText()
        precondition(exported.contains("Kyro artwork diagnostics"))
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

        ArtworkDiagnostics.clear()
        precondition(ArtworkDiagnostics.snapshot().isEmpty)
        print("Artwork diagnostics tests passed")
    }
}
