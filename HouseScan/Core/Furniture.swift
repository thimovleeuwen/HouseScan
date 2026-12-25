import Foundation

struct Furniture: Codable, Identifiable, Hashable {
    /// The raw values are stored in saved houses, so never rename one.
    enum Kind: String, Codable, CaseIterable {
        case sofa, cornerSofa, armchair, chair, officeChair, highChair, stool, bench
        case table, diningTable, coffeeTable, sideTable, desk
        case bed, crib, nightstand
        case storage, wardrobe, dresser, bookshelf, tvUnit, wallCabinet, kitchenCounter
        case refrigerator, stove, oven, microwave, dishwasher, washerDryer, sink
        case toilet, bathtub, shower
        case television, monitor, fireplace, stairs, piano, aquarium, plant, lamp, rug, other
    }

    var id = UUID()
    var kind: Kind
    /// Middle of the footprint. The front of the item is its local +y side.
    var center: Point
    var angle: Double
    var width: Double
    var depth: Double
    var bottom: Double
    var height: Double
    // Optional, because houses saved by the first version don't have these.
    var isRound: Bool?
    /// The app is guessing; the plan shows a question mark.
    var isUnsure: Bool?
    /// Set by hand, so a later version of the recognition leaves it alone.
    var isEdited: Bool?

    var top: Double { bottom + height }

    var corners: [Point] {
        let w = width / 2, d = depth / 2
        return [Point(x: -w, y: -d), Point(x: w, y: -d), Point(x: w, y: d), Point(x: -w, y: d)]
            .map { $0.rotated(by: angle) + center }
    }

    /// Part of this footprint, from 0 to 1, that lies on the other one.
    func overlap(with other: Furniture) -> Double {
        let n = 8, area = other.corners
        var inside = 0
        for i in 0..<n {
            for j in 0..<n {
                let p = Point(x: ((Double(i) + 0.5) / Double(n) - 0.5) * width, y: ((Double(j) + 0.5) / Double(n) - 0.5) * depth)
                if Polygon.contains(area, p.rotated(by: angle) + center) { inside += 1 }
            }
        }
        return Double(inside) / Double(n * n)
    }

    /// Free space between two footprints; 0 when they touch or overlap.
    func gap(to other: Furniture) -> Double {
        if overlap(with: other) > 0 || other.overlap(with: self) > 0 { return 0 }
        func nearest(_ points: [Point], _ outline: [Point]) -> Double {
            points.flatMap { p in
                outline.indices.map { i -> Double in
                    let a = outline[i], b = outline[(i + 1) % outline.count], along = b - a
                    let t = min(1, max(0, (p - a).dot(along) / max(along.dot(along), 1e-9)))
                    return p.distance(to: a + along * t)
                }
            }.min() ?? .infinity
        }
        return min(nearest(corners, other.corners), nearest(other.corners, corners))
    }
}

extension Furniture.Kind {
    var name: String {
        switch self {
        case .sofa: "Sofa"
        case .cornerSofa: "Corner sofa"
        case .armchair: "Armchair"
        case .chair: "Chair"
        case .officeChair: "Office chair"
        case .highChair: "High chair"
        case .stool: "Stool"
        case .bench: "Bench"
        case .table: "Table"
        case .diningTable: "Dining table"
        case .coffeeTable: "Coffee table"
        case .sideTable: "Side table"
        case .desk: "Desk"
        case .bed: "Bed"
        case .crib: "Crib"
        case .nightstand: "Nightstand"
        case .storage: "Cabinet"
        case .wardrobe: "Wardrobe"
        case .dresser: "Dresser"
        case .bookshelf: "Bookshelf"
        case .tvUnit: "TV unit"
        case .wallCabinet: "Wall cabinet"
        case .kitchenCounter: "Kitchen counter"
        case .refrigerator: "Fridge"
        case .stove: "Stove"
        case .oven: "Oven"
        case .microwave: "Microwave"
        case .dishwasher: "Dishwasher"
        case .washerDryer: "Washer or dryer"
        case .sink: "Sink"
        case .toilet: "Toilet"
        case .bathtub: "Bathtub"
        case .shower: "Shower"
        case .television: "TV"
        case .monitor: "Monitor"
        case .fireplace: "Fireplace"
        case .stairs: "Stairs"
        case .piano: "Piano"
        case .aquarium: "Aquarium"
        case .plant: "Plant"
        case .lamp: "Lamp"
        case .rug: "Rug"
        case .other: "Other"
        }
    }

