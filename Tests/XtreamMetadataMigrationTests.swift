import Foundation

@main struct XtreamMetadataMigrationTests {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = UUID()
        let source = directory.appendingPathComponent("response.json")
        for kind in IPTVVODKind.allCases {
            let store = IPTVVODStore(directory: directory, providerID: provider, kind: kind)
            let field = kind == .movie ? "stream_id" : "series_id"
            try Data("[{\"\(field)\":7,\"name\":\"Example\"}]".utf8).write(to: source)
            _ = try store.build(from: source, kind: kind)
            precondition(store.needsMetadataMigration, "No revision marker before successful persistence")
            let payload = "[{\"\(field)\":7,\"name\":\"Example\",\"tmdb_id\":0,\"tmdb\":42,\"imdb_id\":\"invalid\",\"imdb\":\"tt1234\"}]"
            try Data(payload.utf8).write(to: source)
            let summary = try store.build(from: source, kind: kind)
            store.saveSummary(summary)
            precondition(summary.tmdbCount == 1 && summary.imdbCount == 1)
            precondition(!store.needsMetadataMigration)
            let restarted = IPTVVODStore(directory: directory, providerID: provider, kind: kind)
            var saved = try restarted.record(id: 7)
            precondition(saved?.tmdbID == 42)
            try Data("[{\"\(field)\":7,\"name\":\"Example\"}]".utf8).write(to: source)
            _ = try restarted.build(from: source, kind: kind)
            saved = try restarted.record(id: 7)
            precondition(saved?.tmdbID == 42, "Omitted list IDs preserve known IDs")
            try restarted.saveMetadata(id: 7, data: Data(#"{"info":{"tmdb_id":99,"imdb_id":"tt5678"}}"#.utf8))
            // List IDs stay authoritative; on-demand IDs fill missing fields.
            saved = try restarted.record(id: 7)
            precondition(saved?.tmdbID == 42)
            try restarted.saveMetadata(id: 8, data: Data(#"{"info":{"tmdb_id":"123"}}"#.utf8))
            try Data("[{\"\(field)\":7,\"name\":\"Example\"},".utf8).write(to: source)
            do { _ = try restarted.build(from: source, kind: kind); fatalError("Truncated catalog accepted") }
            catch IPTVError.unsupportedResponse { }
            let count = try restarted.count()
            precondition(count == 1)
            let isolated = IPTVVODStore(directory: directory, providerID: UUID(), kind: kind)
            precondition(!isolated.exists)
        }
        let numeric = IPTVVODRecordParser.record(from: Data(#"{"stream_id":1,"name":"Movie","tmdb_id":456}"#.utf8), kind: .movie)
        precondition(numeric?.tmdbID == 456)
        let invalid = IPTVVODRecordParser.externalIDs(["tmdb_id": true, "tmdb": 12.5])
        precondition(invalid.tmdb == nil)
        print("Xtream metadata migration tests passed")
    }
}
