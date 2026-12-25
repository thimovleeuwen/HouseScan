import Foundation
import simd

/// A point or vector on the floor plan, in metres. `x` is ARKit's x, `y` is ARKit's z,
/// so the plan is the house seen from above with y pointing down the screen.
struct Point: Codable, Hashable {
    var x: Double
    var y: Double

    static let zero = Point(x: 0, y: 0)

    var length: Double { (x * x + y * y).squareRoot() }
    var normalized: Point { length > 1e-9 ? self * (1 / length) : .zero }
    var perpendicular: Point { Point(x: -y, y: x) }

    func dot(_ o: Point) -> Double { x * o.x + y * o.y }
    func cross(_ o: Point) -> Double { x * o.y - y * o.x }
    func distance(to o: Point) -> Double { (self - o).length }
    func rotated(by angle: Double) -> Point {
        Point(x: x * cos(angle) - y * sin(angle), y: x * sin(angle) + y * cos(angle))
    }

    static func + (a: Point, b: Point) -> Point { Point(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: Point, b: Point) -> Point { Point(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: Point, s: Double) -> Point { Point(x: a.x * s, y: a.y * s) }
}

/// A rigid move on the plan: rotate around the origin, then shift.
struct Placement: Codable, Hashable {
    var angle: Double = 0
    var offset: Point = .zero

    static let identity = Placement()

    func apply(_ p: Point) -> Point { p.rotated(by: angle) + offset }

    /// The placement that applies `self` first and `next` afterwards.
    func then(_ next: Placement) -> Placement {
        Placement(angle: angle + next.angle, offset: next.apply(offset))
    }

    static func rotation(by angle: Double, around pivot: Point) -> Placement {
        Placement(angle: angle, offset: pivot - pivot.rotated(by: angle))
    }
}

struct Bounds: Equatable {
    var min: Point
    var max: Point

    var width: Double { max.x - min.x }
    var height: Double { max.y - min.y }
    var center: Point { (min + max) * 0.5 }

    init?(_ points: [Point]) {
        guard let first = points.first else { return nil }
        min = first
        max = first
        for p in points {
            min = Point(x: Swift.min(min.x, p.x), y: Swift.min(min.y, p.y))
            max = Point(x: Swift.max(max.x, p.x), y: Swift.max(max.y, p.y))
        }
    }
}

enum Polygon {
    static func signedArea(_ p: [Point]) -> Double {
        guard p.count > 2 else { return 0 }
        return p.indices.reduce(0) { $0 + p[$1].cross(p[($1 + 1) % p.count]) } / 2
    }

    static func area(_ p: [Point]) -> Double { abs(signedArea(p)) }

    static func centroid(_ p: [Point]) -> Point {
        let area = signedArea(p)
        guard abs(area) > 1e-6 else {
            return p.isEmpty ? .zero : p.reduce(.zero, +) * (1 / Double(p.count))
        }
        var sum = Point.zero
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            sum = sum + (a + b) * a.cross(b)
        }
        return sum * (1 / (6 * area))
    }

    static func contains(_ p: [Point], _ q: Point) -> Bool {
        guard p.count > 2 else { return false }
        var inside = false
        var j = p.count - 1
        for i in p.indices {
            if (p[i].y > q.y) != (p[j].y > q.y),
               q.x < (p[j].x - p[i].x) * (q.y - p[i].y) / (p[j].y - p[i].y) + p[i].x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    /// Ear clipping. Returns indices into `p`, three per triangle.
    static func triangulate(_ p: [Point]) -> [Int] {
        guard p.count > 2 else { return [] }
        var rest = Array(p.indices)
        if signedArea(p) < 0 { rest.reverse() }
        var result: [Int] = []
        while rest.count > 3 {
            let n = rest.count
            guard let ear = (0..<n).first(where: { i in
                let ia = rest[(i + n - 1) % n], ib = rest[i], ic = rest[(i + 1) % n]
                let a = p[ia], b = p[ib], c = p[ic]
                guard (b - a).cross(c - b) > 1e-12 else { return false }
                return !rest.contains { k in
                    guard k != ia, k != ib, k != ic else { return false }
                    let q = p[k]
                    return (b - a).cross(q - a) >= 0 && (c - b).cross(q - b) >= 0 && (a - c).cross(q - c) >= 0
                }
            }) else {
                // Only collinear or self-crossing corners are left: drop a flat one, or stop.
                guard let flat = (0..<n).first(where: { i in
                    let a = p[rest[(i + n - 1) % n]], b = p[rest[i]], c = p[rest[(i + 1) % n]]
                    return abs((b - a).cross(c - b)) <= 1e-12
                }) else { return result }
                rest.remove(at: flat)
                continue
            }
            result += [rest[(ear + n - 1) % n], rest[ear], rest[(ear + 1) % n]]
            rest.remove(at: ear)
        }
        return result + rest
    }

    /// Joins loose wall segments into an outline by walking to the nearest unused end point.
    static func outline(from segments: [(Point, Point)]) -> [Point] {
        guard let first = segments.first else { return [] }
        var remaining = Array(segments.dropFirst())
        var points = [first.0, first.1]
        while !remaining.isEmpty, let end = points.last {
            let nearest = remaining.indices.min {
                Swift.min(remaining[$0].0.distance(to: end), remaining[$0].1.distance(to: end))
                    < Swift.min(remaining[$1].0.distance(to: end), remaining[$1].1.distance(to: end))
            }!
            let next = remaining.remove(at: nearest)
            let (near, far) = next.0.distance(to: end) <= next.1.distance(to: end) ? next : (next.1, next.0)
            if near.distance(to: end) > 0.05 { points.append(near) }
            points.append(far)
        }
        if points.count > 3, points[0].distance(to: points[points.count - 1]) < 0.05 { points.removeLast() }
        return points
    }
}

/// Conversions from the 3D transforms that RoomPlan reports.
enum PlanProjection {
    static func point(_ local: simd_float3, in transform: simd_float4x4) -> Point {
        let world = transform * simd_float4(local, 1)
        return Point(x: Double(world.x), y: Double(world.z))
    }

    /// End points of an upright surface whose width runs along its local x axis.
    static func segment(width: Float, transform: simd_float4x4) -> (Point, Point) {
        (point([-width / 2, 0, 0], in: transform), point([width / 2, 0, 0], in: transform))
    }

    static func angle(of transform: simd_float4x4) -> Double {
        atan2(Double(transform.columns.0.z), Double(transform.columns.0.x))
    }
}
