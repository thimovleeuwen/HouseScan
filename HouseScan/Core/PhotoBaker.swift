import CoreGraphics
import Foundation
import ImageIO
import simd

/// Projects the scan pictures onto the room, and turns LiDAR depth into coloured points.
struct PhotoBaker {
    static let version = 1

    private let room: Room
    private let frames: [KeyFrame]
    private let inverses: [simd_double4x4]
    private let hasDepth: Bool
    private let texel = 0.01
    /// Weights are worked out on a coarse grid and blended in between, which hides the seams between pictures.
    private let cell = 0.2

    /// Slow: call it off the main thread. `progress` runs from 0 to 1.
    static func bake(_ room: Room, from archive: FrameArchive, progress: (Double) -> Void = { _ in }) -> PhotoModel {
        let baker = PhotoBaker(room, archive)
        var model = PhotoModel()
        model.textures = baker.textures { progress($0 * (baker.hasDepth ? 0.6 : 1)) }
        if baker.hasDepth { model.dots = baker.dots { progress(0.6 + $0 * 0.4) } }
        return model
    }

    private init(_ room: Room, _ archive: FrameArchive) {
        self.room = room
        // From here on, heights are above the floor, as in `Room`.
        frames = archive.frames.map {
            var f = $0
            f.camera.columns.3.y -= archive.floorY
            return f
        }
        inverses = frames.map(\.camera.inverse)
        hasDepth = frames.filter { $0.depth != nil }.count * 2 > frames.count
    }

    // MARK: Surfaces

    static func patches(of room: Room, furniture: Bool) -> [PhotoPatch] {
        var result: [PhotoPatch] = []
        let turn = House.dominantAngle(of: room.walls)
        if let b = Bounds(room.floor.map { $0.rotated(by: -turn) }), room.floor.count > 2 {
            let corner = b.min.rotated(by: turn), x = Point(x: 1, y: 0).rotated(by: turn), y = Point(x: 0, y: 1).rotated(by: turn)
            result.append(PhotoPatch(name: "floor", origin: SIMD3(corner.x, 0, corner.y), right: SIMD3(x.x, 0, x.y),
                                     down: SIMD3(y.x, 0, y.y), width: b.width, height: b.height, normal: SIMD3(0, 1, 0)))
        }
        for wall in room.walls where wall.length > 0.05 {
            let strip = WallBuilder.strip(wall, in: room), d = strip.direction
            result.append(PhotoPatch(name: wall.id.uuidString, origin: SIMD3(strip.start.x, strip.top, strip.start.y),
                                     right: SIMD3(d.x, 0, d.y), down: SIMD3(0, -1, 0), width: strip.length, height: strip.top,
                                     normal: SIMD3(-strip.outward.x, 0, -strip.outward.y)))
        }
        guard furniture else { return result }
        for item in room.furniture {
            let c = item.corners, up = item.top
            // Seen from above: the top with its back edge first, then the four sides.
            for (n, (a, b)) in [(c[0], c[1]), (c[1], c[2]), (c[2], c[3]), (c[3], c[0])].enumerated() {
                let along = (b - a).normalized, out = along.perpendicular * -1
                result.append(PhotoPatch(name: "\(item.id.uuidString)-\(n)", origin: SIMD3(a.x, up, a.y), right: SIMD3(along.x, 0, along.y),
                                         down: SIMD3(0, -1, 0), width: a.distance(to: b), height: max(item.height, 0.01),
                                         normal: SIMD3(out.x, 0, out.y), item: item.id))
            }
            let x = (c[1] - c[0]).normalized, y = (c[3] - c[0]).normalized
            result.append(PhotoPatch(name: "\(item.id.uuidString)-4", origin: SIMD3(c[0].x, up, c[0].y), right: SIMD3(x.x, 0, x.y),
                                     down: SIMD3(y.x, 0, y.y), width: item.width, height: item.depth, normal: SIMD3(0, 1, 0), item: item.id))
        }
        return result
    }

    // MARK: Which picture shows a point

    /// Pixel position and distance along the viewing direction.
    private func project(_ p: SIMD3<Double>, _ f: Int) -> (x: Double, y: Double, distance: Double)? {
        let q = inverses[f] * SIMD4(p, 1), frame = frames[f]
        guard -q.z > 0.15 else { return nil }
        let x = frame.principal.x - frame.focal.x * q.x / q.z, y = frame.principal.y + frame.focal.y * q.y / q.z
        guard x >= 0, y >= 0, x < frame.width - 1, y < frame.height - 1 else { return nil }
        return (x, y, -q.z)
    }

    private func eye(_ f: Int) -> SIMD3<Double> { let c = frames[f].camera.columns.3; return SIMD3(c.x, c.y, c.z) }

