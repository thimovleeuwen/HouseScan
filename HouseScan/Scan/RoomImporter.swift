import RoomPlan
import simd

/// Turns a RoomPlan result into the app's own room model.
enum RoomImporter {
    static func room(from scan: CapturedRoom, name: String, level: Int, photos: [UUID: PhotoGuess] = [:]) -> Room {
        let floorY = floorHeight(of: scan)
        let surfaces = scan.walls.flatMap { wall($0, floorY: floorY) }
            + scan.doors.map { surface($0, .door, floorY) }
            + scan.windows.map { surface($0, .window, floorY) }
            + scan.openings.map { surface($0, .opening, floorY) }

        var outline = scan.floors.map(corners).max { Polygon.area($0) < Polygon.area($1) } ?? []
        if Polygon.area(outline) < 0.5 {
            outline = Polygon.outline(from: surfaces.filter { $0.kind == .wall }.map { ($0.start, $0.end) })
        }
        return Room(name: name, level: level, floor: outline, surfaces: surfaces,
                    furniture: FurnitureRecognizer.recognize(detections(in: scan), photos: photos),
                    recognition: FurnitureRecognizer.version)
    }

    /// Everything RoomPlan knows about the objects, in the app's own terms.
    static func detections(in scan: CapturedRoom) -> [Detection] {
        let floorY = floorHeight(of: scan)
        return scan.objects.map { object in
            let item = Furniture(id: object.identifier, kind: kind(object.category),
                                 center: PlanProjection.point(.zero, in: object.transform),
                                 angle: PlanProjection.angle(of: object.transform),
                                 width: Double(object.dimensions.x), depth: Double(object.dimensions.z),
                                 bottom: max(0, Double(object.transform.columns.3.y - object.dimensions.y / 2) - floorY),
                                 height: Double(object.dimensions.y),
                                 isRound: object.attribute(of: TableShapeType.self) == .circularElliptic ? true : nil)
            var d = Detection(item: item, isConfident: object.confidence != .low, parent: object.parentIdentifier)
            switch object.attribute(of: ChairType.self) {
            case .swivel: d.seat = .swivel
            case .stool: d.seat = .stool
            case .dining: d.seat = .dining
            default: break
            }
            d.hasBack = object.attribute(of: ChairBackType.self).map { $0 == .existing }
            switch object.attribute(of: SofaType.self) {
            case .singleSeat: d.isSingleSeat = true
            case .lShaped, .lShapedExtension: d.isLShaped = true
            default: break
            }
            switch object.attribute(of: TableType.self) {
            case .coffee: d.use = .coffee
            case .dining: d.use = .dining
            default: break
            }
            d.isShelf = object.attribute(of: StorageType.self) == .shelf
            d.zone = zone(at: item.center, in: scan)
            return d
        }
    }

    /// Upgrades the furniture of rooms that were scanned with an older version of the app.
    @MainActor static func upgradeFurniture(of houseID: UUID, in store: HouseStore) async {
        for room in store.house(houseID)?.rooms ?? [] where (room.recognition ?? 1) < FurnitureRecognizer.version {
            guard let raw = store.rawScan(room: room.id, house: houseID) else { continue }
            let labels = store.labels(room: room.id, house: houseID)
            let result = await Task.detached { () -> (input: [Detection], photos: [UUID: PhotoGuess])? in
                guard let scan = try? JSONDecoder().decode(CapturedRoom.self, from: raw) else { return nil }
                let input = detections(in: scan)
                return (input, PhotoClassifier.guesses(for: input.map(\.item), from: labels))
            }.value
            guard let result else { continue }
            store.update(houseID) { house in
                guard let i = house.rooms.firstIndex(where: { $0.id == room.id }) else { return }
                // The first version kept no link between its items and the scan, and had no editing.
                house.rooms[i].furniture = house.rooms[i].recognition == nil
                    ? FurnitureRecognizer.recognize(result.input, photos: result.photos)
                    : FurnitureRecognizer.refine(house.rooms[i].furniture, with: result.input, photos: result.photos)
                house.rooms[i].recognition = FurnitureRecognizer.version
            }
        }
    }

