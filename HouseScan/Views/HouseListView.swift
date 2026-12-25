import SwiftUI

struct HouseListView: View {
    @EnvironmentObject private var store: HouseStore
    @State private var path: [UUID] = []
    @State private var isNaming = false
    @State private var newName = ""
    @State private var toDelete: House?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(store.houses) { house in
                    NavigationLink(value: house.id) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(house.name).font(.headline)
                            Text(summary(house)).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button("Delete") { toDelete = house }.tint(.red)
                    }
                }
            }
            .overlay {
                if store.houses.isEmpty {
                    ContentUnavailableView {
                        Label("No houses yet", systemImage: "house")
                    } description: {
                        Text("Add your house, then scan it room by room.")
                    } actions: {
                        Button("Add house", action: startNaming).buttonStyle(.borderedProminent)
                        Button("Try a sample house") { add(.sample()) }
                    }
                }
            }
            .navigationTitle("Houses")
            .navigationDestination(for: UUID.self) { HouseView(houseID: $0) }
            .toolbar {
                Button("Add house", systemImage: "plus", action: startNaming)
            }
            .alert("New house", isPresented: $isNaming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Add") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    add(House(name: name.isEmpty ? "My house" : name))
                }
            }
            .confirmationDialog("Delete this house?", isPresented: .init(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                                titleVisibility: .visible, presenting: toDelete) { house in
                Button("Delete \(house.name)", role: .destructive) { store.delete(house) }
            } message: { house in
                Text("This removes \(house.rooms.count) scanned rooms from this iPhone. You can't undo this.")
            }
        }
        .alert("Something went wrong", isPresented: .init(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    private func startNaming() {
        newName = ""
        isNaming = true
    }

    private func add(_ house: House) {
        store.save(house)
        path = [house.id]
    }

    private func summary(_ house: House) -> String {
        house.rooms.isEmpty ? "Nothing scanned yet" : "\(house.rooms.count) rooms, \(Format.area(house.area))"
    }
}
