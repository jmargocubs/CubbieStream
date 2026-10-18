import Foundation

private struct EmptySessionStore: SessionStorage {
    func save(_ value: String, account: String) throws {}
    func read(account: String) -> String? { nil }
    func delete(account: String) {}
}

@MainActor
private final class LoadFixture {
    var movieCalls = 0
    var showCalls = 0
    var pauses = 0
    var failMoviesOnce = false

    func entries(for kind: SimklKind) -> [TopTenModel.Entry] {
        switch kind {
        case .movie: movieCalls += 1
        case .tv: showCalls += 1
        }
        if kind == .tv && showCalls == 1 { return [] }
        if kind == .movie && failMoviesOnce && movieCalls == 1 { return [] }
        let ranked = SimklRankedTitle(kind: kind, rank: 1, simklID: kind == .movie ? 1 : 2,
                                      title: "Fixture", year: nil, imdb: nil, tmdb: nil,
                                      tvdb: nil, posterPath: nil)
        return [TopTenModel.Entry(ranked: ranked, libraryItem: nil)]
    }
}

@main
struct TopTenLoadRetryTests {
    @MainActor static func main() async {
        let service = LibraryService(keychain: EmptySessionStore())
        let fixture = LoadFixture()
        let model = TopTenModel(entryLoader: { kind, _ in fixture.entries(for: kind) },
                                retryPause: { _ in fixture.pauses += 1 })
        await model.load(service: service)
        precondition(model.movies.count == 1 && model.shows.count == 1)
        precondition(fixture.movieCalls == 1 && fixture.showCalls == 2,
                     "Only the missing row should request rankings again")
        precondition(fixture.pauses == 1)
        await model.load(service: service)
        precondition(fixture.movieCalls == 1 && fixture.showCalls == 2,
                     "Re-entering Home must not reload successful rows")

        let bothMissing = LoadFixture()
        bothMissing.failMoviesOnce = true
        let initial = TopTenModel(entryLoader: { kind, _ in bothMissing.entries(for: kind) },
                                  retryPause: { _ in bothMissing.pauses += 1 })
        await initial.load(service: service)
        precondition(initial.movies.count == 1 && initial.shows.count == 1)
        precondition(bothMissing.movieCalls == 2 && bothMissing.showCalls == 2,
                     "An initial empty response must recover without tab navigation")
        print("Top Ten load retry tests passed")
    }
}
