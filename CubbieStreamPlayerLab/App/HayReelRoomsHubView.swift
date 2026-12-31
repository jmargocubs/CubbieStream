import SwiftUI

/// Settings hub for HayReel rooms — named Home layouts with shelf filters.
struct HayReelRoomsHubView: View {
    @Bindable var store: HayReelRoomsStore
    @State private var draftName = ""
    @State private var draftIcon = "house.fill"
    @State private var editing: HayReelRoom?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HayReelMetrics.largePadding) {
                header
                activeSection
                roomsSection
                addSection
                resetSection
            }
            .padding(.horizontal, HayReelMetrics.padding)
            .padding(.top, HayReelMetrics.smallPadding)
            .padding(.bottom, HayReelMetrics.largePadding)
        }
        .background(HayReelColor.background.ignoresSafeArea())
        .navigationTitle("Rooms")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(HayReelColor.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .sheet(item: $editing) { room in
            NavigationStack {
                roomEditor(room)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { editing = nil }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ROOMS")
                .font(.caption.bold())
                .tracking(1.2)
                .foregroundStyle(HayReelColor.secondaryText)
            Text("Home layouts for every space")
                .font(.hayHeadline)
                .foregroundStyle(HayReelColor.onSurface)
            Text("Switch Living Room, Theater, Sports Den, or Kids on Home. Each room can hide shelves on top of Customize Home.")
                .font(.caption)
                .foregroundStyle(HayReelColor.secondaryText)
        }
    }

    private var activeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("ACTIVE")
            if let active = store.activeRoom {
                Label(active.name, systemImage: active.systemImage)
                    .font(.haySubheadline)
                    .foregroundStyle(HayReelColor.onSurface)
                    .padding(HayReelMetrics.padding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
            }
        }
    }

    private var roomsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("YOUR ROOMS")
            ForEach(store.rooms) { room in
                HStack(spacing: 12) {
                    Button {
                        store.select(room.id)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: room.systemImage)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(room.name)
                                    .font(.haySubheadline)
                                Text(subtitle(for: room))
                                    .font(.caption)
                                    .foregroundStyle(HayReelColor.secondaryText)
                            }
                            Spacer(minLength: 0)
                            if store.activeRoom?.id == room.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(HayReelColor.onSurface)
                            }
                        }
                        .foregroundStyle(HayReelColor.onSurface)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        editing = room
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(HayReelColor.secondaryText)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit \(room.name)")
                }
                .padding(HayReelMetrics.padding)
                .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
            }
        }
    }

    private var addSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("ADD ROOM")
            TextField("Room name", text: $draftName)
                .textFieldStyle(.plain)
                .padding(12)
                .background(HayReelColor.surfaceVariant, in: RoundedRectangle(cornerRadius: HayReelMetrics.smallCornerRadius))
                .foregroundStyle(HayReelColor.onSurface)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(HayReelRoomsPresentation.suggestedIcons(), id: \.self) { icon in
                        Button {
                            draftIcon = icon
                        } label: {
                            Image(systemName: icon)
                                .font(.body.weight(.semibold))
                                .frame(width: 40, height: 40)
                                .background(
                                    draftIcon == icon
                                        ? HayReelColor.onSurface.opacity(0.18)
                                        : HayReelColor.chromeRestingFill,
                                    in: Circle()
                                )
                                .overlay(
                                    Circle().strokeBorder(
                                        draftIcon == icon
                                            ? HayReelColor.onSurface.opacity(0.35)
                                            : HayReelColor.chromeRestingBorder
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(HayReelColor.onSurface)
                    }
                }
            }

            Button {
                let name = draftName
                if store.addRoom(name: name, systemImage: draftIcon) != nil {
                    draftName = ""
                }
            } label: {
                Text("Add room")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(HayReelColor.chromeRestingFill, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
            }
            .buttonStyle(.plain)
            .foregroundStyle(HayReelColor.onSurface)
            .disabled(store.rooms.count >= HayReelRoomsPresentation.maxRooms)
        }
        .padding(HayReelMetrics.padding)
        .background(HayReelColor.surface, in: RoundedRectangle(cornerRadius: HayReelMetrics.cornerRadius))
    }

    private var resetSection: some View {
        Button {
            store.resetToDefaults()
        } label: {
            Text("Restore default rooms")
                .font(.caption.weight(.semibold))
                .foregroundStyle(HayReelColor.secondaryText)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func roomEditor(_ room: HayReelRoom) -> some View {
        let binding = store.rooms.first(where: { $0.id == room.id }) ?? room
        List {
            Section("Name") {
                TextField("Name", text: Binding(
                    get: { store.rooms.first(where: { $0.id == room.id })?.name ?? room.name },
                    set: { value in
                        var next = binding
                        next.name = value
                        store.upsert(next)
                    }
                ))
            }
            Section("Icon") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 8) {
                    ForEach(HayReelRoomsPresentation.suggestedIcons(), id: \.self) { icon in
                        Button {
                            var next = binding
                            next.systemImage = icon
                            store.upsert(next)
                        } label: {
                            Image(systemName: icon)
                                .frame(width: 44, height: 44)
                                .background(
                                    (store.rooms.first(where: { $0.id == room.id })?.systemImage ?? room.systemImage) == icon
                                        ? Color.primary.opacity(0.12)
                                        : Color.clear,
                                    in: Circle()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Section {
                Toggle("Kids-safe shelf mask", isOn: Binding(
                    get: { store.rooms.first(where: { $0.id == room.id })?.kidsSafe ?? room.kidsSafe },
                    set: { store.setKidsSafe($0, for: room.id) }
                ))
            } footer: {
                Text("Hides sports and some trending/live shelves while this room is active.")
            }
            Section("Hide shelves in this room") {
                ForEach(UniversalHomeRow.allCases) { row in
                    Toggle(row.title, isOn: Binding(
                        get: {
                            store.rooms.first(where: { $0.id == room.id })?.hiddenRows.contains(row)
                                ?? room.hiddenRows.contains(row)
                        },
                        set: { _ in store.toggleHiddenRow(row, in: room.id) }
                    ))
                }
            }
            if HayReelRoomsPresentation.canDelete(state: store.state, roomID: room.id) {
                Section {
                    Button("Delete room", role: .destructive) {
                        store.delete(id: room.id)
                        editing = nil
                    }
                }
            }
        }
        .navigationTitle(binding.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func subtitle(for room: HayReelRoom) -> String {
        var parts: [String] = []
        if room.kidsSafe { parts.append("Kids-safe") }
        if !room.hiddenRows.isEmpty { parts.append("\(room.hiddenRows.count) hidden") }
        if parts.isEmpty { return "Shows all Customize Home shelves" }
        return parts.joined(separator: " · ")
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.caption.bold())
            .tracking(1.2)
            .foregroundStyle(HayReelColor.secondaryText)
    }
}
