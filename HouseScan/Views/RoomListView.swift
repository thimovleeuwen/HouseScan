import SwiftUI

struct RoomListView: View {
    let house: House
    @EnvironmentObject private var store: HouseStore
    @State private var toDelete: Room?

    var body: some View {
        List {
            ForEach(house.levels.reversed(), id: \.self) { level in
                let rooms = house.rooms.filter { $0.level == level }
                Section {
                    ForEach(rooms) { room in
                        NavigationLink {
                            RoomEditor(houseID: house.id, room: room)
                        } label: {
                            LabeledContent(room.name, value: Format.area(room.area))
                        }
                        .swipeActions { Button("Delete") { toDelete = room }.tint(.red) }
                    }
                } header: {
                    HStack {
                        Text(House.levelName(level))
                        Spacer()
                        Text(Format.area(rooms.reduce(0) { $0 + $1.area }))
                    }
                }
            }
        }
        .confirmationDialog("Delete this room?", isPresented: .init(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                            titleVisibility: .visible, presenting: toDelete) { room in
            Button("Delete \(room.name)", role: .destructive) { store.deleteRoom(room.id, from: house.id) }
        } message: { _ in
            Text("You would have to scan it again to get it back.")
        }
    }
}

private struct RoomEditor: View {
    let houseID: UUID
    @State var room: Room
    @EnvironmentObject private var store: HouseStore

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $room.name)
                Stepper(House.levelName(room.level), value: $room.level, in: -3...10)
            }
            Section("Measurements") {
                LabeledContent("Floor area", value: Format.area(room.area))
                LabeledContent("Ceiling height", value: Format.length(room.ceilingHeight))
                LabeledContent("Total wall length", value: Format.length(room.walls.reduce(0) { $0 + $1.length }))
                LabeledContent("Wall area without openings", value: Format.area(netWallArea))
                LabeledContent("Doors", value: "\(count(.door))")
                LabeledContent("Windows", value: "\(count(.window))")
            }
            FurnitureSection(houseID: houseID, roomID: room.id)
            Section("Scanned") {
                Text(room.scannedAt.formatted(date: .long, time: .shortened))
            }
        }
        .navigationTitle(room.name)
        .onDisappear {
            let name = room.name.trimmingCharacters(in: .whitespaces)
            store.update(houseID) { house in
                guard let i = house.rooms.firstIndex(where: { $0.id == room.id }) else { return }
                if !name.isEmpty { house.rooms[i].name = name }
                house.rooms[i].level = room.level
            }
        }
    }

    private func count(_ kind: Surface.Kind) -> Int { room.surfaces.filter { $0.kind == kind }.count }
    private var netWallArea: Double {
        room.surfaces.reduce(0) { $0 + ($1.kind == .wall ? 1 : -1) * $1.length * $1.height }
    }
}
