import Foundation
import Observation

/// Persists HayReel rooms and the active room used to filter Universal Home shelves.
@MainActor
@Observable
final class HayReelRoomsStore {
    private(set) var state: HayReelRoomsState

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        state = HayReelRoomsPresentation.loadState(from: defaults)
    }

    var rooms: [HayReelRoom] { state.rooms }

    var activeRoom: HayReelRoom? { state.activeRoom }

    var settingsLabel: String {
        HayReelRoomsPresentation.settingsLabel(state: state)
    }

    func select(_ roomID: String) {
        guard state.rooms.contains(where: { $0.id == roomID }) else { return }
        state.activeRoomID = roomID
        persist()
    }

    func upsert(_ room: HayReelRoom) {
        var next = room
        next.name = HayReelRoomsPresentation.sanitizedName(next.name)
        if next.systemImage.isEmpty { next.systemImage = "house.fill" }
        if let index = state.rooms.firstIndex(where: { $0.id == next.id }) {
            state.rooms[index] = next
        } else {
            guard state.rooms.count < HayReelRoomsPresentation.maxRooms else { return }
            state.rooms.append(next)
        }
        if !state.rooms.contains(where: { $0.id == state.activeRoomID }) {
            state.activeRoomID = next.id
        }
        persist()
    }

    @discardableResult
    func addRoom(name: String, systemImage: String, kidsSafe: Bool = false) -> HayReelRoom? {
        guard state.rooms.count < HayReelRoomsPresentation.maxRooms else { return nil }
        let room = HayReelRoomsPresentation.makeRoom(
            name: name, systemImage: systemImage, kidsSafe: kidsSafe)
        state.rooms.append(room)
        persist()
        return room
    }

    func delete(id: String) {
        guard HayReelRoomsPresentation.canDelete(state: state, roomID: id) else { return }
        state.rooms.removeAll { $0.id == id }
        if state.activeRoomID == id {
            state.activeRoomID = state.rooms[0].id
        }
        persist()
    }

    func resetToDefaults() {
        state = HayReelRoomsPresentation.defaultState()
        persist()
    }

    func toggleHiddenRow(_ row: UniversalHomeRow, in roomID: String) {
        guard let index = state.rooms.firstIndex(where: { $0.id == roomID }) else { return }
        if state.rooms[index].hiddenRows.contains(row) {
            state.rooms[index].hiddenRows.remove(row)
        } else {
            state.rooms[index].hiddenRows.insert(row)
        }
        persist()
    }

    func setKidsSafe(_ enabled: Bool, for roomID: String) {
        guard let index = state.rooms.firstIndex(where: { $0.id == roomID }) else { return }
        state.rooms[index].kidsSafe = enabled
        persist()
    }

    func effectiveHidden(globalHidden: Set<UniversalHomeRow>) -> Set<UniversalHomeRow> {
        HayReelRoomsPresentation.effectiveHidden(room: activeRoom, globalHidden: globalHidden)
    }

    func visibleRows(
        preferences: UniversalHomePreferences,
        populated: Set<UniversalHomeRow>
    ) -> [UniversalHomeRow] {
        HayReelRoomsPresentation.visibleRows(
            order: preferences.orderedRows,
            room: activeRoom,
            globalHidden: preferences.hidden,
            populated: populated
        )
    }

    private func persist() {
        HayReelRoomsPresentation.saveState(state, to: defaults)
    }
}