    /// How well a picture shows a point: near, straight on, sharp and not at the very edge. 0 if it doesn't.
    private func quality(_ p: SIMD3<Double>, _ normal: SIMD3<Double>, _ f: Int) -> Double {
        let sight = eye(f) - p, distance = simd_length(sight), facing = simd_dot(sight, normal) / max(distance, 1e-6)
        guard facing > 0.12, let hit = project(p, f) else { return 0 }
        let frame = frames[f]
        let edge = min(hit.x, hit.y, frame.width - hit.x, frame.height - hit.y) / (0.12 * frame.height)
        let q = frame.steadiness * facing * min(1, edge) / pow(max(distance, 0.7), 1.5)
        return q * q * q
    }

    private func isHidden(_ p: SIMD3<Double>, from f: Int, item: UUID?) -> Bool {
        if let depth = frames[f].depth, let hit = project(p, f) {
            let x = Int(hit.x / frames[f].width * Double(depth.width)), y = Int(hit.y / frames[f].height * Double(depth.height))
            let measured = Double(depth.millimetres[y * depth.width + x]) / 1000
            if measured > 0 { return measured < hit.distance - 0.1 - 0.03 * hit.distance }
        }
        let e = eye(f), a = Point(x: e.x, y: e.z), b = Point(x: p.x, y: p.z)
        let near = b + (a - b).normalized * 0.03
        if room.walls.contains(where: { PhotoGeometry.crosses(a, near, $0.start, $0.end) }) { return true }
        return room.furniture.contains { $0.id != item && Self.blocks($0, from: e, to: p) }
    }

    /// Whether the line between two points passes through an item's box.
    static func blocks(_ item: Furniture, from a: SIMD3<Double>, to b: SIMD3<Double>) -> Bool {
        func local(_ p: SIMD3<Double>) -> SIMD3<Double> {
            let q = (Point(x: p.x, y: p.z) - item.center).rotated(by: -item.angle)
            return SIMD3(q.x, p.y - item.bottom - item.height / 2, q.y)
        }
        let s = local(a), d = local(b) - s, half = SIMD3(item.width, item.height, item.depth) / 2
        var enter = 0.0, leave = 1 - 0.03 / max(simd_length(d), 0.03)
        for i in 0..<3 {
            if abs(d[i]) < 1e-9 {
                if abs(s[i]) > half[i] { return false }
                continue
            }
            let t = [(-half[i] - s[i]) / d[i], (half[i] - s[i]) / d[i]]
            enter = max(enter, min(t[0], t[1]))
            leave = min(leave, max(t[0], t[1]))
        }
        return leave - enter > 1e-3
    }

    // MARK: Textures

    /// One patch while the pictures are being added to it.
    private struct Canvas {
        let patch: PhotoPatch
        let columns, rows, w, h: Int
        /// Up to three pictures with their weights, for every grid corner.
        var corners: [[(frame: Int, weight: Float)]]
        var sum: [SIMD4<Float>]
    }

    private func textures(_ progress: (Double) -> Void) -> [(patch: PhotoPatch, jpeg: Data)] {
        var canvases = Self.patches(of: room, furniture: !hasDepth).map(canvas)
        var used: [Int: [(canvas: Int, cell: Int)]] = [:]
        for (c, canvas) in canvases.enumerated() {
            for row in 0..<canvas.rows {
                for column in 0..<canvas.columns {
                    let k = row * (canvas.columns + 1) + column
                    let around = Set([k, k + 1, k + canvas.columns + 1, k + canvas.columns + 2].flatMap { canvas.corners[$0].map(\.frame) })
                    for f in around { used[f, default: []].append((c, row * canvas.columns + column)) }
                }
            }
        }
        progress(0.2)
        // Picture by picture, so that only one is in memory at a time.
        for (n, f) in used.keys.sorted().enumerated() {
            if Task.isCancelled { return [] }
            autoreleasepool {
                guard let picture = Picture(frames[f].jpeg) else { return }
                for (c, k) in used[f]! { paint(&canvases[c], cell: k, from: f, picture) }
            }
            progress(0.2 + 0.7 * Double(n + 1) / Double(used.count))
        }
        return canvases.compactMap { c in finish(c).map { (c.patch, $0) } }
    }

