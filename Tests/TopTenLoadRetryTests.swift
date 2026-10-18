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

    func ranking(for kind: SimklKind) -> [SimklRankedTitle] {
        switch kind {
        case .movie: movieCalls += 1
        case .tv: showCalls += 1
        }
        if kind == .tv && showCalls == 1 { return [] }
        if kind == .movie && failMoviesOnce && movieCalls == 1 { return [] }
        let ranked = SimklRankedTitle(kind: kind, rank: 1, simklID: kind == .movie ? 1 : 2,
                                      title: "Fixture", year: nil, imdb: nil, tmdb: nil,
                                      tvdb: nil, posterPath: nil)
        return [ranked]
    }
}

@MainActor
private final class ResolutionGate {
    var rankingCalls = 0
    var resolutionCalls = 0
    private var waiting: [SimklKind: [CheckedContinuation<Void, Never>]] = [:]
    private var openKinds = Set<SimklKind>()

    func ranking(for kind: SimklKind) -> [SimklRankedTitle] {
        rankingCalls += 1
        return [SimklRankedTitle(kind: kind, rank: 1, simklID: kind == .movie ? 1 : 2,
                                 title: "Fixture", year: nil, imdb: nil, tmdb: nil,
                                 tvdb: nil, posterPath: nil)]
    }

    func resolve(_ ranked: [SimklRankedTitle], kind: SimklKind) async -> [TopTenModel.Entry] {
        resolutionCalls += 1
        if !openKinds.contains(kind) {
            await withCheckedContinuation { waiting[kind, default: []].append($0) }
        }
        return ranked.map { TopTenModel.Entry(ranked: $0, libraryItem: nil) }
    }

    func release(_ kind: SimklKind) {
        openKinds.insert(kind)
        for waiter in waiting.removeValue(forKey: kind) ?? [] { waiter.resume() }
    }
}

@main
struct TopTenLoadRetryTests {
    @MainActor static func main() async {
        let service = LibraryService(keychain: EmptySessionStore())
        let fixture = LoadFixture()
        let model = TopTenModel(rankingLoader: { kind in fixture.ranking(for: kind) },
                                entryResolver: { ranked, _, _ in ranked.map { .init(ranked: $0, libraryItem: nil) } },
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
        let initial = TopTenModel(rankingLoader: { kind in bothMissing.ranking(for: kind) },
                                  entryResolver: { ranked, _, _ in ranked.map { .init(ranked: $0, libraryItem: nil) } },
                                  retryPause: { _ in bothMissing.pauses += 1 })
        await initial.load(service: service)
        precondition(initial.movies.count == 1 && initial.shows.count == 1)
        precondition(bothMissing.movieCalls == 2 && bothMissing.showCalls == 2,
                     "An initial empty response must recover without tab navigation")

        let gate = ResolutionGate()
        let delayed = TopTenModel(rankingLoader: { kind in gate.ranking(for: kind) },
                                  entryResolver: { ranked, kind, _ in await gate.resolve(ranked, kind: kind) })
        let loading = Task { await delayed.load(service: service) }
        for _ in 0..<1_000 where gate.resolutionCalls < 2 {
            try? await Task.sleep(for: .milliseconds(1))
        }
        precondition(gate.resolutionCalls == 2)
        precondition(delayed.movies.count == 1 && delayed.shows.count == 1,
                     "Rankings must be visible while Silo matching is still pending")
        precondition(delayed.movies[0].matchPending && delayed.shows[0].matchPending,
                     "Unresolved titles must not be labeled as absent from the library")
        gate.release(.movie)
        for _ in 0..<1_000 where delayed.movies[0].matchPending {
            try? await Task.sleep(for: .milliseconds(1))
        }
        precondition(!delayed.movies[0].matchPending && delayed.shows[0].matchPending,
                     "Each row must finish matching without waiting for the other catalog")
        loading.cancel()
        gate.release(.tv)
        await loading.value
        precondition(delayed.movies.count == 1 && delayed.shows.count == 1)
        await delayed.load(service: service)
        precondition(gate.rankingCalls == 2,
                     "Task cancellation must resume matching without refetching rankings")
        precondition(gate.resolutionCalls == 3,
                     "Already matched rows must not rescan the catalog")
        precondition(!delayed.movies[0].matchPending && !delayed.shows[0].matchPending)
        print("Top Ten load retry tests passed")
    }
}
