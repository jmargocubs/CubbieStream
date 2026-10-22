import Foundation
import Observation

@MainActor
@Observable
final class AppViewModel {
    var selectedTab: AppTab = .home
    var libraryService = LibraryService()

    init() {
#if DEBUG
        if KyroFixtureMode.isEnabled {
            libraryService = LibraryService(adapter: KyroFixtureMediaServerAdapter())
            libraryService.activateFixtureSession()
            Task { await libraryService.refreshLibraries() }
        }
#endif
    }

    func connect() { Task { await libraryService.refreshLibraries() } }
}

enum AppTab: String, CaseIterable, Identifiable {
    case home = "Home", movies = "Movies", shows = "TV Shows", live = "Live TV", discover = "Discover", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self { case .home: "house.fill"; case .movies: "film.fill"; case .shows: "tv.fill"; case .live: "dot.radiowaves.left.and.right"; case .discover: "sparkle.magnifyingglass"; case .settings: "gearshape.fill" }
    }
}
