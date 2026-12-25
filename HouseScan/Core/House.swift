import Foundation

/// An upright piece of a room boundary. Heights are metres above the room's own floor.
struct Surface: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case wall, door, window, opening }

    var id = UUID()
    var kind: Kind
    var start: Point
    var end: Point
    var bottom: Double
    var height: Double
    /// Set by hand, because the scan doesn't know how a door opens.
    var swing: DoorSwing?

    var length: Double { start.distance(to: end) }
    var direction: Point { (end - start).normalized }
    var middle: Point { (start + end) * 0.5 }
    var top: Double { bottom + height }
}

/// How a door differs from the standard drawing: hinge at `start`, opening into the room that saw it.
struct DoorSwing: Codable, Hashable {
    var hingeAtEnd = false
    var opensOut = false
}

/// The door leaf on the plan.
struct DoorLeaf {
    var hinge: Point
    /// From the closed position to fully open.
    var arc: [Point]

    init(_ door: Surface, in room: Room) {
        let swing = door.swing ?? DoorSwing()
        hinge = swing.hingeAtEnd ? door.end : door.start
        let along = swing.hingeAtEnd ? door.direction * -1 : door.direction
        var side = door.direction.perpendicular
        if (side.dot(room.center - door.middle) < 0) != swing.opensOut { side = side * -1 }
        let origin = hinge
        arc = (0...16).map { i in
            let a = Double(i) / 16 * .pi / 2
            return origin + along * (door.length * cos(a)) + side * (door.length * sin(a))
        }
    }
}

struct Room: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var level: Int = 0
    var scannedAt = Date()
    var floor: [Point]
    var surfaces: [Surface]
    var furniture: [Furniture] = []
    /// Moves the scanned coordinates to where the room belongs in the house.
    var placement: Placement = .identity
    /// True when the scan could not be lined up with the rest of the house automatically.
    var needsPlacement = false
    /// Which version of the furniture recognition made `furniture`; nil for the first one.
    var recognition: Int?

    var walls: [Surface] { surfaces.filter { $0.kind == .wall } }
    var area: Double { Polygon.area(floor) }
    var center: Point { Polygon.centroid(floor) }
    var ceilingHeight: Double { walls.map(\.top).max() ?? 2.5 }

    func moved(by p: Placement) -> Room {
        var room = self
        room.floor = floor.map(p.apply)
        room.surfaces = surfaces.map {
            var s = $0
            s.start = p.apply(s.start)
            s.end = p.apply(s.end)
            return s
        }
        room.furniture = furniture.map {
            var f = $0
            f.center = p.apply(f.center)
            f.angle += p.angle
            return f
        }
        return room
    }
}

struct House: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var createdAt = Date()
    var rooms: [Room] = []
    /// Rotation that makes the walls run straight across the page.
    var planAngle: Double = 0

    var levels: [Int] { Set(rooms.map(\.level)).sorted() }
    var area: Double { rooms.reduce(0) { $0 + $1.area } }

    /// Rooms in final plan coordinates.
    func placedRooms(on level: Int? = nil) -> [Room] {
        rooms.filter { level == nil || $0.level == level }
            .map { $0.moved(by: $0.placement.then(Placement(angle: planAngle))) }
    }

    /// The main wall direction, between -45° and 45°, weighted by wall length.
    static func dominantAngle(of walls: [Surface]) -> Double {
        var s = 0.0, c = 0.0
        for wall in walls {
            let a = atan2(wall.end.y - wall.start.y, wall.end.x - wall.start.x) * 4
            s += sin(a) * wall.length
            c += cos(a) * wall.length
        }
        return abs(s) + abs(c) < 1e-9 ? 0 : atan2(s, c) / 4
    }

    mutating func straighten() {
        let walls = rooms.filter { !$0.needsPlacement }.flatMap { $0.moved(by: $0.placement).walls }
        if !walls.isEmpty { planAngle = -Self.dominantAngle(of: walls) }
    }

    /// Where to put a scan that shares no coordinates with the house: straight, to the right of its level.
    func parkingPlacement(for room: Room) -> Placement {
        let turn = Placement(angle: -Self.dominantAngle(of: room.walls))
        let taken = Bounds(placedRooms(on: room.level).flatMap(\.floor))
        guard let taken, let own = Bounds(room.floor.map(turn.apply)) else { return turn }
        let shift = Placement(offset: Point(x: taken.max.x + 1 - own.min.x, y: taken.min.y - own.min.y))
        // `placedRooms` adds the plan rotation afterwards, so take it out here.
        return turn.then(shift).then(Placement(angle: -planAngle))
    }

    mutating func moveRoom(_ id: UUID, byPlanOffset delta: Point) {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return }
        rooms[i].placement.offset = rooms[i].placement.offset + delta.rotated(by: -planAngle)
    }

    mutating func rotateRoom(_ id: UUID, by angle: Double) {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return }
        let pivot = rooms[i].placement.apply(rooms[i].center)
        rooms[i].placement = rooms[i].placement.then(.rotation(by: angle, around: pivot))
    }

    /// Moves an item over the plan. Furniture is stored in its room's own scan coordinates.
    mutating func moveFurniture(_ id: UUID, byPlanOffset delta: Point) {
        let turn = -planAngle
        updateFurniture(id) { item, room in
            item.center = item.center + delta.rotated(by: turn - room.placement.angle)
        }
    }

    mutating func updateFurniture(_ id: UUID, _ change: (inout Furniture, Room) -> Void) {
        for r in rooms.indices {
            guard let f = rooms[r].furniture.firstIndex(where: { $0.id == id }) else { continue }
            change(&rooms[r].furniture[f], rooms[r])
        }
    }

    mutating func changeSwing(of door: UUID, _ change: (inout DoorSwing) -> Void) {
        for r in rooms.indices {
            guard let s = rooms[r].surfaces.firstIndex(where: { $0.id == door }) else { continue }
            var swing = rooms[r].surfaces[s].swing ?? DoorSwing()
            change(&swing)
            rooms[r].surfaces[s].swing = swing
        }
    }

    func furniture(_ id: UUID) -> Furniture? { rooms.lazy.flatMap(\.furniture).first { $0.id == id } }

    mutating func removeFurniture(_ id: UUID) {
        for r in rooms.indices { rooms[r].furniture.removeAll { $0.id == id } }
    }

    static func levelName(_ level: Int) -> String {
        switch level {
        case ..<(-1): "Basement \(-level)"
        case -1: "Basement"
        case 0: "Ground floor"
        default: "Floor \(level)"
        }
    }
}
