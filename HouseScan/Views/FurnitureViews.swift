import SwiftUI

/// Corrects one item: what it is, its size and which way it faces.
struct FurnitureEditor: View {
    let houseID: UUID
    @State private var item: Furniture
    @State private var confirmDelete = false
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dismiss) private var dismiss

    init(houseID: UUID, item: Furniture) {
        self.houseID = houseID
        _item = State(initialValue: item)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let data = store.photo(furniture: item.id, house: houseID), let photo = UIImage(data: data) {
                    Section {
                        Image(uiImage: photo).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 260)
                            .accessibilityLabel("Photo taken during the scan")
                    }
                    .listRowInsets(EdgeInsets())
                }
                Section {
                    NavigationLink {
                        FurnitureKindList(selection: item.kind) { item.kind = $0 }
                    } label: {
                        LabeledContent("Type") { Label(item.kind.name, systemImage: item.kind.icon) }
                    }
                } footer: {
                    if item.isUnsure == true { Text("The app isn't sure about this one. Check the type, then tap Save.") }
                }
                Section("Size") {
                    size("Width", $item.width)
                    size("Depth", $item.depth)
                    size("Height", $item.height)
                    Button("Turn 90 degrees", systemImage: "rotate.right") { item.angle += .pi / 2 }
                }
                Section {
                    Button("Delete", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle(item.kind.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        item.isUnsure = nil
                        item.isEdited = true
                        store.update(houseID) { $0.updateFurniture(item.id) { old, _ in old = item } }
                        dismiss()
                    }
                }
            }
            .confirmationDialog("Delete this item?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete \(item.kind.name)", role: .destructive) {
                    store.deleteFurniture(item.id, from: houseID)
                    dismiss()
                }
            }
        }
    }

    private func size(_ title: String, _ value: Binding<Double>) -> some View {
        Stepper(value: value, in: 0.05...8, step: 0.05) {
            LabeledContent(title, value: Format.length(value.wrappedValue))
        }
    }
}

struct FurnitureKindList: View {
    var selection: Furniture.Kind?
    let choose: (Furniture.Kind) -> Void
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(Furniture.Kind.allCases.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }, id: \.self) { kind in
            Button {
                choose(kind)
                dismiss()
            } label: {
                HStack {
                    Label(kind.name, systemImage: kind.icon)
                    Spacer()
                    if kind == selection { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(kind == selection ? .isSelected : [])
        }
        .searchable(text: $search)
        .navigationTitle("Type")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The furniture of one room, inside the room's form.
struct FurnitureSection: View {
    let houseID: UUID
    let roomID: UUID
    @State private var editing: Furniture?
    @State private var isAdding = false
    @EnvironmentObject private var store: HouseStore

    var body: some View {
        Section {
            ForEach(items) { item in
                Button { editing = item } label: {
                    HStack {
                        Label(item.kind.name, systemImage: item.kind.icon)
                        Spacer()
                        if item.isUnsure == true { Text("Check").foregroundStyle(.orange) }
                        Text("\(Format.length(item.width)) × \(Format.length(item.depth))").foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button("Add furniture", systemImage: "plus") { isAdding = true }
        } header: {
            Text("Furniture")
        } footer: {
            Text("New items start in the middle of the room. Move them with Arrange on the 2D plan.")
        }
        .sheet(item: $editing) { FurnitureEditor(houseID: houseID, item: $0) }
        .sheet(isPresented: $isAdding) {
            NavigationStack {
                FurnitureKindList { add($0) }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { isAdding = false } } }
            }
        }
    }

    private var room: Room? { store.house(houseID)?.rooms.first { $0.id == roomID } }
    private var items: [Furniture] { (room?.furniture ?? []).sorted { $0.kind.name < $1.kind.name } }

    private func add(_ kind: Furniture.Kind) {
        store.update(houseID) { house in
            guard let i = house.rooms.firstIndex(where: { $0.id == roomID }) else { return }
            let size = kind.typicalSize
            house.rooms[i].furniture.append(Furniture(
                kind: kind, center: house.rooms[i].center, angle: -house.planAngle - house.rooms[i].placement.angle,
                width: size.width, depth: size.depth, bottom: size.bottom, height: size.height))
        }
    }
}
