import Foundation

@main
struct DiagnosticsReportTests {
    static func main() async throws {
        let previous = ArtworkDiagnostics.isEnabled
        defer { ArtworkDiagnostics.setEnabled(previous); ArtworkDiagnostics.clear() }
        ArtworkDiagnostics.clear()
        ArtworkDiagnostics.setEnabled(false)
        ArtworkDiagnostics.record(.home, "not retained")
        precondition(ArtworkDiagnostics.reportSections()[.home] == nil)
        ArtworkDiagnostics.setEnabled(true)
        ArtworkDiagnostics.record(.home, "snapshot hit=true ms=12")
        ArtworkDiagnostics.record(.collections, "membership returned=2")
        ArtworkDiagnostics.record(.providers, "validate verified=true")
        let signedURL = URL(string: "https://fixture.invalid/Images/Primary?token=fixture-secret")!
        ArtworkDiagnostics.response(url: signedURL, http: nil, bytes: 0, since: 0, fetch: "fixture")
        let tmdb = TMDBTrendingClient(token: "fixture-tmdb-secret") { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
            return (Data("fixture-response-secret".utf8), response)
        }
        do {
            _ = try await tmdb.weeklyTrending(.movie)
            preconditionFailure("Expected unauthorized")
        } catch TMDBError.unauthorized {}
        let sections = ArtworkDiagnostics.reportSections()
        precondition(sections[.home]?.contains(where: { $0.contains("status=401") }) == true)
        precondition(sections[.collections]?.count == 1 && sections[.providers]?.count == 1)
        let report = sections.values.flatMap { $0 }.joined(separator: "\n")
        precondition(!report.contains("fixture.invalid") && !report.contains("secret"))
        precondition(ArtworkDiagnostics.safeRegion("US") == "US")
        precondition(ArtworkDiagnostics.safeRegion("fixture-secret") == "unavailable")
        for index in 0..<450 { ArtworkDiagnostics.recordHomeRequest("test index=\(index)") }
        let home = ArtworkDiagnostics.reportSections()[.home] ?? []
        precondition(home.count == 402 && home.first?.contains("snapshot") == true)
        precondition(home.last?.hasSuffix("index=449") == true)
        ArtworkDiagnostics.clear()
        precondition(ArtworkDiagnostics.reportSections().values.allSatisfy(\.isEmpty))
    }
}
