import Foundation

/// Rooms-style Home organization for HayReel.
/// Each room layers shelf visibility on top of global Customize Home prefs.
/// Behavior/API only — no Silo or fork code.

struct HayReelRoom: Identifiable, Codable, Equatable, Sendable, Hashable {
    var id: String
    var name: String
    var systemImage: String
    /// Extra shelves hidden while this room is active (unioned with global hidden).
    var hiddenRows: Set<UniversalHomeRow>
    /// Applies the built-in kids-safe shelf mask on top of `hiddenRows`.
    var kidsSafe: Bool

    init(
        id: String = UUID().uuidString,
        name: String,
        systemImage: String,
        hiddenRows: Set<UniversalHomeRow> = [],
        kidsSafe: Bool = false
    ) {
        self.id = id
        self.name = name
        self.systemImage = systemImage
        self.hiddenRows = hiddenRows
        self.kidsSafe = kidsSafe
    }
}

struct HayReelRoomsState: Codable, Equatable, Sendable {
    var rooms: [HayReelRoom]
    var activeRoomID: String

    var activeRoom: HayReelRoom? {
        rooms.first { $0.id == activeRoomID } ?? rooms.first
    }
}

enum HayReelRoomsPresentation {
    static let stateKey = "hayreel.ios.rooms.state"
    static let maxRooms = 12

    /// Shelves kept out of kids-safe rooms by default.
    static let kidsSafeHiddenRows: Set<UniversalHomeRow> = [
        .sportsToday, .myTeams, .myLeagues, .upcomingSports,
        .trendingMovies, .recentLive,
    ]

    static let theaterHiddenRows: Set<UniversalHomeRow> = [
        .sportsToday, .myTeams, .myLeagues, .upcomingSports,
        .recentLive, .favoriteLive,
    ]

    static let sportsDenHiddenRows: Set<UniversalHomeRow> = [
        .streamingServices, .favoriteMovies, .favoriteShows,
        .trendingMovies, .trendingShows, .recentMovies, .recentShows,
    ]

    static func defaultState() -> HayReelRoomsState {
        let living = HayReelRoom(
            id: "room.living",
            name: "Living Room",
            systemImage: "sofa.fill"
        )
        let theater = HayReelRoom(
            id: "room.theater",
            name: "Theater",
            systemImage: "theatermasks.fill",
            hiddenRows: theaterHiddenRows
        )
        let sports = HayReelRoom(
            id: "room.sports",
            name: "Sports Den",
            systemImage: "sportscourt.fill",
            hiddenRows: sportsDenHiddenRows
        )
        let kids = HayReelRoom(
            id: "room.kids",
            name: "Kids",
            systemImage: "figure.and.child.holdinghands",
            kidsSafe: true
        )
        return HayReelRoomsState(rooms: [living, theater, sports, kids], activeRoomID: living.id)
    }

    static func loadState(from defaults: UserDefaults) -> HayReelRoomsState {
        guard let data = defaults.data(forKey: stateKey),
              let decoded = try? JSONDecoder().decode(HayReelRoomsState.self, from: data),
              !decoded.rooms.isEmpty
        else { return defaultState() }
        var state = decoded
        if !state.rooms.contains(where: { $0.id == state.activeRoomID }) {
            state.activeRoomID = state.rooms[0].id
        }
        return state
    }

    static func saveState(_ state: HayReelRoomsState, to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: stateKey)
    }

    static func settingsLabel(state: HayReelRoomsState) -> String {
        guard let active = state.activeRoom else { return "Rooms" }
        if state.rooms.count <= 1 { return "Rooms · \(active.name)" }
        return "Rooms · \(active.name) (\(state.rooms.count))"
    }

    static func effectiveHidden(
        room: HayReelRoom?,
        globalHidden: Set<UniversalHomeRow>
    ) -> Set<UniversalHomeRow> {
        var hidden = globalHidden
        guard let room else { return hidden }
        hidden.formUnion(room.hiddenRows)
        if room.kidsSafe {
            hidden.formUnion(kidsSafeHiddenRows)
        }
        return hidden
    }

    static func visibleRows(
        order: [UniversalHomeRow],
        room: HayReelRoom?,
        globalHidden: Set<UniversalHomeRow>,
        populated: Set<UniversalHomeRow>
    ) -> [UniversalHomeRow] {
        let hidden = effectiveHidden(room: room, globalHidden: globalHidden)
        var seen = Set<UniversalHomeRow>()
        return (order + UniversalHomeRow.allCases)
            .filter { seen.insert($0).inserted }
            .filter { !hidden.contains($0) && populated.contains($0) }
    }

    static func suggestedIcons() -> [String] {
        [
            "sofa.fill", "theatermasks.fill", "sportscourt.fill",
            "figure.and.child.holdinghands", "bed.double.fill",
            "desktopcomputer", "tv.fill", "gamecontroller.fill",
            "headphones", "house.fill",
        ]
    }

    static func makeRoom(name: String, systemImage: String, kidsSafe: Bool = false) -> HayReelRoom {
        HayReelRoom(
            name: sanitizedName(name),
            systemImage: systemImage.isEmpty ? "house.fill" : systemImage,
            kidsSafe: kidsSafe
        )
    }

    static func sanitizedName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Room" }
        return String(trimmed.prefix(28))
    }

    static func canDelete(state: HayReelRoomsState, roomID: String) -> Bool {
        state.rooms.count > 1 && state.rooms.contains { $0.id == roomID }
    }
}