    private func canvas(_ patch: PhotoPatch) -> Canvas {
        let columns = max(1, Int((patch.width / cell).rounded(.up))), rows = max(1, Int((patch.height / cell).rounded(.up)))
        let w = max(2, min(2048, Int(patch.width / texel))), h = max(2, min(2048, Int(patch.height / texel)))
        var corners: [[(frame: Int, weight: Float)]] = []
        for r in 0...rows {
            for c in 0...columns {
                // Just inside the edge: a corner exactly on the next wall would count as hidden behind it.
                let x = min(max(patch.width * Double(c) / Double(columns), 0.05), max(patch.width - 0.05, patch.width / 2))
                let y = min(max(patch.height * Double(r) / Double(rows), 0.05), max(patch.height - 0.05, patch.height / 2))
                let p = patch.point(x, y)
                let candidates = frames.indices.map { ($0, quality(p, patch.normal, $0)) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
                var best: [(frame: Int, weight: Float)] = []
                for (f, q) in candidates {
                    if best.count == 3 { break }
                    if !isHidden(p, from: f, item: patch.item) { best.append((f, Float(q))) }
                }
                let total = best.reduce(0) { $0 + $1.weight }
                corners.append(best.map { ($0.frame, $0.weight / total) })
            }
        }
        return Canvas(patch: patch, columns: columns, rows: rows, w: w, h: h, corners: corners,
                      sum: Array(repeating: .zero, count: w * h))
    }

    private func paint(_ canvas: inout Canvas, cell k: Int, from f: Int, _ picture: Picture) {
        let column = k % canvas.columns, row = k / canvas.columns, first = row * (canvas.columns + 1) + column
        func weight(_ i: Int) -> Float { canvas.corners[i].first { $0.frame == f }?.weight ?? 0 }
        let (a, b, c, d) = (weight(first), weight(first + 1), weight(first + canvas.columns + 1), weight(first + canvas.columns + 2))
        let x0 = column * canvas.w / canvas.columns, x1 = (column + 1) * canvas.w / canvas.columns
        let y0 = row * canvas.h / canvas.rows, y1 = (row + 1) * canvas.h / canvas.rows
        let patch = canvas.patch
        for y in y0..<y1 {
            let v = Float(y - y0) / Float(y1 - y0)
            for x in x0..<x1 {
                let u = Float(x - x0) / Float(x1 - x0)
                let w = (a * (1 - u) + b * u) * (1 - v) + (c * (1 - u) + d * u) * v
                guard w > 0.001 else { continue }
                let p = patch.point((Double(x) + 0.5) / Double(canvas.w) * patch.width, (Double(y) + 0.5) / Double(canvas.h) * patch.height)
                guard let hit = project(p, f) else { continue }
                canvas.sum[y * canvas.w + x] += SIMD4(picture.color(hit.x, hit.y), 1) * w
            }
        }
    }

    private func finish(_ canvas: Canvas) -> Data? {
        guard canvas.sum.contains(where: { $0.w > 0 }) else { return nil }
        let filled = Self.fill(canvas.sum, canvas.w, canvas.h)
        var bytes = [UInt8](repeating: 255, count: canvas.w * canvas.h * 4)
        for (i, c) in filled.enumerated() {
            for k in 0..<3 { bytes[i * 4 + k] = UInt8(min(255, max(0, c[k]))) }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: canvas.w, height: canvas.h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: canvas.w * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return PhotoClassifier.jpeg(image)
    }

    /// Fills places that no picture shows with a smooth mix of the colours around them.
    private static func fill(_ sum: [SIMD4<Float>], _ w: Int, _ h: Int) -> [SIMD3<Float>] {
        let known = sum.map { $0.w > 0.001 ? SIMD4($0.x / $0.w, $0.y / $0.w, $0.z / $0.w, 1) : .zero }
        if w <= 1 && h <= 1 || !known.contains(where: { $0.w == 0 }) { return known.map { SIMD3($0.x, $0.y, $0.z) } }
        let hw = (w + 1) / 2, hh = (h + 1) / 2
        var half = [SIMD4<Float>](repeating: .zero, count: hw * hh)
        for y in 0..<h { for x in 0..<w { half[y / 2 * hw + x / 2] += known[y * w + x] } }
        let rest = fill(half, hw, hh)
        var result = [SIMD3<Float>](repeating: .zero, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let k = known[y * w + x]
                if k.w > 0 { result[y * w + x] = SIMD3(k.x, k.y, k.z); continue }
                let fx = max(0, (Float(x) - 0.5) / 2), fy = max(0, (Float(y) - 0.5) / 2)
                let x0 = Int(fx), y0 = Int(fy), x1 = min(x0 + 1, hw - 1), y1 = min(y0 + 1, hh - 1), u = fx - Float(x0), v = fy - Float(y0)
                let top = rest[y0 * hw + x0] * (1 - u) + rest[y0 * hw + x1] * u
                let bottom = rest[y1 * hw + x0] * (1 - u) + rest[y1 * hw + x1] * u
                result[y * w + x] = top * (1 - v) + bottom * v
            }
        }
        return result
    }

    // MARK: Points

    /// Everything the LiDAR saw that is not wall, floor or ceiling: furniture as it is, plants, lamps, clutter.
    private func dots(_ progress: (Double) -> Void) -> [PhotoModel.Dot] {
        let size = 0.02
        var index: [SIMD3<Int32>: Int] = [:]
        var sums: [(position: SIMD3<Float>, color: SIMD3<Float>, count: Float, views: Int32, last: Int32)] = []
        let ceiling = room.ceilingHeight - 0.12
        let bounds = Bounds(room.floor)
        let walls = room.walls.map { (a: $0.start, d: $0.direction, n: $0.direction.perpendicular, length: $0.length) }
        for (f, frame) in frames.enumerated() {
            if Task.isCancelled { return [] }
            progress(Double(f) / Double(frames.count))
            autoreleasepool {
                guard let depth = frame.depth, let picture = Picture(frame.jpeg) else { return }
                for y in 1..<(depth.height - 1) {
                    for x in 1..<(depth.width - 1) {
                        let i = y * depth.width + x, z = Double(depth.millimetres[i]) / 1000
                        guard z > 0.2, z < 4.5 else { continue }
                        // On the outline of an object the depth is an average of front and back.
                        let jump = max(abs(Int(depth.millimetres[i - 1]) - Int(depth.millimetres[i + 1])),
                                       abs(Int(depth.millimetres[i - depth.width]) - Int(depth.millimetres[i + depth.width])))
                        guard Double(jump) < 60 + 40 * z else { continue }
                        let px = (Double(x) + 0.5) / Double(depth.width) * frame.width, py = (Double(y) + 0.5) / Double(depth.height) * frame.height
                        let q = frame.camera * SIMD4((px - frame.principal.x) / frame.focal.x * z, -(py - frame.principal.y) / frame.focal.y * z, -z, 1)
                        guard q.y > 0.035, q.y < ceiling, let bounds, q.x > bounds.min.x, q.x < bounds.max.x, q.z > bounds.min.y, q.z < bounds.max.y else { continue }
                        let plan = Point(x: q.x, y: q.z)
                        guard !walls.contains(where: { w in
                            let r = plan - w.a, t = r.dot(w.d)
                            return abs(r.dot(w.n)) < 0.05 && t > -0.05 && t < w.length + 0.05
                        }) else { continue }
                        let key = SIMD3<Int32>(Int32((q.x / size).rounded(.down)), Int32((q.y / size).rounded(.down)), Int32((q.z / size).rounded(.down)))
                        let weight = Float(frame.steadiness / (z * z)), position = SIMD3<Float>(Float(q.x), Float(q.y), Float(q.z))
                        let color = picture.color(px, py)
                        if let k = index[key] {
                            sums[k].position += position * weight
                            sums[k].color += color * weight
                            sums[k].count += weight
                            if sums[k].last != Int32(f) { sums[k].views += 1; sums[k].last = Int32(f) }
                        } else {
                            index[key] = sums.count
                            sums.append((position * weight, color * weight, weight, 1, Int32(f)))
                        }
                    }
                }
            }
        }
        // A point that only one picture saw is usually noise.
        let result = sums.filter { $0.views > 1 }.map { s -> PhotoModel.Dot in
            let c = s.color / s.count
            return .init(position: s.position / s.count, color: SIMD4(UInt8(min(255, c.x)), UInt8(min(255, c.y)), UInt8(min(255, c.z)), 255))
        }.filter { Polygon.contains(room.floor, Point(x: Double($0.position.x), y: Double($0.position.z))) }
        return result.sorted { $0.position.y < $1.position.y }
    }
}

/// A decoded picture with fast access to its pixels.
private struct Picture {
    let width, height: Int
    private let pixels: [UInt8]

    init?(_ jpeg: Data) {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let isDrawn = data.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard isDrawn else { return nil }
        (width, height, pixels) = (w, h, data)
    }

    /// Smoothly interpolated colour, 0 to 255.
    func color(_ x: Double, _ y: Double) -> SIMD3<Float> {
        let x = min(max(x - 0.5, 0), Double(width - 2)), y = min(max(y - 0.5, 0), Double(height - 2))
        let x0 = Int(x), y0 = Int(y), u = Float(x - Double(x0)), v = Float(y - Double(y0))
        func at(_ x: Int, _ y: Int) -> SIMD3<Float> {
            let i = (y * width + x) * 4
            return SIMD3(Float(pixels[i]), Float(pixels[i + 1]), Float(pixels[i + 2]))
        }
        return (at(x0, y0) * (1 - u) + at(x0 + 1, y0) * u) * (1 - v) + (at(x0, y0 + 1) * (1 - u) + at(x0 + 1, y0 + 1) * u) * v
    }
}
