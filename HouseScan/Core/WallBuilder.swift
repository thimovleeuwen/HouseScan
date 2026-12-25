import Foundation

/// A solid wall: the scanned inner face plus thickness on the outside of the room.
struct WallStrip {
    struct Hole {
        var from: Double
        var to: Double
        var bottom: Double
        var top: Double
        var kind: Surface.Kind
    }

    /// A rectangle on the wall face, `from`/`to` along the wall and `bottom`/`top` above the floor.
    struct Panel: Equatable {
        var from: Double
        var to: Double
        var bottom: Double
        var top: Double
    }

    var roomID: UUID
    var surfaceID: UUID
    var start: Point
    var end: Point
    var outward: Point
    var thickness: Double
    var bottom: Double
    var top: Double
    /// Extra length past each end so that outside corners close.
    var extendStart = 0.0
    var extendEnd = 0.0
    var holes: [Hole] = []

    var length: Double { start.distance(to: end) }
    var direction: Point { (end - start).normalized }

    func quad(from: Double, to: Double) -> [Point] {
        let a = start + direction * from, b = start + direction * to
        return [a, b, b + outward * thickness, a + outward * thickness]
    }

    /// The wall with its holes cut out. `maxHeight` slices the top off for a dollhouse view.
    func panels(maxHeight: Double = .infinity) -> [Panel] {
        let top = min(top, maxHeight)
        let lo = -extendStart, hi = length + extendEnd
        let cuts = ([lo, hi] + holes.flatMap { [$0.from, $0.to] }).filter { $0 >= lo && $0 <= hi }.sorted()
        var result: [Panel] = []
        for (a, b) in zip(cuts, cuts.dropFirst()) where b - a > 1e-6 {
            let middle = (a + b) / 2
            var y = bottom
            for hole in holes.filter({ $0.from < middle && $0.to > middle }).sorted(by: { $0.bottom < $1.bottom }) {
                if hole.bottom - y > 0.01, y < top {
                    result.append(Panel(from: a, to: b, bottom: y, top: min(hole.bottom, top)))
                }
                y = max(y, hole.top)
            }
            if top - y > 0.01 { result.append(Panel(from: a, to: b, bottom: y, top: top)) }
        }
        return result
    }
}

enum WallBuilder {
    static let defaultThickness = 0.1
    /// Two faces closer than this are the two sides of one wall.
    static let maxSharedWall = 0.5

    /// Builds the walls for rooms that are on the same level and already in plan coordinates.
    static func strips(for rooms: [Room]) -> [WallStrip] {
        var strips = rooms.flatMap { room in room.walls.filter { $0.length > 0.02 }.map { strip($0, in: room) } }
        let faces = strips
        for i in strips.indices {
            strips[i].thickness = thickness(of: faces[i], among: faces)
        }
        let openings = rooms.flatMap { room in room.surfaces.filter { $0.kind != .wall } }
        let floors = Dictionary(rooms.map { ($0.id, $0.floor) }, uniquingKeysWith: { a, _ in a })
        for i in strips.indices {
            let s = strips[i]
            strips[i].holes = openings.compactMap { hole(for: $0, in: s) }
            let floor = floors[s.roomID] ?? []
            // Extending an inside corner would push the wall into the room itself.
            let probe = s.outward * 0.02
            if !Polygon.contains(floor, s.start - s.direction * 0.05 + probe) { strips[i].extendStart = s.thickness }
            if !Polygon.contains(floor, s.end + s.direction * 0.05 + probe) { strips[i].extendEnd = s.thickness }
        }
        return strips
    }

    static func strip(_ wall: Surface, in room: Room) -> WallStrip {
        var normal = wall.direction.perpendicular
        let a = Polygon.contains(room.floor, wall.middle + normal * 0.08)
        let b = Polygon.contains(room.floor, wall.middle - normal * 0.08)
        let pointsInside = a != b ? a : normal.dot(room.center - wall.middle) > 0
        if pointsInside { normal = normal * -1 }
        return WallStrip(roomID: room.id, surfaceID: wall.id, start: wall.start, end: wall.end, outward: normal,
                         thickness: defaultThickness, bottom: max(0, wall.bottom < 0.15 ? 0 : wall.bottom), top: wall.top)
    }

    /// Fills exactly half the gap to a parallel wall of a neighbouring room.
    private static func thickness(of strip: WallStrip, among all: [WallStrip]) -> Double {
        var best = Double.infinity
        for other in all where other.roomID != strip.roomID {
            guard strip.outward.dot(other.outward) < -0.98 else { continue }
            let gap = strip.outward.dot((other.start + other.end) * 0.5 - strip.start)
            guard gap > 0.01, gap < maxSharedWall else { continue }
            let t = [other.start, other.end].map { strip.direction.dot($0 - strip.start) }.sorted()
            guard min(t[1], strip.length) - max(t[0], 0) > 0.2 else { continue }
            best = min(best, gap)
        }
        return best.isFinite ? max(best / 2, 0.02) : defaultThickness
    }

    /// A door is often seen from one room only, so it cuts through the neighbour's face as well.
    private static func hole(for s: Surface, in strip: WallStrip) -> WallStrip.Hole? {
        guard abs(s.direction.cross(strip.direction)) < 0.2,
              abs(strip.outward.dot(s.middle - strip.start)) < maxSharedWall else { return nil }
        let t = [s.start, s.end].map { strip.direction.dot($0 - strip.start) }.sorted()
        let from = max(t[0], 0), to = min(t[1], strip.length)
        guard to - from > 0.05 else { return nil }
        let bottom = s.kind != .window && s.bottom < 0.15 ? 0 : s.bottom
        return .init(from: from, to: to, bottom: bottom, top: s.top, kind: s.kind)
    }

    /// Doors and windows with the copies seen from the other side of the same wall removed.
    static func uniqueOpenings(in rooms: [Room]) -> [Surface] {
        var result: [Surface] = []
        for s in rooms.flatMap(\.surfaces) where s.kind != .wall {
            let copy = result.firstIndex {
                $0.kind == s.kind && $0.middle.distance(to: s.middle) < maxSharedWall
                    && abs($0.direction.cross(s.direction)) < 0.2
            }
            guard let copy else {
                result.append(s)
                continue
            }
            // Of a door seen from two rooms, the one that was set by hand counts.
            if result[copy].swing == nil, s.swing != nil { result[copy] = s }
        }
        return result
    }
}
