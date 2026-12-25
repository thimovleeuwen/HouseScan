import SwiftUI

struct FloorPlanView: View {
    let house: House
    let level: Int

    @EnvironmentObject private var store: HouseStore
    @AppStorage("showFurniture") private var showFurniture = true
    @AppStorage("showDimensions") private var showDimensions = false
    @State private var isArranging = false
    @State private var selected: UUID?
    @State private var editing: Furniture?
    @State private var door: UUID?
    @State private var zoom = 1.0
    @State private var pan = CGSize.zero
    @GestureState private var pinch = 1.0
    @GestureState private var drag = CGSize.zero
    /// Fixed while arranging, otherwise the plan would rescale under the finger.
    @State private var frozenBounds: Bounds?

    var body: some View {
        GeometryReader { geometry in
            let drawing = FloorPlanDrawing(rooms: displayedRooms(in: geometry.size))
            let viewport = viewport(in: geometry.size)
            Canvas { context, _ in
                drawing.draw(in: context, viewport: viewport, style: style)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(scale: viewport.scale))
            .simultaneousGesture(MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { zoom = min(12, max(0.5, zoom * $0.magnification)) })
            .onTapGesture(count: 2) { withAnimation { zoom = 1; pan = .zero } }
            .onTapGesture { location in
                let point = viewport.plan(location)
                let item = furniture(at: point, slack: 10 / viewport.scale)
                guard isArranging else {
                    // The editor works in the room's own coordinates, not in those of the plan.
                    // Furniture only gives way right at the door opening.
                    door = drawing.door(near: point, within: 14 / viewport.scale)
                        ?? (item == nil ? drawing.door(sweeping: point) : nil)
                    guard door == nil else { return }
                    editing = item.flatMap { house.furniture($0.id) }
                    return
                }
                selected = item?.id ?? house.placedRooms(on: level).last { Polygon.contains($0.floor, point) }?.id
            }
            .accessibilityElement()
            .accessibilityLabel("Floor plan of \(House.levelName(level))")
            .accessibilityValue(house.rooms.filter { $0.level == level }.map { "\($0.name), \(Format.area($0.area))" }.joined(separator: "; "))
        }
        .clipped()
        .safeAreaInset(edge: .bottom) { controls }
        .sheet(item: $editing) { FurnitureEditor(houseID: house.id, item: $0) }
    }

    /// The smallest item under the finger, so a chair can be picked next to a table.
    private func furniture(at point: Point, slack: Double) -> Furniture? {
        guard showFurniture else { return nil }
        return house.placedRooms(on: level).flatMap(\.furniture).filter { item in
            var area = item
            area.width += slack
            area.depth += slack
            return Polygon.contains(area.corners, point)
        }.min { $0.width * $0.depth < $1.width * $1.depth }
    }

    private var style: PlanStyle {
        PlanStyle(paper: Color(uiColor: .systemBackground), showFurniture: showFurniture, showDimensions: showDimensions, selectedRoom: isArranging ? selected : nil,
                  selectedFurniture: isArranging ? selected : nil, selectedDoor: door, showHints: true)
    }

