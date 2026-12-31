import Foundation

@main
struct HayReelRoomsTests {
    @MainActor static func main() async {
        testDefaultRooms()
        testEffectiveVisibility()
        testStorePersistenceAndCRUD()
        print("HayReelRoomsTests passed")
    }

    private static func testDefaultRooms() {
        let state = HayReelRoomsPresentation.defaultState()
        precondition(state.rooms.count == 4)
        precondition(state.activeRoom?.name == "Living Room")
        precondition(state.rooms.contains { $0.kidsSafe })
        precondition(
            HayReelRoomsPresentation.settingsLabel(state: state) == "Rooms · Living Room (4)"
        )
    }

    private static func testEffectiveVisibility() {
        let kids = HayReelRoomsPresentation.defaultState().rooms.first { $0.kidsSafe }!
        let hidden = HayReelRoomsPresentation.effectiveHidden(
            room: kids, globalHidden: [.streamingServices])
        precondition(hidden.contains(.streamingServices))
        precondition(hidden.contains(.sportsToday))
        precondition(hidden.contains(.myTeams))
        precondition(!hidden.contains(.continueWatching))

        let living = HayReelRoomsPresentation.defaultState().rooms.first { $0.name == "Living Room" }!
        let open = HayReelRoomsPresentation.visibleRows(
            order: UniversalHomeRow.allCases,
            room: living,
            globalHidden: [],
            populated: [.continueWatching, .sportsToday]
        )
        precondition(open == [.continueWatching, .sportsToday])

        let kidsVisible = HayReelRoomsPresentation.visibleRows(
            order: UniversalHomeRow.allCases,
            room: kids,
            globalHidden: [],
            populated: [.continueWatching, .sportsToday, .favoriteShows]
        )
        precondition(kidsVisible == [.continueWatching, .favoriteShows])
        precondition(!kidsVisible.contains(.sportsToday))
    }

    @MainActor
    private static func testStorePersistenceAndCRUD() {
        let suite = "HayReelRoomsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = HayReelRoomsStore(defaults: defaults)
        precondition(store.rooms.count == 4)
        let added = store.addRoom(name: "  Bedroom  ", systemImage: "bed.double.fill")
        precondition(added?.name == "Bedroom")
        precondition(store.rooms.count == 5)

        store.select(added!.id)
        precondition(store.activeRoom?.id == added!.id)

        store.toggleHiddenRow(.nextUp, in: added!.id)
        precondition(store.activeRoom?.hiddenRows.contains(.nextUp) == true)

        store.delete(id: added!.id)
        precondition(store.rooms.count == 4)
        precondition(store.activeRoom?.name == "Living Room")

        let reloaded = HayReelRoomsStore(defaults: defaults)
        precondition(reloaded.rooms.count == 4)
        precondition(reloaded.activeRoom?.name == "Living Room")

        store.resetToDefaults()
        precondition(store.rooms.map(\.name) == ["Living Room", "Theater", "Sports Den", "Kids"])
    }
}