    /// The part of the scan an object stands in; one scan can cover several rooms.
    private static func zone(at point: Point, in scan: CapturedRoom) -> Detection.Zone? {
        let nearest = scan.sections.min {
            Point(x: Double($0.center.x), y: Double($0.center.z)).distance(to: point)
                < Point(x: Double($1.center.x), y: Double($1.center.z)).distance(to: point)
        }
        switch nearest?.label {
        case .livingRoom: return .living
        case .bedroom: return .bedroom
        case .bathroom: return .bathroom
        case .kitchen: return .kitchen
        case .diningRoom: return .dining
        default: return nil
        }
    }

    static func suggestedName(for scan: CapturedRoom) -> String? {
        for section in scan.sections {
            switch section.label {
            case .livingRoom: return "Living room"
            case .bedroom: return "Bedroom"
            case .bathroom: return "Bathroom"
            case .kitchen: return "Kitchen"
            case .diningRoom: return "Dining room"
            case .unidentified: continue
            @unknown default: continue
            }
        }
        return nil
    }

    static func floorHeight(of scan: CapturedRoom) -> Double {
        let bottoms = scan.walls.map { Double($0.transform.columns.3.y - $0.dimensions.y / 2) }.sorted()
        if !bottoms.isEmpty { return bottoms[bottoms.count / 2] }
        return scan.floors.first.map { Double($0.transform.columns.3.y) } ?? 0
    }

    private static func corners(of floor: CapturedRoom.Surface) -> [Point] {
        var local = floor.polygonCorners
        if local.count < 3 {
            let w = floor.dimensions.x / 2, h = floor.dimensions.y / 2
            local = [[-w, -h, 0], [w, -h, 0], [w, h, 0], [-w, h, 0]]
        }
        return local.map { PlanProjection.point($0, in: floor.transform) }
    }

    private static func surface(_ s: CapturedRoom.Surface, _ kind: Surface.Kind, _ floorY: Double) -> Surface {
        let (a, b) = PlanProjection.segment(width: s.dimensions.x, transform: s.transform)
        return Surface(kind: kind, start: a, end: b,
                       bottom: Double(s.transform.columns.3.y - s.dimensions.y / 2) - floorY,
                       height: Double(s.dimensions.y))
    }

    /// Curved walls become a chain of short straight ones.
    private static func wall(_ s: CapturedRoom.Surface, floorY: Double) -> [Surface] {
        let straight = surface(s, .wall, floorY)
        guard let curve = s.curve else { return [straight] }
        let from = curve.startAngle.converted(to: .radians).value
        let to = curve.endAngle.converted(to: .radians).value
        let steps = 12
        let points = (0...steps).map { i -> Point in
            let a = from + (to - from) * Double(i) / Double(steps)
            let local = simd_float3(curve.center.x + curve.radius * Float(cos(a)), 0,
                                    curve.center.y + curve.radius * Float(sin(a)))
            return PlanProjection.point(local, in: s.transform)
        }
        // Use the arc only if it really spans this wall; a straight wall is a safe answer otherwise.
        let first = points[0], last = points[steps]
        let mismatch = min(first.distance(to: straight.start) + last.distance(to: straight.end),
                           first.distance(to: straight.end) + last.distance(to: straight.start))
        guard mismatch < 0.6 else { return [straight] }
        return zip(points, points.dropFirst()).map {
            Surface(kind: .wall, start: $0, end: $1, bottom: straight.bottom, height: straight.height)
        }
    }

    private static func kind(_ category: CapturedRoom.Object.Category) -> Furniture.Kind {
        switch category {
        case .storage: .storage
        case .refrigerator: .refrigerator
        case .stove: .stove
        case .bed: .bed
        case .sink: .sink
        case .washerDryer: .washerDryer
        case .toilet: .toilet
        case .bathtub: .bathtub
        case .oven: .oven
        case .dishwasher: .dishwasher
        case .table: .table
        case .sofa: .sofa
        case .chair: .chair
        case .fireplace: .fireplace
        case .television: .television
        case .stairs: .stairs
        @unknown default: .other
        }
    }
}
