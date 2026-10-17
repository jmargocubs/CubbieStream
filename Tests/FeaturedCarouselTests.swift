import Foundation

private func movie(_ id: String, year: Int? = 2026, minutes: Int? = 120,
                   genres: [String] = [], progress: Int64 = 0, backdrop: Bool = false) -> MediaItem {
    MediaItem(id: id, title: "Title \(id)", subtitle: "sub", kind: .movie,
              imageURL: URL(string: "https://example.test/\(id)"),
              backdropURL: backdrop ? URL(string: "https://example.test/\(id)/bd") : nil,
              accent: "purple", overview: "overview", year: year, genres: genres,
              runtimeMinutes: minutes, resumePositionTicks: progress)
}

private func series(_ id: String) -> MediaItem {
    MediaItem(id: id, title: "Series \(id)", subtitle: "sub", kind: .series,
              imageURL: nil, accent: "orange", year: 2025, genres: ["Drama"])
}

@main
struct FeaturedCarouselTests {
    static func main() {
        // 1. Round-robin mix, dedup by id, deterministic order.
        let m1 = movie("m1"), m2 = movie("m2"), m3 = movie("m3")
        let s1 = series("s1")
        let mixed = FeaturedTitleSelector.select(sources: [[m1, m2], [s1], [m3, m1]])
        precondition(mixed.map(\.id) == ["m1", "s1", "m3", "m2"], "Round-robin mix with dedup")

        // 2. Cap at the maximum.
        let many = (1...12).map { movie("m\($0)") }
        precondition(FeaturedTitleSelector.select(sources: [many]).count == FeaturedTitleSelector.maxCount)

        // 3. Empty and small libraries.
        precondition(FeaturedTitleSelector.select(sources: [[], [], []]).isEmpty)
        let small = FeaturedTitleSelector.select(sources: [[m1, m2]])
        precondition(small.count == 2, "A library with fewer than five titles returns what exists")

        // 4. Live entries are never featured.
        let live = MediaItem(id: "live1", title: "Channel", subtitle: "", kind: .live,
                             imageURL: nil, accent: "teal")
        precondition(FeaturedTitleSelector.select(sources: [[live, m1]]).map(\.id) == ["m1"])

        // 5. Metadata and action-title fallbacks.
        let bare = MediaItem(id: "bare", title: "Bare", subtitle: "", kind: .movie,
                             imageURL: nil, accent: "purple")
        precondition(FeaturedTitleSelector.metadataLine(for: bare) == "Movie")
        precondition(FeaturedTitleSelector.metadataLine(for: movie("m", year: 2019, minutes: 95, genres: ["Action"])) == "Movie · 2019 · 95 min · Action")
        precondition(FeaturedTitleSelector.actionTitle(for: movie("m"), hasNextUp: false) == "Play")
        precondition(FeaturedTitleSelector.actionTitle(for: movie("m", progress: 1_000), hasNextUp: false) == "Resume")
        precondition(FeaturedTitleSelector.actionTitle(for: s1, hasNextUp: true) == "Play Episode")
        precondition(FeaturedTitleSelector.actionTitle(for: s1, hasNextUp: false) == "Details")

        // 6. Play/Resume and Details routing.
        precondition(FeaturedPlaybackRouter.plan(for: movie("m"), nextUpID: nil) == .play(itemID: "m"))
        let ep = MediaItem(id: "e1", title: "Ep", subtitle: "", kind: .episode, imageURL: nil, accent: "teal")
        precondition(FeaturedPlaybackRouter.plan(for: ep, nextUpID: nil) == .play(itemID: "e1"))
        precondition(FeaturedPlaybackRouter.plan(for: s1, nextUpID: "e9") == .play(itemID: "e9"))
        precondition(FeaturedPlaybackRouter.plan(for: s1, nextUpID: nil) == .openDetails)
        precondition(FeaturedPlaybackRouter.plan(for: live, nextUpID: nil) == .openDetails)

        // 7. Auto-advance lifecycle.
        precondition(FeaturedAutoAdvance.isEnabled(itemCount: 3, reduceMotion: false, isVisible: true, isInteracting: false, isAppActive: true))
        precondition(!FeaturedAutoAdvance.isEnabled(itemCount: 1, reduceMotion: false, isVisible: true, isInteracting: false, isAppActive: true))
        precondition(!FeaturedAutoAdvance.isEnabled(itemCount: 3, reduceMotion: true, isVisible: true, isInteracting: false, isAppActive: true), "Reduce Motion disables autoplay")
        precondition(!FeaturedAutoAdvance.isEnabled(itemCount: 3, reduceMotion: false, isVisible: false, isInteracting: false, isAppActive: true), "Hidden carousel pauses autoplay")
        precondition(!FeaturedAutoAdvance.isEnabled(itemCount: 3, reduceMotion: false, isVisible: true, isInteracting: true, isAppActive: true), "Dragging or pressing pauses autoplay")
        precondition(!FeaturedAutoAdvance.isEnabled(itemCount: 3, reduceMotion: false, isVisible: true, isInteracting: false, isAppActive: false), "Inactive app pauses autoplay")
        precondition(FeaturedAutoAdvance.nextIndex(current: 0, count: 3) == 1)
        precondition(FeaturedAutoAdvance.nextIndex(current: 2, count: 3) == 0, "Autoplay wraps around")
        precondition(FeaturedAutoAdvance.nextIndex(current: 0, count: 0) == 0)

        // 8. Titles without backdrop artwork still select cleanly.
        let noArt = FeaturedTitleSelector.select(sources: [[series("x"), movie("y", backdrop: false)]])
        precondition(noArt.map(\.id) == ["x", "y"], "Missing artwork does not drop a title")
        precondition(noArt.allSatisfy { $0.backdropURL == nil })

        // 9. Primary action collapses to a single Details affordance when a title
        //    cannot be played directly, so the card never renders Details twice.
        precondition(FeaturedTitleSelector.primaryAction(for: movie("m"), hasNextUp: false) == .play(title: "Play"))
        precondition(FeaturedTitleSelector.primaryAction(for: movie("m", progress: 1_000), hasNextUp: false) == .play(title: "Resume"))
        precondition(FeaturedTitleSelector.primaryAction(for: s1, hasNextUp: true) == .play(title: "Play Episode"))
        precondition(FeaturedTitleSelector.primaryAction(for: s1, hasNextUp: false) == .details)
        precondition(FeaturedTitleSelector.primaryAction(for: live, hasNextUp: false) == .details)
        precondition(FeaturedTitleSelector.actionTitle(for: s1, hasNextUp: false) == "Details",
                     "Label and primary action stay in sync")

        print("Featured carousel tests passed")
    }
}
