import Foundation
import Observation

@MainActor
@Observable
final class AppViewModel {
    var selectedTab: AppTab = .home
    var libraryService = LibraryService()

    func connect() { Task { await libraryService.refreshLibraries() } }
}

enum AppTab: String, CaseIterable, Identifiable {
    case home = "Home", movies = "Movies", shows = "TV Shows", live = "Live TV", search = "Search", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self { case .home: "house.fill"; case .movies: "film.fill"; case .shows: "tv.fill"; case .live: "dot.radiowaves.left.and.right"; case .search: "magnifyingglass"; case .settings: "gearshape.fill" }
    }
}
