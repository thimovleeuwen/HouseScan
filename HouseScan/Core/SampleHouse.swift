import Foundation

/// A small made-up house, for trying the maps without scanning.
extension House {
    static func sample() -> House {
        typealias P = Point
        func room(_ name: String, _ level: Int, _ corners: [Point], _ openings: [Surface] = [],
                  _ furniture: [Furniture] = []) -> Room {
            let walls = corners.indices.map {
                Surface(kind: .wall, start: corners[$0], end: corners[($0 + 1) % corners.count], bottom: 0, height: 2.6)
            }
            return Room(name: name, level: level, floor: corners, surfaces: walls + openings, furniture: furniture)
        }
        func box(_ a: Point, _ b: Point) -> [Point] { [a, P(x: b.x, y: a.y), b, P(x: a.x, y: b.y)] }
        func door(_ a: Point, _ b: Point) -> Surface { Surface(kind: .door, start: a, end: b, bottom: 0, height: 2.1) }
        func window(_ a: Point, _ b: Point) -> Surface { Surface(kind: .window, start: a, end: b, bottom: 0.9, height: 1.3) }
        func item(_ k: Furniture.Kind, _ x: Double, _ y: Double, _ w: Double, _ d: Double, _ h: Double,
                  turn: Double = 0, bottom: Double = 0) -> Furniture {
            Furniture(kind: k, center: P(x: x, y: y), angle: turn, width: w, depth: d, bottom: bottom, height: h)
        }

        let living = room("Living room", 0,
            [P(x: 0, y: 0), P(x: 5.2, y: 0), P(x: 5.2, y: 3.4), P(x: 3.6, y: 3.4), P(x: 3.6, y: 5.4), P(x: 0, y: 5.4)],
            [window(P(x: 1, y: 0), P(x: 3.6, y: 0)), window(P(x: 0, y: 3.4), P(x: 0, y: 4.8)),
             door(P(x: 5.2, y: 2.3), P(x: 5.2, y: 3.2))],
            [item(.sofa, 0.55, 2.2, 2.2, 0.95, 0.8, turn: -.pi / 2), item(.coffeeTable, 1.9, 2.2, 1.0, 0.6, 0.4),
             item(.television, 4.9, 1.2, 1.3, 0.1, 0.75, turn: .pi / 2, bottom: 0.6),
             item(.diningTable, 1.8, 4.5, 1.6, 0.9, 0.75), item(.chair, 1.4, 3.8, 0.45, 0.45, 0.85),
             item(.chair, 2.2, 3.8, 0.45, 0.45, 0.85)])
        let kitchen = room("Kitchen", 0, box(P(x: 3.75, y: 3.55), P(x: 7.6, y: 6.4)),
            [window(P(x: 4.8, y: 6.4), P(x: 6.6, y: 6.4)), door(P(x: 5.6, y: 3.55), P(x: 6.5, y: 3.55))],
            [item(.kitchenCounter, 5.4, 6.1, 2.6, 0.6, 0.9, turn: .pi), item(.refrigerator, 7.25, 6.05, 0.65, 0.65, 1.9, turn: .pi),
             item(.stove, 4.05, 5.3, 0.6, 0.6, 0.9, turn: -.pi / 2)])
        let hall = room("Hall", 0, box(P(x: 5.35, y: 0), P(x: 7.6, y: 3.4)),
            [door(P(x: 5.8, y: 0), P(x: 6.75, y: 0))],
            [item(.stairs, 7.1, 1.7, 0.9, 2.6, 2.4)])
        let bedroom = room("Bedroom", 1, box(P(x: 0, y: 0), P(x: 4.4, y: 4.0)),
            [window(P(x: 1.2, y: 0), P(x: 3.2, y: 0)), door(P(x: 4.4, y: 2.8), P(x: 4.4, y: 3.65))],
            [item(.bed, 1.1, 2.4, 1.8, 2.1, 0.55, turn: -.pi / 2), item(.wardrobe, 3.0, 3.7, 1.8, 0.6, 2.2, turn: .pi)])
        let landing = room("Landing", 1, box(P(x: 4.55, y: 0), P(x: 7.6, y: 4.0)),
            [window(P(x: 7.6, y: 1.2), P(x: 7.6, y: 2.4))])
        let bath = room("Bathroom", 1, box(P(x: 4.55, y: 4.15), P(x: 7.6, y: 6.4)),
            [door(P(x: 4.9, y: 4.15), P(x: 5.7, y: 4.15)), window(P(x: 6, y: 6.4), P(x: 6.9, y: 6.4))],
            [item(.bathtub, 7.2, 5.3, 0.75, 1.7, 0.6), item(.toilet, 4.9, 5.2, 0.4, 0.6, 0.8, turn: -.pi / 2),
             item(.sink, 5.4, 6.15, 0.6, 0.45, 0.85, turn: .pi)])
        return House(name: "Sample house", rooms: [living, kitchen, hall, bedroom, landing, bath])
    }
}