    @ViewBuilder private var controls: some View {
        VStack(spacing: 12) {
            if isArranging {
                if let name = selectedName {
                    HStack {
                        Text(name).font(.headline)
                        Spacer()
                        turnButton("rotate.left", "Turn left 90 degrees", -90)
                        turnButton("minus", "Turn left 1 degree", -1)
                        turnButton("plus", "Turn right 1 degree", 1)
                        turnButton("rotate.right", "Turn right 90 degrees", 90)
                    }
                } else {
                    Text("Tap a room or an item, then drag it into place.").font(.subheadline).foregroundStyle(.secondary)
                }
            } else if house.rooms.contains(where: { $0.level == level && $0.needsPlacement }) {
                Text("Orange rooms could not be lined up. Tap Arrange to move them into place.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if showFurniture, house.rooms.contains(where: { $0.level == level && $0.furniture.contains { $0.isUnsure == true } }) {
                Text("Tap an orange item to check it.").font(.subheadline).foregroundStyle(.secondary)
            }
            if let door {
                HStack {
                    Button("Hinge side", systemImage: "arrow.left.and.right") {
                        store.update(house.id) { $0.changeSwing(of: door) { $0.hingeAtEnd.toggle() } }
                    }
                    Button("Direction", systemImage: "arrow.up.and.down") {
                        store.update(house.id) { $0.changeSwing(of: door) { $0.opensOut.toggle() } }
                    }
                    .accessibilityLabel("Opening direction")
                    Spacer()
                    Button("Done") { self.door = nil }
                }
                .buttonStyle(.bordered)
            } else {
                viewButtons
            }
        }
        .padding()
        .background(.bar)
    }

    private var viewButtons: some View {
        HStack {
            Toggle("Furniture", systemImage: "sofa", isOn: $showFurniture)
            Toggle("Sizes", systemImage: "ruler", isOn: $showDimensions)
            Spacer()
            Button(isArranging ? "Done" : "Arrange") {
                isArranging.toggle()
                selected = nil
                frozenBounds = isArranging ? planBounds : nil
            }
        }
        .toggleStyle(.button)
        .buttonStyle(.bordered)
    }

    private func turnButton(_ image: String, _ label: String, _ degrees: Double) -> some View {
        Button {
            guard let selected else { return }
            let angle = degrees * .pi / 180
            store.update(house.id) {
                $0.rotateRoom(selected, by: angle)
                $0.updateFurniture(selected) { item, _ in item.angle += angle }
            }
        } label: {
            Image(systemName: image).frame(minWidth: 28, minHeight: 28)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(label)
    }

    private var selectedName: String? {
        guard let selected else { return nil }
        return house.rooms.first { $0.id == selected }?.name ?? house.furniture(selected)?.kind.name
    }

    // MARK: Moving around

    private var planBounds: Bounds? { FloorPlanDrawing(rooms: house.placedRooms(on: level)).bounds }

    private func viewport(in size: CGSize) -> PlanViewport {
        guard let bounds = frozenBounds ?? planBounds else { return PlanViewport(scale: 50, origin: .zero) }
        let fit = PlanViewport.fitting(bounds, in: size, margin: 28)
        var result = PlanViewport.centered(on: bounds.center, scale: fit.scale * zoom * pinch, in: size)
        let moving = isDraggingSelection ? .zero : drag
        // `pan` is stored at zoom 1 so that pinching keeps the middle of the screen in place.
        result.origin.x += pan.width * zoom * pinch + moving.width
        result.origin.y += pan.height * zoom * pinch + moving.height
        return result
    }

    /// `selected` is a room or an item; the change skips whatever doesn't have that id.
    private var isDraggingSelection: Bool { isArranging && selected != nil }

    private func displayedRooms(in size: CGSize) -> [Room] {
        guard isDraggingSelection, let selected, drag != .zero else { return house.placedRooms(on: level) }
        var preview = house
        let scale = viewport(in: size).scale
        let offset = Point(x: drag.width / scale, y: drag.height / scale)
        preview.moveRoom(selected, byPlanOffset: offset)
        preview.moveFurniture(selected, byPlanOffset: offset)
        return preview.placedRooms(on: level)
    }

    private func dragGesture(scale: Double) -> some Gesture {
        DragGesture()
            .updating($drag) { value, state, _ in state = value.translation }
            .onEnded { value in
                if isDraggingSelection, let selected {
                    store.update(house.id) {
                        let offset = Point(x: value.translation.width / scale, y: value.translation.height / scale)
                        $0.moveRoom(selected, byPlanOffset: offset)
                        $0.moveFurniture(selected, byPlanOffset: offset)
                        if let i = $0.rooms.firstIndex(where: { $0.id == selected }) { $0.rooms[i].needsPlacement = false }
                    }
                } else {
                    pan.width += value.translation.width / zoom
                    pan.height += value.translation.height / zoom
                }
            }
    }
}