    var icon: String {
        switch self {
        case .sofa, .cornerSofa: "sofa"
        case .armchair: "chair.lounge"
        case .chair, .officeChair, .highChair, .stool, .bench: "chair"
        case .table, .diningTable, .coffeeTable, .sideTable, .desk: "table.furniture"
        case .bed, .crib: "bed.double"
        case .nightstand, .storage, .wardrobe, .dresser, .tvUnit, .wallCabinet, .kitchenCounter: "cabinet"
        case .bookshelf: "books.vertical"
        case .refrigerator: "refrigerator"
        case .stove: "stove"
        case .oven: "oven"
        case .microwave: "microwave"
        case .dishwasher: "dishwasher"
        case .washerDryer: "washer"
        case .sink: "sink"
        case .toilet: "toilet"
        case .bathtub: "bathtub"
        case .shower: "shower"
        case .television: "tv"
        case .monitor: "display"
        case .fireplace: "fireplace"
        case .stairs: "stairs"
        case .piano: "pianokeys"
        case .aquarium: "fish"
        case .plant: "leaf"
        case .lamp: "lamp.floor"
        case .rug: "rectangle.dashed"
        case .other: "shippingbox"
        }
    }

    /// Usual width, depth, height and distance from the floor, for items added by hand.
    var typicalSize: (width: Double, depth: Double, height: Double, bottom: Double) {
        switch self {
        case .sofa: (2.0, 0.9, 0.85, 0)
        case .cornerSofa: (2.5, 1.6, 0.85, 0)
        case .armchair: (0.8, 0.8, 0.9, 0)
        case .chair: (0.45, 0.5, 0.9, 0)
        case .officeChair: (0.6, 0.6, 1.0, 0)
        case .highChair: (0.5, 0.55, 0.95, 0)
        case .stool: (0.4, 0.4, 0.5, 0)
        case .bench: (1.2, 0.4, 0.45, 0)
        case .table: (1.2, 0.8, 0.75, 0)
        case .diningTable: (1.8, 0.9, 0.75, 0)
        case .coffeeTable: (1.0, 0.6, 0.4, 0)
        case .sideTable: (0.5, 0.5, 0.5, 0)
        case .desk: (1.4, 0.7, 0.75, 0)
        case .bed: (1.6, 2.1, 0.55, 0)
        case .crib: (0.7, 1.3, 0.9, 0)
        case .nightstand: (0.45, 0.4, 0.5, 0)
        case .storage: (1.0, 0.45, 0.9, 0)
        case .wardrobe: (1.5, 0.6, 2.1, 0)
        case .dresser: (1.0, 0.5, 0.9, 0)
        case .bookshelf: (0.8, 0.3, 1.9, 0)
        case .tvUnit: (1.6, 0.4, 0.5, 0)
        case .wallCabinet: (0.8, 0.35, 0.7, 1.45)
        case .kitchenCounter: (1.8, 0.6, 0.92, 0)
        case .refrigerator: (0.6, 0.65, 1.8, 0)
        case .stove: (0.6, 0.6, 0.9, 0)
        case .oven: (0.6, 0.6, 0.6, 0)
        case .microwave: (0.5, 0.4, 0.3, 0.95)
        case .dishwasher, .washerDryer: (0.6, 0.6, 0.85, 0)
        case .sink: (0.6, 0.45, 0.85, 0)
        case .toilet: (0.4, 0.6, 0.8, 0)
        case .bathtub: (0.75, 1.7, 0.6, 0)
        case .shower: (0.9, 0.9, 2.0, 0)
        case .television: (1.2, 0.1, 0.7, 0.8)
        case .monitor: (0.6, 0.15, 0.45, 0.75)
        case .fireplace: (1.2, 0.4, 1.1, 0)
        case .stairs: (0.9, 2.6, 2.5, 0)
        case .piano: (1.5, 0.6, 1.2, 0)
        case .aquarium: (1.0, 0.4, 1.2, 0)
        case .plant: (0.4, 0.4, 1.0, 0)
        case .lamp: (0.4, 0.4, 1.6, 0)
        case .rug: (2.0, 1.4, 0.01, 0)
        case .other: (0.6, 0.6, 0.6, 0)
        }
    }
}
